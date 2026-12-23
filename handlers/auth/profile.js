import { getSession } from '../../lib/auth.js';
import { readStore, writeStore } from '../../lib/store.js';

const AVATAR_POOL = new Set(['TK', 'TRUCK', 'RADAR', 'EURO', 'CAMIONERO', 'STAFF', 'CUSTOM']);

function sanitizeAvatarUrl(rawUrl) {
  const value = String(rawUrl || '').trim();
  if (!value) return '';
  // Solo URLs HTTP/HTTPS públicas o rutas relativas del deploy (evita blob:, data: o rutas locales rotas entre PCs)
  if (/^(https?:\/\/|\/|\.\/|\.\.\/)/i.test(value)) {
    return value.slice(0, 300);
  }
  return '';
}

function normalizeProfilePayload(body) {
  const displayName = String(body?.displayName || '').trim().slice(0, 40);
  const avatarUrl = sanitizeAvatarUrl(body?.avatarUrl);
  let avatar = String(body?.avatar || 'TK').trim().toUpperCase();

  if (!AVATAR_POOL.has(avatar)) {
    avatar = avatarUrl ? 'CUSTOM' : 'TK';
  }

  return {
    displayName,
    avatar,
    avatarUrl,
    compactTables: Boolean(body?.compactTables),
    updatedAt: new Date().toISOString()
  };
}

export default async function handler(req, res) {
  if (!['POST', 'PATCH'].includes(req.method)) {
    return res.status(405).json({ error: 'Método no permitido' });
  }

  const session = await getSession(req);
  if (!session?.username) {
    return res.status(401).json({ error: 'No autenticado' });
  }

  try {
    const body = typeof req.body === 'string' ? JSON.parse(req.body || '{}') : (req.body || {});
    const store = await readStore();
    store.users = Array.isArray(store.users) ? store.users : [];

    const user = store.users.find(
      (u) => String(u.username || '').toLowerCase() === String(session.username).toLowerCase()
    );
    if (!user) {
      return res.status(404).json({ error: 'Usuario no encontrado' });
    }

    const nextProfile = normalizeProfilePayload(body);
    user.profile = nextProfile;

    await writeStore(store);

    return res.status(200).json({
      ok: true,
      profile: nextProfile
    });
  } catch (err) {
    console.error('Error en /api/auth/profile:', err);
    return res.status(500).json({ error: 'No se pudo guardar el perfil' });
  }
}