-- GPU 预约到期提醒：在 Supabase Dashboard > SQL Editor 中执行一次。
-- 这份迁移只添加提醒状态，不会修改现有预约内容。

alter table public.reservations
  add column if not exists end_reminded_at timestamptz,
  add column if not exists end_reminder_error text;

create index if not exists idx_reservations_pending_end_reminder
  on public.reservations (end_time)
  where end_reminded_at is null;

-- 已经在本功能启用前结束的预约不补发邮件，避免首次运行时集中打扰成员。
update public.reservations
set end_reminded_at = now()
where end_time < now()
  and end_reminded_at is null;

