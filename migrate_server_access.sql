-- 先应用 migrate_server_admin.sql。运行后普通用户默认没有服务器权限。
begin;

create table if not exists public.server_access_grants (
  user_id uuid not null references auth.users(id) on delete cascade,
  server_id bigint not null references public.servers(id) on delete cascade,
  primary key (user_id, server_id)
);
create index if not exists server_access_grants_server_idx on public.server_access_grants (server_id);
alter table public.server_access_grants enable row level security;
revoke all on public.server_access_grants from public, anon, authenticated;

create or replace function public.has_gpu_board_access() returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_server_admin() or exists (
    select 1 from public.server_access_grants where user_id = auth.uid()
  );
$$;

create or replace function public.can_access_gpu_server(p_server_id bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_server_admin() or exists (
    select 1 from public.server_access_grants
    where user_id = auth.uid() and server_id = p_server_id
  );
$$;

-- 保留现有业务策略；限制性策略即使在旧版宽松策略存在时也必须通过。
alter table public.servers enable row level security;
alter table public.gpus enable row level security;
alter table public.reservations enable row level security;
revoke all on public.servers, public.gpus, public.reservations from anon, public;
revoke truncate, trigger, references on public.reservations from authenticated;

drop policy if exists "servers_access_gate" on public.servers;
create policy "servers_access_gate" on public.servers as restrictive for select to authenticated
  using (public.can_access_gpu_server(id));

drop policy if exists "gpus_access_gate" on public.gpus;
create policy "gpus_access_gate" on public.gpus as restrictive for select to authenticated
  using (public.can_access_gpu_server(server_id));

-- 查到 GPU 就意味着通过了 gpus_access_gate。
drop policy if exists "reservation_access_gate" on public.reservations;
create policy "reservation_access_gate" on public.reservations as restrictive for all to authenticated
  using (exists (select 1 from public.gpus g where g.id = gpu_id))
  with check (exists (select 1 from public.gpus g where g.id = gpu_id));

-- 如果日后重跑旧脚本重新赋予 anon 表权限，仍拒绝其读取资源和预约。
drop policy if exists "servers_anon_gate" on public.servers;
create policy "servers_anon_gate" on public.servers as restrictive for all to anon using (false);
drop policy if exists "gpus_anon_gate" on public.gpus;
create policy "gpus_anon_gate" on public.gpus as restrictive for all to anon using (false);
drop policy if exists "reservations_anon_gate" on public.reservations;
create policy "reservations_anon_gate" on public.reservations as restrictive for all to anon using (false);

create or replace function public.search_gpu_board_members(p_name text)
returns table(user_id uuid, display_name text, email text, server_ids bigint[])
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_server_admin() then
    raise exception '仅指定管理员可查看权限名单' using errcode = '42501';
  end if;
  if nullif(trim(p_name), '') is null then return; end if;
  return query
    select p.user_id, p.display_name, u.email::text,
      array(select a.server_id from public.server_access_grants a where a.user_id = p.user_id order by a.server_id)
    from public.profiles p join auth.users u on u.id = p.user_id
    where strpos(lower(p.display_name), lower(trim(p_name))) > 0
    order by (lower(p.display_name) = lower(trim(p_name))) desc, p.display_name, p.user_id
    limit 50;
end;
$$;

create or replace function public.set_gpu_board_member_servers(p_user_id uuid, p_server_ids bigint[])
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_server_admin() then
    raise exception '仅指定管理员可修改服务器权限' using errcode = '42501';
  end if;
  -- 锁定该用户，串行处理同一账号的权限修改。
  perform 1 from public.profiles p where p.user_id = p_user_id for update;
  if not found then raise exception '该用户还没有完成看板注册'; end if;
  if p_server_ids is null or exists (
    select 1 from unnest(p_server_ids) as ids(id)
    where not exists (select 1 from public.servers s where s.id = ids.id)
  ) then
    raise exception '服务器列表已变化，请刷新后重试';
  end if;

  delete from public.server_access_grants a where a.user_id = p_user_id;
  insert into public.server_access_grants (user_id, server_id)
    select p_user_id, ids.id from unnest(p_server_ids) as ids(id)
    on conflict do nothing;
end;
$$;

revoke all on function public.has_gpu_board_access(), public.can_access_gpu_server(bigint),
  public.search_gpu_board_members(text), public.set_gpu_board_member_servers(uuid,bigint[]) from public, anon;
grant execute on function public.has_gpu_board_access(), public.can_access_gpu_server(bigint),
  public.search_gpu_board_members(text), public.set_gpu_board_member_servers(uuid,bigint[]) to authenticated;

-- Realtime 的 DELETE 事件不经过行级读取检查，敏感表改由看板定时读取。
do $$
declare table_name text;
begin
  for table_name in
    select tablename from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public'
        and tablename in ('servers', 'gpus', 'reservations')
  loop
    execute format('alter publication supabase_realtime drop table public.%I', table_name);
  end loop;
end;
$$;

notify pgrst, 'reload schema';
commit;
