import { withSupabase } from '@supabase/server'
import nodemailer from 'nodemailer'

type DueReservation = {
  id: number
  user_id: string
  start_time: string
  end_time: string
  note: string | null
  gpus: { label: string } | { label: string }[] | null
}

const GMAIL_USER = Deno.env.get('GMAIL_USER')
const GMAIL_APP_PASSWORD = Deno.env.get('GMAIL_APP_PASSWORD')

function escapeHtml(value: string) {
  const entities: Record<string, string> = {
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#039;',
  }
  return value.replace(/[&<>"']/g, (character) => entities[character] ?? character)
}

function gpuLabel(reservation: DueReservation) {
  const gpu = reservation.gpus
  return Array.isArray(gpu) ? gpu[0]?.label : gpu?.label
}

function formatTime(iso: string) {
  return new Intl.DateTimeFormat('zh-CN', {
    timeZone: 'Asia/Shanghai',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  }).format(new Date(iso))
}

function groupKey(row: DueReservation) {
  return [row.user_id, row.start_time, row.end_time, row.note ?? ''].join('|')
}

export default {
  fetch: withSupabase({ auth: 'secret' }, async (_request, ctx) => {
    if (!GMAIL_USER || !GMAIL_APP_PASSWORD) {
      return Response.json({ error: '缺少 Gmail 发件凭据。' }, { status: 500 })
    }

    const now = new Date().toISOString()
    const { data, error } = await ctx.supabaseAdmin
      .from('reservations')
      .select('id, user_id, start_time, end_time, note, gpus(label)')
      .lte('end_time', now)
      .is('end_reminded_at', null)
      .order('end_time', { ascending: true })
      .limit(200)

    if (error) {
      console.error('读取待提醒预约失败：', error)
      return Response.json({ error: error.message }, { status: 500 })
    }

    const groups = new Map<string, DueReservation[]>()
    for (const row of (data ?? []) as DueReservation[]) {
      const key = groupKey(row)
      groups.set(key, [...(groups.get(key) ?? []), row])
    }

    const transporter = nodemailer.createTransport({
      host: 'smtp.gmail.com',
      port: 465,
      secure: true,
      auth: { user: GMAIL_USER, pass: GMAIL_APP_PASSWORD },
    })

    const result = { sent: 0, skipped: 0, failed: 0, errors: [] as string[] }

    for (const rows of groups.values()) {
      const ids = rows.map((row) => row.id)
      const { data: userResult, error: userError } = await ctx.supabaseAdmin.auth.admin.getUserById(rows[0].user_id)
      const recipient = userResult?.user?.email

      if (userError || !recipient) {
        const message = userError?.message ?? '未找到预约用户的邮箱。'
        await ctx.supabaseAdmin.from('reservations')
          .update({ end_reminder_error: message })
          .in('id', ids)
        result.skipped += 1
        result.errors.push(message)
        continue
      }

      const labels = rows.map(gpuLabel).filter(Boolean) as string[]
      const start = formatTime(rows[0].start_time)
      const end = formatTime(rows[0].end_time)
      const note = rows[0].note?.trim()
      const text = [
        '你的 GPU 预约已到期。',
        '',
        `GPU：${labels.join('\n')}`,
        `使用时段：${start} — ${end}（北京时间）`,
        ...(note ? [`备注：${note}`] : []),
        '',
        '如仍需使用，请及时在 GPU 预约看板中新建或延长预约。',
        'https://jay0804.github.io/gpu-board/',
      ].join('\n')
      const html = [
        '<h2>GPU 预约已到期</h2>',
        '<p>你的 GPU 预约已到期。如仍需使用，请及时新建或延长预约。</p>',
        `<p><strong>GPU</strong><br>${labels.map(escapeHtml).join('<br>')}</p>`,
        `<p><strong>使用时段</strong><br>${escapeHtml(start)} — ${escapeHtml(end)}（北京时间）</p>`,
        ...(note ? [`<p><strong>备注</strong><br>${escapeHtml(note)}</p>`] : []),
        '<p><a href="https://jay0804.github.io/gpu-board/">打开 GPU 预约看板</a></p>',
      ].join('')

      try {
        await transporter.sendMail({
          from: `GPU 预约看板 <${GMAIL_USER}>`,
          to: recipient,
          subject: 'GPU 预约已到期｜请确认是否继续使用',
          text,
          html,
        })
        const { error: updateError } = await ctx.supabaseAdmin.from('reservations')
          .update({ end_reminded_at: new Date().toISOString(), end_reminder_error: null })
          .in('id', ids)
        if (updateError) throw updateError
        result.sent += 1
      } catch (sendError) {
        const message = sendError instanceof Error ? sendError.message : String(sendError)
        console.error(`发送到 ${recipient} 失败：`, sendError)
        await ctx.supabaseAdmin.from('reservations')
          .update({ end_reminder_error: message.slice(0, 500) })
          .in('id', ids)
        result.failed += 1
        result.errors.push(message)
      }
    }

    return Response.json({
      checked: data?.length ?? 0,
      groups: groups.size,
      ...result,
    }, { status: result.failed ? 207 : 200 })
  }),
}

