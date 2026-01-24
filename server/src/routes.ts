import { Router } from 'express';
import { createClient } from '@supabase/supabase-js';
import { v4 as uuidv4 } from 'uuid';
import nodemailer from 'nodemailer';

const router = Router();

const useMemory = !process.env.SUPABASE_URL || !process.env.SUPABASE_SERVICE_ROLE_KEY;

type Invite = { code: string; inviter_id: string; invitee_id?: string; status: 'pending'|'accepted'|'expired'; expires_at?: string };
type Friendship = { user_id: string; friend_id: string };
type SleepStatus = { user_id: string; is_asleep: boolean; updated_at: string };
type User = { id: string; name?: string; avatar?: string };

const memory = {
  invites: new Map<string, Invite>(),
  friendships: [] as Friendship[],
  sleep: [] as SleepStatus[],
  users: new Map<string, User>([
    ['demo-user-1', { id: 'demo-user-1', name: '张三', avatar: '🐱' }],
    ['demo-user-2', { id: 'demo-user-2', name: '李四', avatar: '🦊' }],
  ]),
};

function supabase() {
  const url = process.env.SUPABASE_URL!;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY!;
  return createClient(url, key, { auth: { persistSession: false } });
}

// POST /invites -> create an invite and return link
router.post('/invites', async (req, res) => {
  try {
    const inviterId = String(req.body?.inviterId || 'demo-user-1');
    const code = uuidv4();
    const expiresAt = new Date(Date.now() + 1000 * 60 * 60 * 24).toISOString();
    if (useMemory) {
      memory.invites.set(code, { code, inviter_id: inviterId, status: 'pending', expires_at: expiresAt });
    } else {
      const sb = supabase();
      const { error } = await sb.from('invites').insert({ code, inviter_id: inviterId, status: 'pending', expires_at: expiresAt });
      if (error) throw error;
    }
    const base = process.env.PUBLIC_BASE_URL || 'http://localhost:3000';
    const inviteUrl = `${base}/invite?code=${code}`;
    res.json({ code, inviteUrl });
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// POST /invites/accept -> accept an invite and create friendship
router.post('/invites/accept', async (req, res) => {
  try {
    const code = String(req.body?.code || '');
    const inviteeId = String(req.body?.inviteeId || 'demo-user-2');
    if (useMemory) {
      const inv = memory.invites.get(code);
      if (!inv || inv.status !== 'pending') return res.status(400).json({ error: 'invalid_invite' });
      memory.friendships.push({ user_id: inv.inviter_id, friend_id: inviteeId });
      inv.status = 'accepted';
      inv.invitee_id = inviteeId;
      return res.json({ ok: true });
    }
    const sb = supabase();
    const { data: inv, error: e1 } = await sb.from('invites').select('*').eq('code', code).maybeSingle();
    if (e1) throw e1;
    if (!inv || inv.status !== 'pending') return res.status(400).json({ error: 'invalid_invite' });
    const { error: e2 } = await sb.from('friendships').insert({ user_id: inv.inviter_id, friend_id: inviteeId });
    if (e2) throw e2;
    const { error: e3 } = await sb.from('invites').update({ status: 'accepted', invitee_id: inviteeId }).eq('code', code);
    if (e3) throw e3;
    res.json({ ok: true });
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// GET /friends -> list friends + latest sleep status
router.get('/friends', async (req, res) => {
  try {
    const userId = String(req.query.userId || 'demo-user-1');
    if (useMemory) {
      const friends = memory.friendships
        .filter(f => f.user_id === userId)
        .map(f => {
          const u = memory.users.get(f.friend_id) || { id: f.friend_id, name: '好友', avatar: '🙂' };
          const latest = memory.sleep.filter(s => s.user_id === f.friend_id).sort((a,b) => b.updated_at.localeCompare(a.updated_at))[0];
          return {
            user_id: userId,
            friend_id: u.id,
            name: u.name,
            avatar: u.avatar,
            is_asleep: latest?.is_asleep ?? false,
            last_updated: latest?.updated_at ?? null,
          };
        });
      return res.json({ friends });
    }
    const sb = supabase();
    const { data, error } = await sb
      .from('friendships_view')
      .select('*')
      .eq('user_id', userId);
    if (error) throw error;
    res.json({ friends: data });
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// GET /friends/:id -> friend detail
router.get('/friends/:id', async (req, res) => {
  try {
    const friendId = String(req.params.id);
    if (useMemory) {
      const latest = memory.sleep.filter(s => s.user_id === friendId).sort((a,b) => b.updated_at.localeCompare(a.updated_at))[0];
      const status = latest ?? { is_asleep: false, updated_at: null };
      return res.json({ userId: friendId, status });
    }
    const sb = supabase();
    const { data, error } = await sb.from('sleep_status').select('*').eq('user_id', friendId).order('updated_at', { ascending: false }).limit(1);
    if (error) throw error;
    const status = data?.[0] ?? { is_asleep: false, updated_at: null };
    res.json({ userId: friendId, status });
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// POST /status -> update self status
router.post('/status', async (req, res) => {
  try {
    const userId = String(req.body?.userId || 'demo-user-1');
    const isAsleep = Boolean(req.body?.isAsleep);
    const now = new Date().toISOString();
    if (useMemory) {
      memory.sleep.push({ user_id: userId, is_asleep: isAsleep, updated_at: now });
      return res.json({ ok: true });
    }
    const sb = supabase();
    const { error } = await sb.from('sleep_status').insert({ user_id: userId, is_asleep: isAsleep, updated_at: now });
    if (error) throw error;
    res.json({ ok: true });
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

export { router };

// POST /alerts -> send email alerts (supports optional base64 attachments)
router.post('/alerts', async (req, res) => {
  try {
    const to = String(req.body?.to || '');
    const subject = String(req.body?.subject || '紧急通知');
    const message = String(req.body?.message || '');
    const attachments = Array.isArray(req.body?.attachments) ? req.body.attachments : [];

    if (!to || !message) return res.status(400).json({ error: 'missing_to_or_message' });

    // 构建 nodemailer transporter
    const host = process.env.SMTP_HOST;
    const port = process.env.SMTP_PORT ? Number(process.env.SMTP_PORT) : undefined;
    const user = process.env.SMTP_USER;
    const pass = process.env.SMTP_PASS;
    const from = process.env.FROM_EMAIL || user || `no-reply@localhost`;

    let info: any = null;

    if (host && port && user && pass) {
      const transporter = nodemailer.createTransport({
        host,
        port,
        secure: port === 465,
        auth: { user, pass },
      });

      const mailOptions: any = {
        from,
        to,
        subject,
        text: message,
        html: `<pre>${message}</pre>`,
      };

      if (attachments.length > 0) {
        mailOptions.attachments = attachments.map((a: any, idx: number) => {
          const filename = a.filename || `attachment_${idx}`;
          const content = a.contentBase64 ? Buffer.from(a.contentBase64, 'base64') : undefined;
          return content ? { filename, content } : { filename };
        });
      }

      info = await transporter.sendMail(mailOptions);
    } else {
      // 无 SMTP 配置时仅记录并返回 OK（方便本地或测试环境）
      console.log('[alerts] SMTP not configured, would send to:', to, 'subject:', subject, 'message:', message);
      if (attachments.length) console.log('[alerts] attachments:', attachments.map((a: any) => a.filename || 'unnamed'));
      info = { mocked: true };
    }

    res.json({ ok: true, info });
  } catch (e: any) {
    console.error('[alerts] error', e);
    res.status(500).json({ error: e.message });
  }
});
