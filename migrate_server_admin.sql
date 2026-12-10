-- 在 GPU 看板项目的 SQL Editor 中整段运行。可重复执行。
begin;

alter table public.servers add column if not exists is_active boolean not null default true;
alter table public.servers add column if not exists hide_when_disabled boolean not null default false;
-- Supabase 默认表授权可能包含 TRUNCATE，该权限不受行级策略保护。
revoke all on public.servers, public.gpus from public, anon, authenticated;
grant select on public.servers, public.gpus to anon, authenticated;

create or replace function public.is_server_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from auth.users u
    where u.id = auth.uid() and u.email_confirmed_at is not null
      and lower(u.email) = 'hpy24@mails.tsinghua.edu.cn'
  );
$$;
revoke all on function public.is_server_admin() from public, anon;
grant execute on function public.is_server_admin() to authenticated;

create or replace function public.manage_gpu_server(
  p_action text, p_server_id bigint default null, p_name text default null,
  p_gpu_count integer default null, p_expected_reservations bigint default null
) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  target public.servers%rowtype;
  server_name text := trim(p_name);
  reservations_count bigint;
begin
  if not public.is_server_admin() then
    raise exception '仅指定管理员可管理服务器' using errcode = '42501';
  end if;
  if p_action in ('create', 'rename') and
     (server_name is null or length(server_name) not between 1 and 100) then
    raise exception '请输入 1–100 个字符的服务器名称';
  end if;
  if p_action = 'create' then
    if p_gpu_count is null or p_gpu_count not between 1 and 256 then
      raise exception '每台服务器的 GPU 数量应为 1–256';
    end if;
    insert into public.servers(name) values(server_name) returning * into target;
    insert into public.gpus(server_id, slot_index, label)
      select target.id, slot, server_name || ' / GPU-' || slot
      from generate_series(0, p_gpu_count - 1) slot;
    return target.id;
  end if;

  select * into strict target from public.servers where id = p_server_id for update;
  case p_action
    when 'disable', 'disable_hidden', 'enable' then
      update public.servers
      set is_active = (p_action = 'enable'), hide_when_disabled = (p_action = 'disable_hidden')
      where id = target.id;
    when 'hide_disabled', 'show_disabled' then
      if target.is_active then
        raise exception '服务器已启用，请刷新服务器管理';
      end if;
      update public.servers set hide_when_disabled = (p_action = 'hide_disabled') where id = target.id;
    when 'rename' then
      update public.servers set name = server_name where id = target.id;
      update public.gpus set label = server_name || ' / GPU-' || slot_index where server_id = target.id;
    when 'delete' then
      select count(*) into reservations_count from public.reservations r
        join public.gpus g on g.id = r.gpu_id where g.server_id = target.id;
      if target.name is distinct from p_name or reservations_count is distinct from p_expected_reservations then
        raise exception '服务器名称或预约数量已变化，请刷新后重新确认删除';
      end if;
      delete from public.servers where id = target.id;
    else raise exception '未知的服务器操作';
  end case;
  return target.id;
end;
$$;
revoke all on function public.manage_gpu_server(text,bigint,text,integer,bigint) from public, anon;
grant execute on function public.manage_gpu_server(text,bigint,text,integer,bigint) to authenticated;

-- 与停用/删除互斥。普通成员仍可取消预约或修改原预约备注。
create or replace function public.check_reservation_server_active() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    if (new.gpu_id, new.start_time, new.end_time, new.user_id) is not distinct from
       (old.gpu_id, old.start_time, old.end_time, old.user_id) then return new; end if;
  end if;
  perform 1 from public.gpus g join public.servers s on s.id = g.server_id
    where g.id = new.gpu_id and s.is_active for share of s;
  if not found then raise exception '该服务器已停用或已删除，请选择其他 GPU'; end if;
  return new;
end;
$$;
revoke all on function public.check_reservation_server_active() from public, anon, authenticated;
drop trigger if exists reservation_server_active on public.reservations;
create trigger reservation_server_active before insert or update of gpu_id, start_time, end_time, user_id
  on public.reservations for each row execute function public.check_reservation_server_active();
notify pgrst, 'reload schema';
commit;
