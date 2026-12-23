import { createSessionCookie, verifyPassword } from '../../lib/auth.js';
import { readStore } from '../../lib/store.js';

function parseBody(body) {
  if (!body) return {};
  if (typeof body === 'string') {
    try {
      return JSON.parse(body);
    } catch {
      return {};
    }
  }
  return body;
}

export default async function handler(req, res) {
  if (req.method !== 'POST') {
    return res.status(405).json({ error: 'Método no permitido' });
  }

  try {
    const { username, password } = parseBody(req.body);
    const cleanUser = String(username || '').trim().toLowerCase();
    const cleanPass = String(password || '');

    if (!cleanUser || !cleanPass) {
      return res.status(400).json({ error: 'Usuario y contraseña requeridos' });
    }

    const store = await readStore();
    const users = Array.isArray(store?.users) ? store.users : [];
    const user = users.find((u) => String(u?.username || '').trim().toLowerCase() === cleanUser);

    if (!user || !user.active || !verifyPassword(cleanPass, user.passwordHash)) {
      return res.status(401).json({ error: 'Credenciales inválidas o cuenta inactiva' });
    }

    await createSessionCookie(res, {
      username: user.username,
      name: user.name,
      role: user.role,
    });

    return res.status(200).json({
      authenticated: true,
      user: { username: user.username, name: user.name, role: user.role },
    });
  } catch (err) {
    console.error('[auth/login] error:', err);
    return res.status(500).json({
      error: 'Error interno del servidor',
      detail: process.env.VERCEL_ENV !== 'production' ? String(err?.message || err) : undefined,
    });
  }
}