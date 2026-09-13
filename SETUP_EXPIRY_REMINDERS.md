# GPU 预约到期邮件提醒

该功能使用 Supabase Edge Function 定时扫描已结束且尚未提醒的预约，并通过 Gmail 向预约用户发送一封到期通知。多张卡、同一用户、同一时段的预约会合并为一封邮件。

## 已配置的 Secrets

在 Supabase Dashboard > Edge Functions > Secrets 中确认以下两项存在：

```text
GMAIL_USER=hanjay254@gmail.com
GMAIL_APP_PASSWORD=你的 Gmail 应用专用密码
```

## 部署步骤

1. 在 Supabase Dashboard > SQL Editor 运行 `migrate_expiry_reminders.sql`。
2. 在 Supabase Dashboard > Edge Functions > Deploy a new function > Via Editor：
   - 名称填写 `send-expiry-reminders`；
   - 粘贴 `supabase/functions/send-expiry-reminders/index.ts` 的内容；
   - 部署时将 JWT verification 关闭。函数自身只接受 Supabase secret key 调用。
3. 在 Project Settings > API 中复制 **secret key**；不要使用 publishable/anon key。
4. 打开 `setup_expiry_reminder_cron.sql`，将 `cron_secret_value` 的占位值替换为 secret key 后，在 SQL Editor 运行。
5. 在 Dashboard > Integrations > Cron 中确认任务 `send-expiry-reminders` 已创建，并在 Job Run History 中查看运行记录。

## 验证

新建一条结束时间设为当前时间后 5 分钟以内的测试预约。Cron 运行后，预约用户会收到一封到期邮件；`reservations.end_reminded_at` 会被填入发送时间。

首次运行前已结束的历史预约会在迁移中标记为已处理，不会补发邮件。

## 安全约束

- Gmail 应用专用密码只能保存在 Edge Function Secrets，不得写入前端、SQL 文件或 Git 仓库。
- Cron 调用使用 Supabase secret key，并保存在 Vault；函数不能被普通网页访问者触发。
