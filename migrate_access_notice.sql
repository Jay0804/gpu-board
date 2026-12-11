-- 在 GPU 看板项目的 SQL Editor 中运行。依赖 migrate_server_admin.sql。
begin;

create table if not exists public.gpu_board_access_notice (
  singleton boolean primary key default true check (singleton),
  message text not null check (message ~ '[^[:space:]]')
);
alter table public.gpu_board_access_notice enable row level security;
revoke all on public.gpu_board_access_notice from public, anon, authenticated;

create or replace function public.get_gpu_board_access_notice() returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select message from public.gpu_board_access_notice where singleton),
    '请联系管理员获取看板权限'
  );
$$;

create or replace function public.set_gpu_board_access_notice(p_message text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_server_admin() then
    raise exception '仅指定管理员可修改无权限提示' using errcode = '42501';
  end if;
  if p_message is null or p_message !~ '[^[:space:]]' then
    raise exception '提示文字不能为空' using errcode = '22023';
  end if;
  insert into public.gpu_board_access_notice (singleton, message)
  values (true, p_message)
  on conflict (singleton) do update set message = excluded.message;
end;
$$;

revoke all on function public.get_gpu_board_access_notice(), public.set_gpu_board_access_notice(text) from public, anon;
grant execute on function public.get_gpu_board_access_notice(), public.set_gpu_board_access_notice(text) to authenticated;
notify pgrst, 'reload schema';
commit;
