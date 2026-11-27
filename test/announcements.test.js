import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { startApp } from './helpers.js';
import { sendAnnouncements } from '../src/announcements.js';

let t;
before(async () => { t = await startApp(); });
after(() => t.close());

const list = [{ key: 'prova', from: '2026-12-01T10:00:00+01:00', until: '2026-12-03T00:00:00+01:00', email: (await import('../src/mail.js')).launchCountdownEmail }];
const at = Date.parse('2026-12-01T10:05:00+01:00');

test('"Manca un mese al lancio": on its day only, once each, the right version, not to who turned off status emails or is leaving', async () => {
  const db = t.app.db;
  const online = await t.approved('online@x.it');
  const halfway = await t.login('meta-strada@x.it');
  await halfway.patch('/api/me/profile', { first_name: 'Giulia' });
  const optedOut = await t.approved('niente-email@x.it');
  db.prepare("INSERT INTO communication_preferences (user_id, notify_status_email, updated_at) VALUES (?, 0, '') ON CONFLICT(user_id) DO UPDATE SET notify_status_email = 0").run(optedOut.id);
  const leaving = await t.approved('via@x.it');
  db.prepare('UPDATE users SET deletion_requested_at = ? WHERE id = ?').run(new Date().toISOString(), leaving.id);
  db.prepare('UPDATE users SET created_at = ?').run('2026-11-01T00:00:00.000Z');

  const sent = [];
  const send = async m => { sent.push(m); };
  await sendAnnouncements(db, { send, list, at: Date.parse('2026-12-01T09:59:00+01:00') });
  assert.equal(sent.length, 0, 'not before 10:00');
  await sendAnnouncements(db, { send, list, at: Date.parse('2026-12-03T00:00:00+01:00') });
  assert.equal(sent.length, 0, 'not once it is too late');

  await sendAnnouncements(db, { send, list, at });
  const to = Object.fromEntries(sent.map(m => [m.to, m]));
  assert.ok(to['online@x.it'] && to['meta-strada@x.it']);
  assert.ok(!to['niente-email@x.it'] && !to['via@x.it']);
  assert.equal(to['online@x.it'].subject, 'Manca un mese al lancio di Rientro');
  assert.match(to['online@x.it'].text, /Ti mancano ancora:\n- /);
  assert.match(to['online@x.it'].html, /sezione=completa/);
  assert.match(to['meta-strada@x.it'].text, /^Ciao Giulia, manca un mese: il 1° gennaio 2027 Rientro apre\./);
  assert.match(to['meta-strada@x.it'].text, /non è ancora online[^\n]*\n- Dove vivi/);
  assert.match(to['meta-strada@x.it'].html, /\/onboarding/);
  assert.equal(db.prepare("SELECT variant FROM announcement_sends WHERE user_id = ?").get(online.id).variant, 'gaps');

  const n = sent.length;
  await sendAnnouncements(db, { send, list, at: at + 60_000 });
  assert.equal(sent.length, n, 'once');
});

test('a failed send is tried again at the next run', async () => {
  const db = t.app.db;
  const u = await t.approved('riprova@x.it');
  db.prepare('UPDATE users SET created_at = ? WHERE id = ?').run('2026-11-01T00:00:00.000Z', u.id);
  const other = [{ ...list[0], key: 'prova-2' }];
  await sendAnnouncements(db, { send: async () => { throw new Error('giù'); }, list: other, at });
  const sent = [];
  await sendAnnouncements(db, { send: async m => { sent.push(m); }, list: other, at });
  assert.ok(sent.some(m => m.to === 'riprova@x.it'));
});
