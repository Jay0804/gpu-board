-- 在 Supabase SQL Editor 中运行。新增 Server E、F、G，每台 8 张 A100。
-- 可重复运行，保留现有服务器、GPU 和预约。
begin;

-- 防止并行执行脚本时重复添加同名服务器。
lock table public.servers in share row exclusive mode;

insert into public.servers (name)
select wanted.name
from (values ('Server E · A100 ×8'), ('Server F · A100 ×8'), ('Server G · A100 ×8')) as wanted(name)
where not exists (select 1 from public.servers s where s.name = wanted.name);

with targets as (
  select distinct on (name) id, name
  from public.servers
  where name in ('Server E · A100 ×8', 'Server F · A100 ×8', 'Server G · A100 ×8')
  order by name, id
)
insert into public.gpus (server_id, slot_index, label)
select t.id, slot, t.name || ' / GPU-' || slot
from targets t cross join generate_series(0, 7) as slots(slot)
on conflict (server_id, slot_index) do nothing;

commit;
