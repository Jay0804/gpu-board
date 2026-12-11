-- 先运行 migrate_server_access.sql。可重复执行，保留现有成员权限。
begin;

create or replace function public.list_gpu_board_member_access(p_name text default '', p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  query text := lower(trim(coalesce(p_name, '')));
  page_offset integer := greatest(coalesce(p_offset, 0), 0);
begin
  if not public.is_server_admin() then
    raise exception '仅指定管理员可查看权限名单' using errcode = '42501';
  end if;

  return (
    with matching as (
      select p.user_id, p.display_name, u.email::text
      from public.profiles p join auth.users u on u.id = p.user_id
      where strpos(lower(p.display_name), query) > 0 or query = ''
    ), page as (
      select m.user_id, m.display_name, m.email,
        array(select a.server_id from public.server_access_grants a
              where a.user_id = m.user_id order by a.server_id) as server_ids
      from matching m
      order by m.display_name, m.user_id
      limit 25 offset page_offset
    )
    select jsonb_build_object(
      'total', (select count(*) from matching),
      'members', coalesce(
        (select jsonb_agg(to_jsonb(p) order by p.display_name, p.user_id) from page p), '[]'::jsonb
      )
    )
  );
end;
$$;

revoke all on function public.list_gpu_board_member_access(text,integer) from public, anon;
grant execute on function public.list_gpu_board_member_access(text,integer) to authenticated;
notify pgrst, 'reload schema';
commit;
