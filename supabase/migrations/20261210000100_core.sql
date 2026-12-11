create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  nickname text,
  timezone text not null default 'Asia/Seoul',
  locale text not null default 'ko',
  day_start_offset int not null default 240 check (day_start_offset between 0 and 1439),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.goals (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  title text not null check (length(btrim(title)) between 1 and 80),
  category text not null,
  description text not null default '',
  completion_criteria text not null,
  start_date date not null,
  deadline date not null check (deadline >= start_date),
  min_block_minutes int not null default 15 check (min_block_minutes > 0),
  status text not null default 'draft' check (status in ('draft', 'active', 'paused', 'completed', 'archived')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, id)
);
create unique index goals_active_per_user on public.goals(user_id)
  where status in ('active', 'paused');

create table public.availability_rules (
  id uuid primary key,
  user_id uuid not null default auth.uid(),
  goal_id uuid not null,
  day_of_week int not null check (day_of_week between 1 and 7),
  available_minutes int not null check (available_minutes between 0 and 1440),
  preferred_start_time time,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (goal_id, day_of_week),
  foreign key (user_id, goal_id) references public.goals(user_id, id) on delete cascade
);

create table public.availability_exceptions (
  id uuid primary key,
  user_id uuid not null default auth.uid(),
  goal_id uuid not null,
  date date not null,
  available_minutes int not null check (available_minutes between 0 and 1440),
  reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (goal_id, date),
  foreign key (user_id, goal_id) references public.goals(user_id, id) on delete cascade
);

create table public.milestones (
  id uuid primary key,
  user_id uuid not null default auth.uid(),
  goal_id uuid not null,
  title text not null,
  description text not null default '',
  sort_order int not null default 0,
  target_date date,
  status text not null default 'active',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, goal_id, id),
  foreign key (user_id, goal_id) references public.goals(user_id, id) on delete cascade
);

create table public.tasks (
  id uuid primary key,
  user_id uuid not null default auth.uid(),
  goal_id uuid not null,
  milestone_id uuid,
  title text not null,
  description text not null default '',
  estimated_minutes int not null check (estimated_minutes > 0),
  completion_unit text not null check (completion_unit in ('minutes', 'count', 'pages', 'checklist')),
  target_quantity numeric not null check (target_quantity > 0 and target_quantity < 'Infinity'::numeric),
  priority text not null check (priority in ('required', 'optional')),
  splittable boolean not null default true,
  status text not null default 'active' check (status in ('active', 'excluded')),
  sort_order int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, goal_id, id),
  foreign key (user_id, goal_id) references public.goals(user_id, id) on delete cascade,
  foreign key (user_id, goal_id, milestone_id) references public.milestones(user_id, goal_id, id)
);

create table public.task_dependencies (
  id uuid primary key,
  user_id uuid not null default auth.uid(),
  goal_id uuid not null,
  task_id uuid not null,
  depends_on_task_id uuid not null check (depends_on_task_id <> task_id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (task_id, depends_on_task_id),
  foreign key (user_id, goal_id, task_id) references public.tasks(user_id, goal_id, id) on delete cascade,
  foreign key (user_id, goal_id, depends_on_task_id) references public.tasks(user_id, goal_id, id) on delete cascade
);

create table public.plan_versions (
  id uuid primary key,
  user_id uuid not null default auth.uid(),
  goal_id uuid not null,
  version_number int not null check (version_number > 0),
  base_version_id uuid,
  effective_from date not null,
  reason text not null,
  trigger_type text not null,
  status text not null check (status in ('pending', 'active', 'superseded', 'rejected')),
  load_rate numeric,
  goal_status_snapshot text not null,
  unplaced_required_minutes int not null check (unplaced_required_minutes >= 0),
  unplaced_optional_minutes int not null check (unplaced_optional_minutes >= 0),
  approved_at timestamptz,
  activated_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (goal_id, version_number),
  unique (user_id, goal_id, id),
  foreign key (user_id, goal_id) references public.goals(user_id, id) on delete cascade,
  foreign key (user_id, goal_id, base_version_id) references public.plan_versions(user_id, goal_id, id)
);
create unique index plan_versions_one_active on public.plan_versions(goal_id) where status = 'active';

create table public.daily_tasks (
  id uuid primary key,
  user_id uuid not null default auth.uid(),
  goal_id uuid not null,
  task_id uuid not null,
  plan_version_id uuid not null,
  scheduled_date date not null,
  planned_minutes int not null check (planned_minutes > 0),
  planned_quantity numeric not null check (planned_quantity > 0 and planned_quantity < 'Infinity'::numeric),
  status text not null default 'scheduled'
    check (status in ('scheduled', 'in_progress', 'completed', 'partial', 'skipped', 'superseded')),
  sort_order int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, goal_id, task_id, id),
  foreign key (user_id, goal_id, task_id) references public.tasks(user_id, goal_id, id),
  foreign key (user_id, goal_id, plan_version_id) references public.plan_versions(user_id, goal_id, id) on delete cascade
);

create table public.execution_logs (
  id uuid primary key,
  user_id uuid not null default auth.uid(),
  goal_id uuid not null,
  task_id uuid not null,
  daily_task_id uuid,
  focus_session_id uuid,
  client_event_id uuid not null unique,
  reverses_log_id uuid unique,
  actual_minutes int not null,
  completed_quantity numeric not null check (abs(completed_quantity) < 'Infinity'::numeric),
  logical_date date not null,
  started_at timestamptz not null,
  ended_at timestamptz not null check (ended_at >= started_at),
  execution_status text not null check (execution_status in ('completed', 'partial', 'skipped', 'reversal')),
  skip_reason text check (skip_reason in ('no_time', 'tired', 'too_hard', 'took_longer', 'other_schedule', 'other')),
  note text not null default '',
  execution_mode text not null check (execution_mode in ('normal', 'light', 'minimum')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, goal_id, task_id, id),
  unique (user_id, focus_session_id),
  foreign key (user_id, goal_id, task_id) references public.tasks(user_id, goal_id, id),
  foreign key (user_id, goal_id, task_id, daily_task_id)
    references public.daily_tasks(user_id, goal_id, task_id, id),
  foreign key (user_id, goal_id, task_id, reverses_log_id)
    references public.execution_logs(user_id, goal_id, task_id, id),
  check ((reverses_log_id is null and actual_minutes >= 0 and completed_quantity >= 0 and execution_status <> 'reversal')
      or (reverses_log_id is not null and reverses_log_id <> id and execution_status = 'reversal'))
);

create table public.reschedule_logs (
  id uuid primary key,
  user_id uuid not null default auth.uid(),
  goal_id uuid not null,
  previous_plan_version_id uuid,
  new_plan_version_id uuid not null,
  trigger_type text not null,
  reason text not null,
  remaining_minutes int not null,
  available_minutes int not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (user_id, goal_id, previous_plan_version_id) references public.plan_versions(user_id, goal_id, id),
  foreign key (user_id, goal_id, new_plan_version_id) references public.plan_versions(user_id, goal_id, id) on delete cascade
);

create table public.recovery_usage (
  id uuid primary key,
  user_id uuid not null default auth.uid(),
  goal_id uuid not null,
  plan_version_id uuid not null unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (user_id, goal_id, plan_version_id) references public.plan_versions(user_id, goal_id, id) on delete cascade
);

create table public.app_config (
  key text primary key,
  value jsonb not null
);

create function public.touch_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := clock_timestamp();
  return new;
end;
$$;

create function public.validate_execution_reversal() returns trigger
language plpgsql set search_path = '' as $$
declare original public.execution_logs%rowtype;
begin
  if new.reverses_log_id is null then return new; end if;

  select * into original from public.execution_logs
  where id = new.reverses_log_id and user_id = new.user_id
    and goal_id = new.goal_id and task_id = new.task_id;
  if not found or original.reverses_log_id is not null
    or new.logical_date <> original.logical_date
    or new.actual_minutes <> -original.actual_minutes
    or new.completed_quantity <> -original.completed_quantity then
    raise exception 'invalid execution reversal' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger execution_reversal before insert on public.execution_logs
  for each row execute function public.validate_execution_reversal();

do $$
declare t text;
begin
  foreach t in array array[
    'goals', 'availability_rules', 'availability_exceptions', 'milestones', 'tasks',
    'task_dependencies', 'plan_versions', 'daily_tasks', 'execution_logs',
    'reschedule_logs', 'recovery_usage'
  ] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('create policy owner_read on public.%I for select to authenticated using (user_id = (select auth.uid()))', t);
    execute format('create index on public.%I (user_id, updated_at, id)', t);
    execute format('create trigger set_updated_at before update on public.%I for each row execute function public.touch_updated_at()', t);
  end loop;
  foreach t in array array['goals', 'availability_rules', 'availability_exceptions', 'milestones', 'tasks', 'task_dependencies', 'execution_logs'] loop
    execute format('grant insert on public.%I to authenticated', t);
    execute format('create policy owner_insert on public.%I for insert to authenticated with check (user_id = (select auth.uid()))', t);
  end loop;
end $$;

alter table public.profiles enable row level security;
revoke all on public.profiles from anon, authenticated;
grant select, insert on public.profiles to authenticated;
grant update (nickname, timezone, locale, day_start_offset) on public.profiles to authenticated;
create policy profile_owner on public.profiles to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));
create trigger set_updated_at before update on public.profiles
  for each row execute function public.touch_updated_at();

alter table public.app_config enable row level security;
revoke all on public.app_config from anon, authenticated;
grant select on public.app_config to authenticated;
create policy config_read on public.app_config for select to authenticated using (true);
