insert into public.app_config (key, value) values
  ('schedule_thresholds', '{"caution": 80, "atRisk": 100}'),
  ('ai_limits', '{"free_generations": 3, "paid_daily_generations": 10}'),
  ('recovery_limits', '{"free_approvals": 2}'),
  ('products', '{"planmate_goal_30": 30, "planmate_goal_90": 90}'),
  ('xp_rules', '{"per_focus_minute": 1, "quantity_completion": 10, "daily_completion": 20, "milestone_completion": 100, "goal_completion": 300}')
on conflict (key) do nothing;
