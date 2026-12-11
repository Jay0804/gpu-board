-- 先运行 migrate_server_admin.sql。此迁移添加调卡功能，可重复运行。
begin;

alter table public.gpus add column if not exists is_retired boolean not null default false;

create or replace function public.resize_gpu_server(p_server_id bigint, p_gpu_count integer)
returns void language plpgsql security definer set search_path = '' as $$
declare
  server_name text;
  affected_count bigint;
begin
  if not public.is_server_admin() then
    raise exception '仅指定管理员可调整 GPU 数量' using errcode = '42501';
  end if;
  if p_gpu_count is null or p_gpu_count not between 1 and 256 then
    raise exception '每台服务器的 GPU 数量应为 1–256';
  end if;

  select name into strict server_name from public.servers
    where id = p_server_id for update;
  select count(*) into affected_count from public.reservations r
    join public.gpus g on g.id = r.gpu_id
    where g.server_id = p_server_id and g.slot_index >= p_gpu_count
      and not g.is_retired and r.end_time > clock_timestamp();
  if affected_count > 0 then
    raise exception '要下线的 GPU 还有 % 条进行中或未来的预约，请先协调处理后再调整。', affected_count;
  end if;

  -- 保留卡位 ID 和预约关系。已经下线的卡位可随扩容恢复。
  update public.gpus set is_retired = (slot_index >= p_gpu_count)
    where server_id = p_server_id and is_retired is distinct from (slot_index >= p_gpu_count);
  insert into public.gpus(server_id, slot_index, label)
    select p_server_id, slot, server_name || ' / GPU-' || slot
    from generate_series(0, p_gpu_count - 1) as slots(slot)
    on conflict (server_id, slot_index) do nothing;

  if server_name ~ '×[[:space:]]*[0-9]+$' then
    server_name := regexp_replace(server_name, '×[[:space:]]*[0-9]+$', '×' || p_gpu_count);
    update public.servers set name = server_name where id = p_server_id and name <> server_name;
    update public.gpus set label = server_name || ' / GPU-' || slot_index
      where server_id = p_server_id and label <> server_name || ' / GPU-' || slot_index;
  end if;
end;
$$;
revoke all on function public.resize_gpu_server(bigint,integer) from public, anon;
grant execute on function public.resize_gpu_server(bigint,integer) to authenticated;

create or replace function public.check_reservation_gpu_is_available() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    if (new.gpu_id, new.start_time, new.end_time, new.user_id) is not distinct from
       (old.gpu_id, old.start_time, old.end_time, old.user_id) then return new; end if;
  end if;

  -- 与容量调整使用同一服务器行锁，等待后再读取卡位当前状态。
  perform 1 from public.servers s join public.gpus g on g.server_id = s.id
    where g.id = new.gpu_id for share of s;
  if not exists (select 1 from public.gpus g where g.id = new.gpu_id and not g.is_retired) then
    raise exception '该 GPU 已下线，请选择其他 GPU';
  end if;
  return new;
end;
$$;
revoke all on function public.check_reservation_gpu_is_available() from public, anon, authenticated;
drop trigger if exists reservation_gpu_available on public.reservations;
create trigger reservation_gpu_available before insert or update of gpu_id, start_time, end_time, user_id
  on public.reservations for each row execute function public.check_reservation_gpu_is_available();

notify pgrst, 'reload schema';
commit;
