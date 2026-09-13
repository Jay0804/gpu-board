-- 在 Edge Function "send-expiry-reminders" 部署完成后执行。
-- 将下面第二个 create_secret 中的占位值替换为
-- Project Settings > API 中的 secret key（不要使用 publishable / anon key）。

create extension if not exists pg_cron;
create extension if not exists pg_net;

select vault.create_secret(
  'https://grbyidfrealvpffohybu.supabase.co',
  'gpu_board_project_url'
);

select vault.create_secret(
  '替换为你的 Supabase secret key',
  'gpu_board_cron_secret_key'
);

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

