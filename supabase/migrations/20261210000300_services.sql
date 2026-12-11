create table public.purchases (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  product_id text not null,
  store text not null,
  environment text not null check (environment in ('PRODUCTION', 'SANDBOX')),
  transaction_id text not null,
  original_transaction_id text,
  purchase_status text not null check (purchase_status in ('purchased', 'refunded')),
  purchased_at timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (store, environment, transaction_id),
  unique (user_id, id)
);

create table public.entitlements (
  id uuid primary key,
  user_id uuid not null,
  purchase_id uuid not null unique,
  goal_id uuid,
  entitlement_type text not null,
  starts_at timestamptz not null,
  expires_at timestamptz not null check (expires_at > starts_at),
  status text not null check (status in ('unassigned', 'active', 'expired', 'refunded')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (user_id, purchase_id) references public.purchases(user_id, id) on delete cascade,
  foreign key (user_id, goal_id) references public.goals(user_id, id) on delete cascade
);

create table public.webhook_events (
  id uuid primary key,
  provider text not null,
  event_id text not null unique,
  processed_at timestamptz not null default now(),
  outcome text not null default 'accepted'
);

create table public.ai_generation_logs (
  id uuid primary key,
  user_id uuid not null,
  goal_id uuid not null,
  provider text not null,
  model text not null,
  input_tokens int,
  output_tokens int,
  cost_estimate numeric,
  latency_ms int,
  validation_result text not null default 'requested',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (user_id, goal_id) references public.goals(user_id, id) on delete cascade
);

alter table public.webhook_events enable row level security;
revoke all on public.webhook_events from anon, authenticated;
grant select, insert, update on public.webhook_events to service_role;
grant select, insert, update on public.purchases, public.entitlements, public.ai_generation_logs to service_role;
grant select on public.goals, public.app_config to service_role;

do $$
declare t text;
begin
  foreach t in array array['purchases', 'entitlements', 'ai_generation_logs'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('create policy owner_read on public.%I for select to authenticated using (user_id = (select auth.uid()))', t);
    execute format('create index on public.%I (user_id, updated_at, id)', t);
    execute format('create trigger set_updated_at before update on public.%I for each row execute function public.touch_updated_at()', t);
  end loop;
end $$;
create index ai_generation_limit on public.ai_generation_logs(user_id, goal_id, created_at);

create function public.reserve_plan_generation(
  request_id uuid, target_goal uuid, provider_name text, model_name text
) returns boolean language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  allowed int;
  used int;
  paid boolean;
  local_midnight timestamptz := date_trunc('day', now() at time zone 'Asia/Seoul') at time zone 'Asia/Seoul';
begin
  if caller is null or length(provider_name) > 30 or length(model_name) > 100 or
    not exists (select 1 from public.goals where id = target_goal and user_id = caller) then
    raise exception 'unknown goal' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(caller::text || ':ai', 0));
  select exists (
    select 1 from public.entitlements e join public.purchases p on p.id = e.purchase_id
    where e.user_id = caller and e.goal_id = target_goal and p.environment = 'PRODUCTION'
      and e.status = 'active' and e.starts_at <= now() and e.expires_at > now()
  ) into paid;
  select case when paid then coalesce((value->>'paid_daily_generations')::int, 10)
    else coalesce((value->>'free_generations')::int, 3) end into allowed
  from public.app_config where key = 'ai_limits';
  select count(*) into used from public.ai_generation_logs
  where user_id = caller and (
    (paid and created_at >= local_midnight) or (not paid and goal_id = target_goal)
  );
  if used >= coalesce(allowed, case when paid then 10 else 3 end) then return false; end if;
  insert into public.ai_generation_logs (id, user_id, goal_id, provider, model)
  values (request_id, caller, target_goal, provider_name, model_name);
  return true;
end;
$$;
revoke all on function public.reserve_plan_generation(uuid, uuid, text, text) from public;
grant execute on function public.reserve_plan_generation(uuid, uuid, text, text) to authenticated;

create function public.finish_plan_generation(
  request_id uuid, result text, elapsed_ms int, input_count int, output_count int
) returns void language sql security invoker set search_path = '' as $$
  update public.ai_generation_logs set validation_result = result, latency_ms = elapsed_ms,
    input_tokens = input_count, output_tokens = output_count
  where id = request_id and validation_result = 'requested';
$$;
revoke all on function public.finish_plan_generation(uuid, text, int, int, int) from public;
grant execute on function public.finish_plan_generation(uuid, text, int, int, int) to service_role;

create function public.apply_purchase_event(
  event_uuid uuid, event_key text, purchase_uuid uuid, entitlement_uuid uuid,
  buyer uuid, product text, purchase_store text, purchase_environment text,
  transaction_key text, original_key text, purchased_on timestamptz, refunded boolean
) returns text language plpgsql security invoker set search_path = '' as $$
declare
  duration_days int;
  goal_uuid uuid;
  purchase_record public.purchases%rowtype;
  item record;
  cursor_time timestamptz;
  new_start timestamptz;
  result_outcome text := 'accepted';
begin
  select (value->>product)::int into duration_days from public.app_config where key = 'products';
  if duration_days is null or duration_days <= 0 then return 'unknown_product'; end if;
  perform pg_advisory_xact_lock(hashtextextended(purchase_store || ':' || purchase_environment || ':' || transaction_key, 0));
  perform pg_advisory_xact_lock(hashtextextended(buyer::text || ':purchase:' || product || ':' || purchase_environment, 0));

  insert into public.webhook_events (id, provider, event_id)
  values (event_uuid, 'revenuecat', event_key) on conflict (event_id) do nothing;
  if not found then return 'duplicate'; end if;

  select * into purchase_record from public.purchases
  where store = purchase_store and environment = purchase_environment and transaction_id = transaction_key;
  if found and (purchase_record.user_id <> buyer or purchase_record.product_id <> product) then
    result_outcome := 'ownership_mismatch';
  elsif refunded then
    if purchase_record.id is null then
      insert into public.purchases (
        id, user_id, product_id, store, environment, transaction_id, original_transaction_id, purchase_status, purchased_at
      ) values (
        purchase_uuid, buyer, product, purchase_store, purchase_environment, transaction_key, original_key, 'refunded', purchased_on
      );
    else
      update public.purchases set purchase_status = 'refunded' where id = purchase_record.id;
      update public.entitlements set status = 'refunded' where purchase_id = purchase_record.id;
    end if;
  elsif purchase_record.id is null then
    insert into public.purchases (
      id, user_id, product_id, store, environment, transaction_id, original_transaction_id, purchase_status, purchased_at
    ) values (
      purchase_uuid, buyer, product, purchase_store, purchase_environment, transaction_key, original_key, 'purchased', purchased_on
    );
    select id into goal_uuid from public.goals where user_id = buyer and status in ('active', 'paused');
    insert into public.entitlements (
      id, user_id, purchase_id, goal_id, entitlement_type, starts_at, expires_at, status
    ) values (
      entitlement_uuid, buyer, purchase_uuid, goal_uuid, product, purchased_on,
      purchased_on + duration_days * interval '24 hours',
      case when goal_uuid is null then 'unassigned' else 'active' end
    );
  else
    result_outcome := 'known_transaction';
  end if;

  if result_outcome = 'accepted' then
    for item in
      select e.id, e.goal_id, p.purchased_at from public.entitlements e
      join public.purchases p on p.id = e.purchase_id
      where p.user_id = buyer and p.product_id = product and p.environment = purchase_environment
        and p.purchase_status = 'purchased'
      order by p.purchased_at, p.id
    loop
      new_start := greatest(item.purchased_at, coalesce(cursor_time, item.purchased_at));
      cursor_time := new_start + duration_days * interval '24 hours';
      update public.entitlements
      set starts_at = new_start, expires_at = cursor_time,
        status = case when cursor_time <= now() then 'expired'
          when item.goal_id is null then 'unassigned' else 'active' end
      where id = item.id;
    end loop;
  end if;
  update public.webhook_events set outcome = result_outcome where event_id = event_key;
  return result_outcome;
end;
$$;
revoke all on function public.apply_purchase_event(uuid, text, uuid, uuid, uuid, text, text, text, text, text, timestamptz, boolean) from public;
grant execute on function public.apply_purchase_event(uuid, text, uuid, uuid, uuid, text, text, text, text, text, timestamptz, boolean) to service_role;
