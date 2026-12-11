create function public.validate_plan_version(
  target_goal uuid,
  base_version uuid,
  proposed_version int,
  effective_from date,
  blocks jsonb
) returns jsonb language plpgsql stable security invoker set search_path = '' as $$
declare
  goal public.goals%rowtype;
  active public.plan_versions%rowtype;
  next_version int;
  today date;
  bad_date date;
begin
  select * into goal from public.goals
  where id = target_goal and user_id = auth.uid();
  if not found then
    return jsonb_build_object('valid', false, 'reason', 'unknown_goal');
  end if;

  select * into active from public.plan_versions
  where goal_id = goal.id and status = 'active';

  select coalesce(max(version_number), 0) + 1 into next_version
  from public.plan_versions where goal_id = goal.id;

  if base_version is distinct from active.id or proposed_version is distinct from next_version then
    return jsonb_build_object('valid', false, 'reason', 'version_conflict', 'active_version_id', active.id, 'next_version', next_version);
  end if;

  today := ((now() at time zone 'Asia/Seoul') -
    make_interval(mins => coalesce((select day_start_offset from public.profiles where id = goal.user_id), 240)))::date;
  if effective_from is null or effective_from < today or effective_from < coalesce(active.effective_from, today) then
    return jsonb_build_object('valid', false, 'reason', 'frozen_date');
  end if;

  if jsonb_typeof(blocks) is distinct from 'array' or jsonb_array_length(blocks) > 10000 then
    return jsonb_build_object('valid', false, 'reason', 'invalid_blocks');
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(blocks) as b(scheduled_date date, task_id uuid, planned_minutes int, planned_quantity numeric)
    left join public.tasks t on t.id = b.task_id and t.goal_id = goal.id
      and t.user_id = goal.user_id and t.status = 'active'
    where t.id is null or b.scheduled_date is null or b.planned_minutes is null or b.planned_quantity is null
      or b.scheduled_date < greatest(effective_from, goal.start_date) or b.scheduled_date > goal.deadline
      or b.planned_minutes <= 0 or b.planned_quantity <= 0 or b.planned_quantity >= 'Infinity'::numeric
  ) then
    return jsonb_build_object('valid', false, 'reason', 'invalid_block');
  end if;

  with days as (
    select scheduled_date, sum(planned_minutes) as minutes
    from jsonb_to_recordset(blocks) as b(scheduled_date date, planned_minutes int)
    group by scheduled_date
  )
  select days.scheduled_date into bad_date
  from days
  left join public.availability_exceptions e on e.goal_id = goal.id and e.date = days.scheduled_date
  left join public.availability_rules w on w.goal_id = goal.id
    and w.day_of_week = extract(isodow from days.scheduled_date)
  where days.minutes > greatest(0, coalesce(e.available_minutes, w.available_minutes, 0) -
    coalesce((select sum(l.actual_minutes) from public.execution_logs l
      where l.goal_id = goal.id and l.logical_date = days.scheduled_date), 0))
  order by days.scheduled_date limit 1;

  if found then
    return jsonb_build_object('valid', false, 'reason', 'daily_capacity_exceeded', 'date', bad_date);
  end if;
  return jsonb_build_object('valid', true);
exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow
  or numeric_value_out_of_range or invalid_parameter_value then
  return jsonb_build_object('valid', false, 'reason', 'invalid_blocks');
end;
$$;

revoke all on function public.validate_plan_version(uuid, uuid, int, date, jsonb) from public;
grant execute on function public.validate_plan_version(uuid, uuid, int, date, jsonb) to authenticated;
