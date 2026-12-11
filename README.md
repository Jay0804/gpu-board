# 实验室 GPU 预约看板 · 部署指南

## 整体架构

单页 HTML + Supabase（数据库、登录和预约权限）。
静态文件托管在 GitHub Pages（或任何静态托管），成员访问一个固定链接即可。

## 第一步：创建 Supabase 项目

1. 打开 https://supabase.com 注册并登录
2. 点击 New Project，填名字（如 `gpu-board`），选区域（选离你近的，如 Northeast Asia / Singapore）
3. 设置一个数据库密码（记下来），创建
4. 等待 1~2 分钟项目就绪

## 第二步：运行建表 SQL

1. 进入项目后，左侧菜单点 **SQL Editor** → New query
2. 打开本目录下 `schema.sql`，整段复制粘贴进编辑器
3. 点 Run，应该无报错返回
4. 这会建好 4 张表（servers / gpus / profiles / reservations）、RLS 策略、Realtime 订阅，以及示例的 2 台服务器 × 4 GPU = 8 个 GPU 槽位

> 之后想加服务器/GPU：回到 SQL Editor 跑 INSERT 即可（文件末尾有示例）。

## 第三步：配置 Auth（魔法链接登录）

1. 左侧菜单 **Authentication** → **Providers**
2. 确认 **Email** 已启用（默认就是启用的）
3. （建议）**Authentication** → **URL Configuration**：
   - Site URL：填你将要部署的地址，如 `https://你的用户名.github.io/gpu-board`
   - Redirect URLs：加上同上
4. （可选）**Email Templates** → 模板里中文欢迎语，方便成员

> 按设计是开放注册：任何人用任意邮箱都能登录。若后续想收紧为白名单，
> 在 Authentication > Providers > Email 里开启 "Confirm email" 或用自定义钩子。

## 第四步：拿到 API 密钥

1. 左侧菜单 **Project Settings**（齿轮图标）→ **API**
2. 复制两项：
   - **Project URL**：形如 `https://xxxxx.supabase.co`
   - **anon public key**：一长串 eyJ... 开头的字符串

## 第五步：填入前端代码

1. 用文本编辑器打开 `index.html`
2. 找到这两行（约第 240 行附近）：

```js
const SUPABASE_URL = 'YOUR_SUPABASE_URL';
const SUPABASE_KEY = 'YOUR_SUPABASE_ANON_KEY';
```

3. 把引号里换成你刚才复制的值：

```js
const SUPABASE_URL = 'https://xxxxx.supabase.co';
const SUPABASE_KEY = 'eyJhbGciOi...你的 anon key...';
```

4. 保存

> anon key 是公开的（前端安全模型由 RLS 保护，泄露 anon key 不会让人绕过 RLS）。

## 第六步：部署到 GitHub Pages

1. 注册/登录 https://github.com，点右上 **+** → New repository
2. 仓库名填 `gpu-board`，选 Public，创建
3. 点 **uploading an existing file**，把改好 URL/Key 的 `index.html` 拖进去，提交
4. 仓库 **Settings** → **Pages**
5. **Source** 选 `Deploy from a branch`，Branch 选 `main` / `root`，Save
6. 等 1~2 分钟，上方会出现你的网站地址：`https://你的用户名.github.io/gpu-board`
7. 把这个链接发给实验室成员即可

> 不想用 GitHub？也可以用 [Netlify](https://app.netlify.com/drop) 拖拽部署，
> 或 Supabase 本身的静态托管。只要能公开访问到一个固定 URL 即可。

## 日常使用

- 成员首次打开链接 → 输邮箱 → 收魔法链接邮件 → 点链接登录 → 填名字 → 即可看/预约
- 点 **+ 新建预约** → 选 GPU + 起止时间 + 备注 → 保存（点"检查冲突"看是否和他人重叠）
- 点甘特图上已有色块 → 可编辑/删除自己的预约
- 有权访问的服务器上，其他成员的新预约会随看板自动刷新显示
- 老的、已结束的预约色块会灰化

## 看板中的服务器管理

已有项目在 Supabase SQL Editor 执行 `migrate_server_admin.sql`。新项目先运行 `schema.sql`，再运行此迁移。
邮箱已验证的 `hpy24@mails.tsinghua.edu.cn` 登录后，点击顶部「服务器管理」即可添加服务器并创建 GPU 卡位，或对现有服务器改名、停用、恢复和删除。
停用会保留已有预约。勾选该服务器的「停用时在预约表格中隐藏」后再点「停用」，所有成员的日、周、月、年视图都会隐藏它的 GPU 行。默认继续显示；停用期间管理员也可以直接切换此选项，重新启用后服务器自动显示。已有项目可重新执行最新版 `migrate_server_admin.sql` 开启此选项。
删除前会显示受影响的 GPU 和预约数量，确认后这些记录将一同删除。

运行 `migrate_gpu_count.sql` 后，可在「服务器管理」里为每台服务器填写新的 GPU 数量并点击「更新数量」。缩减数量时，从编号最大的卡位开始下线，历史预约仍可查看。若要下线的卡位有进行中或未来的预约，调整会被拦截。增加数量时会优先恢复原卡位。

## 按成员分配预约权限

先应用 `migrate_server_admin.sql`，再在 Supabase SQL Editor 中运行 `migrate_server_access.sql`。迁移生效后，普通成员默认没有服务器访问权限，旧预约仍保留。管理员始终可访问全部服务器。

成员首次登录后需填写看板姓名。管理员打开顶部「预约权限」，按姓名搜索，通过邮箱确认同名账号，勾选该成员可以查看和预约的服务器，然后保存。取消全部勾选再保存即可撤销访问权限。权限绑定到账号，改名后仍适用同一份权限。

运行 `migrate_server_access_overview.sql` 后，点击顶部「权限管理看板」进入独立页面，查看全部已填写姓名的成员及其已授权的服务器。支持按姓名筛选、分页，以及展开「修改权限」进行编辑。

未获授权的成员默认看到「请联系管理员获取看板权限」。运行 `migrate_access_notice.sql` 后，管理员可在「权限管理看板」展开「编辑无权限提示」，修改并保存文字。

打开看板时会每 15 秒刷新预约和权限，也可以手动刷新。Supabase 的行级策略同时限制数据库接口对未授权服务器、GPU 和预约的访问。

## 从项目控制台维护资源

回到 Supabase SQL Editor，跑：

```sql
-- 加一台服务器
insert into public.servers (name, ssh_alias) values ('server-C', 'gpu-box-c');

-- 给 server-C 加 4 个 GPU（假设它的 id 是 3）
insert into public.gpus (server_id, slot_index, label)
values (3, 0, 'server-C/GPU-0'), (3, 1, 'server-C/GPU-1'), (3, 2, 'server-C/GPU-2'), (3, 3, 'server-C/GPU-3');
```

前端会自动读到新 GPU，不用改代码、不用重新部署。

## 技术细节备忘

- **数据模型**：servers / gpus（你手动维护）/ profiles（用户首登填名）/ reservations
- **RLS**：应用权限迁移后，服务器、GPU 和预约仅对获授权的成员可读。成员仅能操作自己的预约，服务器由指定管理员维护。
- **自动同步**：页面每 15 秒查询最新预约和权限。
- **时区**：数据库存 UTC，前端按浏览器本地时间显示（国内成员都是北京时间）
- **甘特图**：手写 CSS 网格，无第三方依赖；可在日 / 周 / 月 / 年视图间切换并翻页
- **登录**：魔法链接，无密码
```
