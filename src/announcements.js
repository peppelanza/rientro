// One-off emails to every member on a set day. "Manca poco al lancio", from 17 December (Rome):
// a service notice (the service opens, privacy policy "comunicazioni importanti sul servizio"), so
// to every member, not only the newsletter's, but not to who turned off status emails. Three
// versions: profile online and complete; online with something left (the list, link to
// Completa); onboarding not finished (what's missing to go online, link to the onboarding).
// A batch a minute from server.js; each send recorded (announcement_sends), so nobody gets it twice,
// a failed one is tried at the next run and a restart carries on. Not sent after its last day.
import { now } from './db.js';
import { canSendEmail, launchSoonEmail, sendEmail } from './mail.js';
import { effectiveProfile, missingForSubmit, nameFromLogin, profileGaps } from './profiles.js';

export const ANNOUNCEMENTS = [
  // ("Manca un mese", planned for 1 December, never went out: the deploy didn't happen)
  { key: 'launch-soon', from: '2026-12-17T00:00:00+01:00', until: '2026-12-20T00:00:00+01:00', email: launchSoonEmail },
];
const BATCH = 40;

export async function sendAnnouncements(db, { send = sendEmail, at = Date.now(), list = ANNOUNCEMENTS, batch = BATCH } = {}) {
  if (send === sendEmail && !canSendEmail()) return { sent: 0 };
  let sent = 0;
  for (const a of list) {
    if (at < Date.parse(a.from) || at >= Date.parse(a.until)) continue;
    const users = db.prepare(
      `SELECT u.id, u.email, u.status FROM users u LEFT JOIN communication_preferences c ON c.user_id = u.id
       WHERE u.status IN ('approved', 'onboarding') AND u.deletion_requested_at IS NULL AND u.created_at <= ?
         AND COALESCE(c.notify_status_email, 1) = 1
         AND NOT EXISTS (SELECT 1 FROM announcement_sends s WHERE s.announcement = ? AND s.user_id = u.id)
       ORDER BY u.created_at LIMIT ${Number(batch)}`,
    ).all(new Date(Date.parse(a.from)).toISOString(), a.key);
    const counts = {};
    for (const u of users) {
      const p = effectiveProfile(db, u.id);
      let variant = 'ready', items = [];
      if (u.status === 'onboarding') { variant = 'offline'; items = missingForSubmit(p, { nameKnown: nameFromLogin(db, u.id) }); }
      else { items = profileGaps(p).map(g => g.label); if (items.length) variant = 'gaps'; }
      try { await send({ to: u.email, ...a.email({ firstName: p.first_name, variant, items }) }); } catch (err) { console.error('[annuncio]', a.key, u.id, err.message); continue; }
      db.prepare('INSERT OR IGNORE INTO announcement_sends (announcement, user_id, variant, sent_at) VALUES (?, ?, ?, ?)').run(a.key, u.id, variant, now());
      counts[variant] = (counts[variant] || 0) + 1;
      sent++;
    }
    if (users.length) console.log('[annuncio]', a.key, JSON.stringify(counts));
  }
  return { sent };
}
