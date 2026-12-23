import { getSession } from '../../lib/auth.js';
import { readStore, writeStore } from '../../lib/store.js';

export default async function handler(req, res) {
  const session = await getSession(req);
  if (!session) return res.status(200).json({ authenticated: false, user: null });

  try {
    const store = await readStore();
    if (Array.isArray(store.users)) {
      const user = store.users.find(
        (u) => String(u.username || '').toLowerCase() === String(session.username || '').toLowerCase()
      );
      if (user) {
        const now = new Date().toISOString();
        const prevTs = Date.parse(user.lastSeenAt || '');
        if (!prevTs || Date.now() - prevTs >= 10_000) {
          user.lastSeenAt = now;
          await writeStore(store);
        }
        return res.status(200).json({
          authenticated: true,
          user: { ...session, lastSeenAt: user.lastSeenAt }
        });
      }
    }
  } catch {
    // Si falla la persistencia, igual devolvemos la sesión válida
  }

  return res.status(200).json({ authenticated: true, user: session });
}