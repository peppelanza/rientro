-- Rientro schema (SQLite). Timestamps are ISO-8601 UTC strings; booleans are 0/1.
-- Tables marked APPEND-ONLY are protected by triggers at the bottom.

PRAGMA foreign_keys = ON;

-- ---------------------------------------------------------------------------
-- Identity & authentication
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS users (
  id            TEXT PRIMARY KEY,
  email         TEXT NOT NULL UNIQUE COLLATE NOCASE,
  role          TEXT NOT NULL DEFAULT 'member' CHECK (role IN ('member', 'admin')),
  -- onboarding → approved (= online as soon as the profile is sent; no review); suspended by moderation.
  -- in_review, changes_requested and rejected are no longer used (db.js migrateNoReview).
  status        TEXT NOT NULL DEFAULT 'onboarding'
                CHECK (status IN ('onboarding', 'in_review', 'changes_requested', 'approved', 'rejected', 'suspended')),
  created_at    TEXT NOT NULL,
  updated_at    TEXT NOT NULL,
  last_seen_at  TEXT,
  -- Own deletion request: the account is hidden at once and erased 30 days later unless the
  -- member signs in again (privacy policy §9). The optional reason is kept until then.
  deletion_requested_at TEXT,
  deletion_reason       TEXT,
  -- "Il tuo profilo è quasi pronto": sent once to who left the profile halfway (onboarding-reminder.js)
  onboarding_reminded_at TEXT,
  -- Invite links (invites.js): the member's own code (rientro.it/invito/<code>), and who invited them
  invite_code   TEXT UNIQUE,
  invited_by    TEXT REFERENCES users(id) ON DELETE SET NULL
);

-- 6-digit sign-in codes (design 5a/5b). Only a salted hash of the code is stored.
CREATE TABLE IF NOT EXISTS login_codes (
  id               INTEGER PRIMARY KEY AUTOINCREMENT,
  email            TEXT NOT NULL COLLATE NOCASE,
  code_hash        TEXT NOT NULL,
  expires_at       TEXT NOT NULL,
  attempts         INTEGER NOT NULL DEFAULT 0,
  used_at          TEXT,
  marketing_opt_in INTEGER NOT NULL DEFAULT 0 CHECK (marketing_opt_in IN (0, 1)),
  created_at       TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS login_codes_email ON login_codes(email, created_at);

CREATE TABLE IF NOT EXISTS sessions (
  token_hash    TEXT PRIMARY KEY,
  user_id       TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at    TEXT NOT NULL,
  last_used_at  TEXT NOT NULL,
  expires_at    TEXT NOT NULL,
  user_agent    TEXT,
  impersonator_id TEXT REFERENCES users(id) ON DELETE CASCADE  -- admin "accedi come"
);
-- A member's sessions (Sicurezza, "esci ovunque", an account erased)
CREATE INDEX IF NOT EXISTS sessions_user ON sessions(user_id);

-- ---------------------------------------------------------------------------
-- Profile (16-step onboarding). Public serialisation is allowlisted in profiles.js.
-- Birth year only (no full date of birth); others see just the age band derived from it.
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS profiles (
  user_id                TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  -- 1 Luogo
  lives_in               TEXT CHECK (lives_in IS NULL OR lives_in IN ('italy', 'abroad')),
  lives_in_country       TEXT,
  lives_in_city          TEXT,
  -- 1b Arrivo (only for who already lives in Italy): where from and when, or "da più di 2 anni"
  arrived_from_country   TEXT,
  arrived_from_city      TEXT,
  arrived_after          TEXT,              -- month range of the return, 'YYYY-MM'; after is NULL for "more than 2 years ago"
  arrived_before         TEXT,
  -- Who lives abroad: when they'd move, as answered (profiles.js MOVE_WHEN): 0_3m, 4_12m, unknown
  move_when              TEXT,
  -- "Quando è stato il rientro" as answered (it doesn't move with time); arrived_after/before stay for the range
  arrived_choice         TEXT,
  -- 2 Dove vorresti vivere
  desired_comuni         TEXT NOT NULL DEFAULT '[]',
  desired_unknown        INTEGER NOT NULL DEFAULT 0,
  -- 3 Obiettivo (job-seeking lives in job_preferences, never here)
  primary_intent         TEXT CHECK (primary_intent IS NULL OR primary_intent IN ('has_idea', 'seeking_idea', 'networking')),
  -- 4 Idea (or "what you'd like to build" for seeking_idea)
  idea_title             TEXT,
  idea_description       TEXT,
  idea_stage             TEXT CHECK (idea_stage IS NULL OR idea_stage IN ('idea', 'validation', 'prototype', 'first_customers', 'revenue')),
  -- 5 Presentati
  first_name             TEXT,
  last_name              TEXT,
  birth_year             INTEGER,
  -- Photo of the LinkedIn/Google account, offered as the first profile photo if it shows a face (then cleared)
  suggested_photo_url    TEXT,
  -- Automatic check of the profile photo that didn't pass (face.js): reviewed by the admin after sign-up
  photo_check            TEXT,
  invite_connect         INTEGER,   -- onboarding, who came through an invite link: 1 = ask the inviter to connect, 0 = no (invites.js)
  invite_note            TEXT,
  age_band               TEXT CHECK (age_band IS NULL OR age_band IN ('18-24', '25-29', '30-34', '35-39', '40-44', '45-50+')),
  bio                    TEXT,
  photo_file_id          TEXT REFERENCES files(id) ON DELETE SET NULL,
  -- 6 Background
  background_area        TEXT,
  current_role           TEXT,
  current_company        TEXT,
  years_experience       TEXT CHECK (years_experience IS NULL OR years_experience IN ('0-3', '4-7', '8-12', '13+')),
  -- 9 Risultato, 10 Video
  achievement            TEXT,
  video_file_id          TEXT REFERENCES files(id) ON DELETE SET NULL,
  video_connections_only INTEGER NOT NULL DEFAULT 0,
  -- 11 Settori, 12 Chi cerchi, 13 Tempo
  sectors                TEXT NOT NULL DEFAULT '[]',
  seeking_backgrounds    TEXT NOT NULL DEFAULT '[]',
  seeking_description    TEXT,
  seeking_location       TEXT CHECK (seeking_location IS NULL OR seeking_location IN ('any', 'same_city', 'italy')),
  -- 14 Cosa ti manca, 15 Link, 16 Fonte
  misses_italy           TEXT,
  linkedin_url           TEXT,
  website_url            TEXT,
  instagram_handle       TEXT,   -- connections only
  x_handle               TEXT,   -- connections only
  calendar_url           TEXT,   -- connections only
  source                 TEXT,
  -- State
  visible                INTEGER NOT NULL DEFAULT 1,       -- 38a "Visibilità profilo"
  onboarding_step        TEXT,
  pending_changes        TEXT NOT NULL DEFAULT '{}',       -- no longer used (there's no review)
  review_note            TEXT,                             -- note sent with "modifiche richieste"
  submitted_at           TEXT,
  approved_at            TEXT,
  updated_at             TEXT NOT NULL
);
-- A public photo (group authors, /api/public/photos): whose it is (groups.publicPhotoAllowed)
CREATE INDEX IF NOT EXISTS profiles_photo ON profiles(photo_file_id);

CREATE TABLE IF NOT EXISTS education (
  id        TEXT PRIMARY KEY,
  user_id   TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  school    TEXT NOT NULL,
  degree    TEXT,
  years     TEXT,
  position  INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS education_user ON education(user_id);

CREATE TABLE IF NOT EXISTS experiences (
  id           TEXT PRIMARY KEY,
  user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  company      TEXT NOT NULL,
  role         TEXT,
  city         TEXT,
  start_month  TEXT,       -- YYYY-MM
  end_month    TEXT,
  current      INTEGER NOT NULL DEFAULT 0,
  position     INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS experiences_user ON experiences(user_id);

-- ---------------------------------------------------------------------------
-- Job-seeking preference + structured opportunity data (future Rientro Talent).
-- looking_for_italian_job is written only by preferences.setJobSeeking().
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS job_preferences (
  user_id                  TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  looking_for_italian_job  INTEGER NOT NULL DEFAULT 0 CHECK (looking_for_italian_job IN (0, 1)),
  selected_at              TEXT,
  deselected_at            TEXT,
  notice_version           TEXT,
  privacy_policy_version   TEXT,
  roles                    TEXT NOT NULL DEFAULT '[]',
  skills                   TEXT NOT NULL DEFAULT '[]',
  sectors                  TEXT NOT NULL DEFAULT '[]',
  preferred_locations      TEXT NOT NULL DEFAULT '[]',
  work_arrangement         TEXT CHECK (work_arrangement IS NULL OR work_arrangement IN ('on_site','hybrid','remote','any')),
  employment_type          TEXT CHECK (employment_type IS NULL OR employment_type IN ('full_time','part_time','any')),
  availability             TEXT CHECK (availability IS NULL OR availability IN ('now','within_3_months','within_6_months','within_12_months','later')),
  updated_at               TEXT NOT NULL
);

-- APPEND-ONLY ledger of optional choices (job-seeking, marketing).
CREATE TABLE IF NOT EXISTS preference_events (
  id                      INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id                 TEXT REFERENCES users(id) ON DELETE SET NULL,
  subject_ref             TEXT NOT NULL,
  preference              TEXT NOT NULL CHECK (preference IN ('job_seeking', 'marketing_email')),
  value                   INTEGER NOT NULL CHECK (value IN (0, 1)),
  source                  TEXT NOT NULL,           -- 'signup' | 'onboarding' | 'settings'
  notice_version          TEXT,
  privacy_policy_version  TEXT NOT NULL,
  created_at              TEXT NOT NULL,
  purge_after             TEXT
);
CREATE INDEX IF NOT EXISTS preference_events_user ON preference_events(user_id, preference, created_at);

-- Marketing consent (separate, optional) + notification settings (not consents).
CREATE TABLE IF NOT EXISTS communication_preferences (
  user_id                TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  marketing_email        INTEGER NOT NULL DEFAULT 0 CHECK (marketing_email IN (0, 1)),
  notify_requests_email  INTEGER NOT NULL DEFAULT 1,
  notify_requests_app    INTEGER NOT NULL DEFAULT 1,
  notify_messages_email  INTEGER NOT NULL DEFAULT 1,
  notify_messages_app    INTEGER NOT NULL DEFAULT 1,
  notify_status_email    INTEGER NOT NULL DEFAULT 1,
  notify_status_app      INTEGER NOT NULL DEFAULT 1,
  notify_groups_email    INTEGER NOT NULL DEFAULT 1,   -- groups followed: new posts; replies to my posts and comments
  updated_at             TEXT NOT NULL
);

-- ---------------------------------------------------------------------------
-- Legal
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS legal_documents (
  doc            TEXT NOT NULL CHECK (doc IN ('privacy', 'terms', 'cookies', 'job_seeking_notice')),
  version        TEXT NOT NULL,
  published_at   TEXT NOT NULL,
  review_status  TEXT NOT NULL CHECK (review_status IN ('draft_pending_legal_review', 'approved')),
  PRIMARY KEY (doc, version)
);

CREATE TABLE IF NOT EXISTS legal_acknowledgements (
  id           INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  doc          TEXT NOT NULL,
  version      TEXT NOT NULL,
  created_at   TEXT NOT NULL
);
-- read on every /api/me (auth.legalStatus)
CREATE INDEX IF NOT EXISTS legal_acknowledgements_user ON legal_acknowledgements(user_id);

CREATE TABLE IF NOT EXISTS processing_register (
  purpose          TEXT PRIMARY KEY,
  description      TEXT NOT NULL,
  data_categories  TEXT NOT NULL,
  proposed_basis   TEXT NOT NULL,
  retention        TEXT NOT NULL,
  recipients       TEXT NOT NULL,
  review_status    TEXT NOT NULL DEFAULT 'pending_legal_review'
);

-- ---------------------------------------------------------------------------
-- Social: connections, messages, notifications, blocks, reports
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS connections (
  id            TEXT PRIMARY KEY,
  requester_id  TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  addressee_id  TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  status        TEXT NOT NULL CHECK (status IN ('pending', 'accepted', 'declined', 'withdrawn')),
  note          TEXT,
  created_at    TEXT NOT NULL,
  responded_at  TEXT,
  via_invite    INTEGER NOT NULL DEFAULT 0   -- asked in onboarding by someone who came through this member's invite link
);
CREATE INDEX IF NOT EXISTS connections_pair ON connections(requester_id, addressee_id);
CREATE INDEX IF NOT EXISTS connections_addressee ON connections(addressee_id, status);

CREATE TABLE IF NOT EXISTS messages (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  sender_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  recipient_id  TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  body          TEXT NOT NULL,
  created_at    TEXT NOT NULL,
  read_at       TEXT,
  reply_to_id   INTEGER REFERENCES messages(id) ON DELETE SET NULL -- a reply quotes this message (like WhatsApp)
);
CREATE INDEX IF NOT EXISTS messages_pair ON messages(sender_id, recipient_id, id);
-- By recipient: the unread badge and each conversation's unread count (recipient, unread, from whom:
-- found without reading the rows), and "everyone I wrote with" from the other side (social.js)
CREATE INDEX IF NOT EXISTS messages_recipient ON messages(recipient_id, read_at, sender_id);

-- Reactions to the other person's messages, one per person per message (like WhatsApp). A removed
-- reaction keeps its row with emoji NULL, so an open chat learns about it by polling (updated_at).
CREATE TABLE IF NOT EXISTS message_reactions (
  message_id  INTEGER NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
  user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  emoji       TEXT,
  updated_at  TEXT NOT NULL,
  PRIMARY KEY (message_id, user_id)
);
CREATE INDEX IF NOT EXISTS message_reactions_updated ON message_reactions(updated_at);

CREATE TABLE IF NOT EXISTS notifications (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind        TEXT NOT NULL,
  actor_id    TEXT REFERENCES users(id) ON DELETE CASCADE,
  data        TEXT NOT NULL DEFAULT '{}',
  created_at  TEXT NOT NULL,
  read_at     TEXT,
  emailed_at  TEXT   -- when it went out in an email digest (email-digest.js), or was settled without one
);
CREATE INDEX IF NOT EXISTS notifications_user ON notifications(user_id, id);
-- Who caused it: a block clears both people's notifications of each other; an account erased takes its own
CREATE INDEX IF NOT EXISTS notifications_actor ON notifications(actor_id);

CREATE TABLE IF NOT EXISTS blocks (
  blocker_id  TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  blocked_id  TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at  TEXT NOT NULL,
  PRIMARY KEY (blocker_id, blocked_id)
);
-- Who blocked me (Scopri, the groups, the chats read blocks both ways)
CREATE INDEX IF NOT EXISTS blocks_blocked ON blocks(blocked_id);

CREATE TABLE IF NOT EXISTS reports (
  id           TEXT PRIMARY KEY,
  reporter_id  TEXT REFERENCES users(id) ON DELETE SET NULL,
  reported_id  TEXT REFERENCES users(id) ON DELETE CASCADE,
  reason       TEXT NOT NULL CHECK (reason IN ('fake_profile', 'harassment', 'spam', 'other')),
  details      TEXT,
  status       TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved', 'dismissed')),
  resolution   TEXT,
  created_at   TEXT NOT NULL,
  resolved_at  TEXT,
  resolved_by  TEXT,
  group_post_id INTEGER  -- a report from a group post's "···" menu: which post (groups.js)
);
-- the reports about a member (admin user card), which go with the account
CREATE INDEX IF NOT EXISTS reports_reported ON reports(reported_id);

-- ---------------------------------------------------------------------------
-- Moderation
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS admin_notes (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  admin_id    TEXT NOT NULL,
  body        TEXT NOT NULL,
  created_at  TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS review_events (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  admin_id    TEXT NOT NULL,
  action      TEXT NOT NULL CHECK (action IN ('approve', 'request_changes', 'reject', 'suspend', 'unsuspend', 'hide', 'show')),
  note        TEXT,
  created_at  TEXT NOT NULL
);

-- ---------------------------------------------------------------------------
-- Files
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS files (
  id            TEXT PRIMARY KEY,
  owner_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind          TEXT NOT NULL CHECK (kind IN ('profile_photo', 'profile_video', 'group_image', 'support_image')),
  storage_key   TEXT NOT NULL UNIQUE,
  mime_type     TEXT NOT NULL,
  size_bytes    INTEGER NOT NULL,
  sha256        TEXT NOT NULL,
  created_at    TEXT NOT NULL
);
-- a member's files (export, an account erased)
CREATE INDEX IF NOT EXISTS files_owner ON files(owner_id);

-- Anonymous answers to "Perché te ne vai?" (41b). No user link; month precision only.
CREATE TABLE IF NOT EXISTS deletion_feedback (
  reason      TEXT NOT NULL,
  created_at  TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS data_exports (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id       TEXT REFERENCES users(id) ON DELETE SET NULL,
  created_at    TEXT NOT NULL
);

-- APPEND-ONLY. Every admin read or write of personal data lands here.
CREATE TABLE IF NOT EXISTS admin_audit_log (
  id              INTEGER PRIMARY KEY AUTOINCREMENT,
  admin_id        TEXT NOT NULL,
  action          TEXT NOT NULL,
  target_user_id  TEXT,
  target_ref      TEXT,
  details         TEXT NOT NULL DEFAULT '{}',
  created_at      TEXT NOT NULL
);

-- ---------------------------------------------------------------------------
-- Append-only guards
-- ---------------------------------------------------------------------------

CREATE TRIGGER IF NOT EXISTS admin_audit_log_no_update
BEFORE UPDATE ON admin_audit_log
WHEN NOT (OLD.target_user_id IS NOT NULL AND NEW.target_user_id IS NULL
          AND NEW.admin_id = OLD.admin_id AND NEW.action = OLD.action
          AND NEW.details = OLD.details AND NEW.created_at = OLD.created_at)
BEGIN SELECT RAISE(ABORT, 'admin_audit_log is append-only'); END;

-- Rows can be deleted only once they are past retention (24 months, privacy policy §9).
DROP TRIGGER IF EXISTS admin_audit_log_no_delete;
CREATE TRIGGER IF NOT EXISTS admin_audit_log_no_early_delete
BEFORE DELETE ON admin_audit_log
WHEN OLD.created_at > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-24 months')
BEGIN SELECT RAISE(ABORT, 'admin_audit_log rows are kept for 24 months'); END;

CREATE TRIGGER IF NOT EXISTS preference_events_no_update
BEFORE UPDATE ON preference_events
WHEN NOT (NEW.user_id IS NULL AND NEW.preference = OLD.preference AND NEW.value = OLD.value
          AND NEW.created_at = OLD.created_at AND NEW.subject_ref = OLD.subject_ref)
BEGIN SELECT RAISE(ABORT, 'preference_events is append-only'); END;

CREATE TRIGGER IF NOT EXISTS preference_events_no_early_delete
BEFORE DELETE ON preference_events
WHEN OLD.purge_after IS NULL OR OLD.purge_after > strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
BEGIN SELECT RAISE(ABORT, 'preference_events can only be purged after purge_after'); END;

-- ---------------------------------------------------------------------------
-- Explicit images stopped in the browser (NSFWJS, public/app/nsfw.js). The image is kept in
-- quarantine only for the admin to check (deleted after 30 days), the account is suspended at once.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS blocked_uploads (
  id            TEXT PRIMARY KEY,
  user_id       TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  storage_key   TEXT,                 -- file in UPLOAD_DIR/quarantine, NULL once deleted
  mime          TEXT,
  scores        TEXT NOT NULL,        -- NSFWJS probabilities, JSON
  prev_status   TEXT NOT NULL,        -- account status to restore if it was a mistake
  created_at    TEXT NOT NULL,
  resolved_at   TEXT,
  resolution    TEXT CHECK (resolution IS NULL OR resolution IN ('restored', 'confirmed')),
  resolved_by   TEXT
);
CREATE INDEX IF NOT EXISTS blocked_uploads_open ON blocked_uploads (resolved_at, created_at);

-- Groups (like Facebook groups): Generale and one per region. Seeded by groups.js; anyone with a
-- profile posts and comments, no joining.
CREATE TABLE IF NOT EXISTS groups (
  id          TEXT PRIMARY KEY,               -- slug, used in the address: generale, regione-sicilia
  name        TEXT NOT NULL,
  kind        TEXT NOT NULL CHECK (kind IN ('general', 'region')),
  description TEXT NOT NULL,
  position    INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS group_posts (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  group_id    TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
  author_id   TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  body        TEXT NOT NULL,
  created_at  TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS group_posts_group ON group_posts(group_id, id);
-- By author: whether a profile photo is public (they wrote in a group: groups.publicPhotoAllowed)
CREATE INDEX IF NOT EXISTS group_posts_author ON group_posts(author_id);
CREATE TABLE IF NOT EXISTS group_comments (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  post_id     INTEGER NOT NULL REFERENCES group_posts(id) ON DELETE CASCADE,
  author_id   TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  body        TEXT NOT NULL,
  created_at  TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS group_comments_post ON group_comments(post_id, id);
CREATE INDEX IF NOT EXISTS group_comments_author ON group_comments(author_id);
-- Groups a member follows (the bell on the group): their new posts reach the bell, and email too
-- with notify_groups_email on
CREATE TABLE IF NOT EXISTS group_follows (
  user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  group_id    TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
  created_at  TEXT NOT NULL,
  PRIMARY KEY (user_id, group_id)
);
CREATE INDEX IF NOT EXISTS group_follows_group ON group_follows(group_id);
-- Pictures in a post (up to 5), in order; the files themselves are kind 'group_image'
CREATE TABLE IF NOT EXISTS group_post_images (
  post_id   INTEGER NOT NULL REFERENCES group_posts(id) ON DELETE CASCADE,
  file_id   TEXT NOT NULL REFERENCES files(id) ON DELETE CASCADE,
  position  INTEGER NOT NULL,
  PRIMARY KEY (post_id, file_id)
);

-- ---------------------------------------------------------------------------
-- Supporto (support.js): a member's tickets to the team, each a chat; the code is R-<id>
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS support_tickets (
  id             INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id        TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  subject        TEXT NOT NULL,
  status         TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'closed')),
  created_at     TEXT NOT NULL,
  updated_at     TEXT NOT NULL,
  user_read_at   TEXT,   -- when the member last opened it (what the team wrote after is unread)
  admin_read_at  TEXT    -- when the team last opened it
);
CREATE INDEX IF NOT EXISTS support_tickets_user ON support_tickets(user_id, updated_at);
CREATE INDEX IF NOT EXISTS support_tickets_status ON support_tickets(status, updated_at);
CREATE TABLE IF NOT EXISTS support_messages (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  ticket_id   INTEGER NOT NULL REFERENCES support_tickets(id) ON DELETE CASCADE,
  author_id   TEXT REFERENCES users(id) ON DELETE SET NULL,
  from_team   INTEGER NOT NULL DEFAULT 0,
  body        TEXT NOT NULL,
  created_at  TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS support_messages_ticket ON support_messages(ticket_id, id);
-- Pictures in a support message (up to 5), in order; the files are kind 'support_image', seen only by
-- the ticket's member and the team
CREATE TABLE IF NOT EXISTS support_message_images (
  message_id  INTEGER NOT NULL REFERENCES support_messages(id) ON DELETE CASCADE,
  file_id     TEXT NOT NULL REFERENCES files(id) ON DELETE CASCADE,
  position    INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (message_id, file_id)
);



-- ---------------------------------------------------------------------------
-- Scopri's members in memory (profiles.js discoverIndex): the triggers below note who changed
-- (their profile, status, experiences or education), and only those are read again
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS discover_dirty (
  id      INTEGER PRIMARY KEY,
  user_id TEXT NOT NULL
);
-- the first version kept a counter instead
DROP TRIGGER IF EXISTS discover_profiles_ins; DROP TRIGGER IF EXISTS discover_profiles_upd; DROP TRIGGER IF EXISTS discover_profiles_del;
DROP TRIGGER IF EXISTS discover_users_upd; DROP TRIGGER IF EXISTS discover_users_del;
DROP TRIGGER IF EXISTS discover_exp_ins; DROP TRIGGER IF EXISTS discover_exp_upd; DROP TRIGGER IF EXISTS discover_exp_del;
DROP TRIGGER IF EXISTS discover_edu_ins; DROP TRIGGER IF EXISTS discover_edu_upd; DROP TRIGGER IF EXISTS discover_edu_del;
DROP TABLE IF EXISTS cache_versions;
CREATE TRIGGER IF NOT EXISTS dd_profiles_ins AFTER INSERT ON profiles BEGIN INSERT INTO discover_dirty (user_id) VALUES (NEW.user_id); END;
CREATE TRIGGER IF NOT EXISTS dd_profiles_upd AFTER UPDATE ON profiles BEGIN INSERT INTO discover_dirty (user_id) VALUES (NEW.user_id); END;
CREATE TRIGGER IF NOT EXISTS dd_profiles_del AFTER DELETE ON profiles BEGIN INSERT INTO discover_dirty (user_id) VALUES (OLD.user_id); END;
CREATE TRIGGER IF NOT EXISTS dd_users_upd AFTER UPDATE OF status, deletion_requested_at ON users BEGIN INSERT INTO discover_dirty (user_id) VALUES (NEW.id); END;
CREATE TRIGGER IF NOT EXISTS dd_users_del AFTER DELETE ON users BEGIN INSERT INTO discover_dirty (user_id) VALUES (OLD.id); END;
CREATE TRIGGER IF NOT EXISTS dd_exp_ins AFTER INSERT ON experiences BEGIN INSERT INTO discover_dirty (user_id) VALUES (NEW.user_id); END;
CREATE TRIGGER IF NOT EXISTS dd_exp_upd AFTER UPDATE ON experiences BEGIN INSERT INTO discover_dirty (user_id) VALUES (NEW.user_id); END;
CREATE TRIGGER IF NOT EXISTS dd_exp_del AFTER DELETE ON experiences BEGIN INSERT INTO discover_dirty (user_id) VALUES (OLD.user_id); END;
CREATE TRIGGER IF NOT EXISTS dd_edu_ins AFTER INSERT ON education BEGIN INSERT INTO discover_dirty (user_id) VALUES (NEW.user_id); END;
CREATE TRIGGER IF NOT EXISTS dd_edu_upd AFTER UPDATE ON education BEGIN INSERT INTO discover_dirty (user_id) VALUES (NEW.user_id); END;
CREATE TRIGGER IF NOT EXISTS dd_edu_del AFTER DELETE ON education BEGIN INSERT INTO discover_dirty (user_id) VALUES (OLD.user_id); END;

-- The groups' search index in memory (groups.js searchIndex): posts and comments that changed
CREATE TABLE IF NOT EXISTS gsearch_dirty (
  id      INTEGER PRIMARY KEY,
  kind    TEXT NOT NULL,      -- 'p' post, 'c' comment
  item_id INTEGER NOT NULL
);
CREATE TRIGGER IF NOT EXISTS gs_posts_ins AFTER INSERT ON group_posts BEGIN INSERT INTO gsearch_dirty (kind, item_id) VALUES ('p', NEW.id); END;
CREATE TRIGGER IF NOT EXISTS gs_posts_upd AFTER UPDATE ON group_posts BEGIN INSERT INTO gsearch_dirty (kind, item_id) VALUES ('p', NEW.id); END;
CREATE TRIGGER IF NOT EXISTS gs_posts_del AFTER DELETE ON group_posts BEGIN INSERT INTO gsearch_dirty (kind, item_id) VALUES ('p', OLD.id); END;
CREATE TRIGGER IF NOT EXISTS gs_comments_ins AFTER INSERT ON group_comments BEGIN INSERT INTO gsearch_dirty (kind, item_id) VALUES ('c', NEW.id); END;
CREATE TRIGGER IF NOT EXISTS gs_comments_upd AFTER UPDATE ON group_comments BEGIN INSERT INTO gsearch_dirty (kind, item_id) VALUES ('c', NEW.id); END;
CREATE TRIGGER IF NOT EXISTS gs_comments_del AFTER DELETE ON group_comments BEGIN INSERT INTO gsearch_dirty (kind, item_id) VALUES ('c', OLD.id); END;

-- How each member signs in: every method used (email with the code, google, linkedin), when first
-- and last (auth.startSession). Shown to them in Impostazioni and in the admin.
CREATE TABLE IF NOT EXISTS login_methods (
  user_id       TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  method        TEXT NOT NULL CHECK (method IN ('email', 'google', 'linkedin')),
  first_used_at TEXT NOT NULL,
  last_used_at  TEXT NOT NULL,
  PRIMARY KEY (user_id, method)
);

-- What went wrong, on the server and in the browsers (error-log.js, Admin › Errori), 30 days
CREATE TABLE IF NOT EXISTS error_log (
  id        INTEGER PRIMARY KEY AUTOINCREMENT,
  first_at  TEXT NOT NULL,
  last_at   TEXT NOT NULL,
  count     INTEGER NOT NULL DEFAULT 1,
  source    TEXT NOT NULL,             -- server | browser
  level     TEXT NOT NULL DEFAULT 'error', -- error | warn
  kind      TEXT,
  message   TEXT NOT NULL,
  path      TEXT,
  user_id   TEXT,
  detail    TEXT
);
CREATE INDEX IF NOT EXISTS error_log_last ON error_log(last_at);

-- Openings of the site counted by the server (visits.js), per day, page, source, country and kind
-- of device: numbers only
CREATE TABLE IF NOT EXISTS site_visits (
  day      TEXT NOT NULL,
  page     TEXT NOT NULL,
  source   TEXT NOT NULL,
  country  TEXT NOT NULL DEFAULT '',
  device   TEXT NOT NULL DEFAULT '',
  n        INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (day, page, source, country, device)
);

-- One-off data migrations already done on this database (db.js once()): later starts skip them
CREATE TABLE IF NOT EXISTS migrations (
  name     TEXT PRIMARY KEY,
  done_at  TEXT NOT NULL
);

-- One-off emails to every member on a set day (announcements.js), e.g. "Manca un mese al lancio":
-- who got which, so nobody gets one twice and a restart carries on
CREATE TABLE IF NOT EXISTS announcement_sends (
  announcement TEXT NOT NULL,
  user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  variant      TEXT NOT NULL,
  sent_at      TEXT NOT NULL,
  PRIMARY KEY (announcement, user_id)
);
