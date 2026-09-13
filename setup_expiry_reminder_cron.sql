-- 在 Edge Function "send-expiry-reminders" 部署完成后执行。
-- 将 cron_secret_value 的占位值替换为
-- Project Settings > API 中的 secret key（不要使用 publishable / anon key）。

create extension if not exists pg_cron;
create extension if not exists pg_net;

-- 项目地址已存在时直接复用，允许安全地重复执行脚本。
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'gpu_board_project_url') then
    perform vault.create_secret(
      'https://grbyidfrealvpffohybu.supabase.co',
      'gpu_board_project_url'
    );
  end if;
end $$;

-- 首次创建或更新调用函数所需的 secret key。
-- 未替换占位值会明确报错，避免覆盖已保存的正确密钥。
do $$
declare
  cron_secret_value text := '替换为你的 Supabase secret key';
  existing_secret_id uuid;
begin
  if cron_secret_value = '替换为你的 Supabase secret key' then
    raise exception '请先替换 cron_secret_value 为 Project Settings > API 中的 secret key。';
  end if;

  select id into existing_secret_id
  from vault.secrets
  where name = 'gpu_board_cron_secret_key';

  if existing_secret_id is null then
    perform vault.create_secret(cron_secret_value, 'gpu_board_cron_secret_key');
  else
    perform vault.update_secret(existing_secret_id, cron_secret_value, 'gpu_board_cron_secret_key');
  end if;
end $$;

-- 先删除同名旧任务，方便重复执行这份脚本。
select cron.unschedule(jobid)
from cron.job
where jobname = 'send-expiry-reminders';

-- 每 5 分钟扫描一次。函数内部会记录已提醒状态，因此不会重复发送。
select cron.schedule(
  'send-expiry-reminders',
  '*/5 * * * *',
  $$
    select net.http_post(
      url := (select decrypted_secret from vault.decrypted_secrets where name = 'gpu_board_project_url')
             || '/functions/v1/send-expiry-reminders',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'apikey', (select decrypted_secret from vault.decrypted_secrets where name = 'gpu_board_cron_secret_key')
      ),
      body := '{}'::jsonb
    );
  $$
);