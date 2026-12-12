-- =====================================================================
-- Padelink - MySQL 8.0 schema (draft v1)
-- Paste into MySQL Workbench (Database > Reverse Engineer) or dbdiagram.io to see the ERD.
-- Conventions:
--   * All DATETIME values are stored in UTC. Convert to Europe/Zurich in the app.
--   * Public-facing IDs (users, matches, posts) use public_id CHAR(36) UUID; internal joins use BIGINT.
--   * Levels use DECIMAL for full precision (client: "retain full precision, display 2 decimals").
--   * CHECK constraints need MySQL 8.0.16+.
-- =====================================================================

CREATE DATABASE IF NOT EXISTS padelink CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE padelink;

-- =====================================================================
-- 1. REFERENCE DATA
-- =====================================================================

CREATE TABLE sports (
  id             TINYINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  code           VARCHAR(20)  NOT NULL UNIQUE,            -- padel, tennis, badminton, squash
  name           VARCHAR(50)  NOT NULL,
  allows_solo    TINYINT(1)   NOT NULL DEFAULT 1,         -- padel = 0 (always 2v2)
  allows_duo     TINYINT(1)   NOT NULL DEFAULT 1,
  scoring_unit   ENUM('games','points') NOT NULL,         -- tennis/padel = games, badminton/squash = points
  is_active      TINYINT(1)   NOT NULL DEFAULT 1
) ENGINE=InnoDB;

-- Client asked: P-scale (1.5) and margin coefficient must be configurable PER SPORT.
CREATE TABLE sport_rating_config (
  sport_id              TINYINT UNSIGNED PRIMARY KEY,
  p_scale               DECIMAL(5,3) NOT NULL DEFAULT 1.500,
  margin_coefficient    DECIMAL(4,3) NOT NULL DEFAULT 0.200,
  margin_max            DECIMAL(4,3) NOT NULL DEFAULT 1.200,
  k_new                 DECIMAL(4,3) NOT NULL DEFAULT 0.600,   -- 0-2 matches
  k_mid                 DECIMAL(4,3) NOT NULL DEFAULT 0.400,   -- 3-9 matches
  k_established         DECIMAL(4,3) NOT NULL DEFAULT 0.200,   -- 10+ matches
  k_new_max_matches     TINYINT UNSIGNED NOT NULL DEFAULT 2,
  k_mid_max_matches     TINYINT UNSIGNED NOT NULL DEFAULT 9,
  r_window_days         TINYINT UNSIGNED NOT NULL DEFAULT 30,
  r_full                DECIMAL(3,2) NOT NULL DEFAULT 1.00,    -- 1st-2nd match vs same opponent
  r_mid                 DECIMAL(3,2) NOT NULL DEFAULT 0.50,    -- 3rd-5th
  r_late                DECIMAL(3,2) NOT NULL DEFAULT 0.25,    -- 6th onwards
  r_full_max_matches    TINYINT UNSIGNED NOT NULL DEFAULT 2,
  r_mid_max_matches     TINYINT UNSIGNED NOT NULL DEFAULT 5,
  provisional_matches   TINYINT UNSIGNED NOT NULL DEFAULT 3,
  updated_at            DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  CONSTRAINT fk_src_sport FOREIGN KEY (sport_id) REFERENCES sports(id)
) ENGINE=InnoDB;

-- Privacy Policy / Terms with versions (Swiss nLPD + GDPR). Admin can publish new versions.
CREATE TABLE policy_documents (
  id            INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  doc_type      ENUM('privacy_policy','terms_of_service') NOT NULL,
  version       VARCHAR(20)  NOT NULL,
  language      CHAR(2)      NOT NULL DEFAULT 'fr',
  content_url   VARCHAR(500) NULL,
  content_body  MEDIUMTEXT   NULL,
  is_current    TINYINT(1)   NOT NULL DEFAULT 0,
  published_at  DATETIME     NULL,
  created_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_policy (doc_type, version, language)
) ENGINE=InnoDB;

-- =====================================================================
-- 2. USERS & AUTH
-- =====================================================================

CREATE TABLE users (
  id                 BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  public_id          CHAR(36)     NOT NULL UNIQUE,
  role               ENUM('player','admin') NOT NULL DEFAULT 'player',
  username           VARCHAR(30)  NULL UNIQUE,             -- needed for "invite player by username"
  full_name          VARCHAR(100) NOT NULL,
  email              VARCHAR(255) NOT NULL UNIQUE,
  password_hash      VARCHAR(255) NULL,                    -- NULL for Google/Apple-only accounts
  date_of_birth      DATE         NULL,                    -- confirm minimum age with client
  gender             ENUM('male','female','other') NULL,
  profile_image_url  VARCHAR(500) NULL,
  language           CHAR(2)      NOT NULL DEFAULT 'fr',   -- fr, en, es, de, it (stored on user record per spec)
  email_verified_at  DATETIME     NULL,
  status             ENUM('active','suspended','deleted') NOT NULL DEFAULT 'active',
  last_login_at      DATETIME     NULL,
  created_at         DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at         DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  deleted_at         DATETIME     NULL,
  CONSTRAINT chk_users_language CHECK (language IN ('fr','en','es','de','it')),
  KEY idx_users_role_status (role, status)
) ENGINE=InnoDB;

-- CREATE TABLE user_auth_providers (
--   id                BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
--   user_id           BIGINT UNSIGNED NOT NULL,
--   provider          ENUM('google','apple') NOT NULL,
--   provider_user_id  VARCHAR(255) NOT NULL,
--   created_at        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
--   UNIQUE KEY uq_provider (provider, provider_user_id),
--   CONSTRAINT fk_uap_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
-- ) ENGINE=InnoDB;

-- 6-digit OTP (email verification / password reset). Store a HASH, never the raw code.
CREATE TABLE email_otps (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id       BIGINT UNSIGNED NOT NULL,
  purpose       ENUM('email_verification','password_reset') NOT NULL,
  code_hash     VARCHAR(255) NOT NULL,
  expires_at    DATETIME NOT NULL,                         -- spec: valid 24h
  attempts      TINYINT UNSIGNED NOT NULL DEFAULT 0,
  consumed_at   DATETIME NULL,
  created_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,   -- used for "resend max once / 2 min"
  KEY idx_otp_user (user_id, purpose, created_at),
  CONSTRAINT fk_otp_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE refresh_tokens (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id       BIGINT UNSIGNED NOT NULL,
  token_hash    CHAR(64) NOT NULL UNIQUE,
  device_info   VARCHAR(255) NULL,
  expires_at    DATETIME NOT NULL,
  revoked_at    DATETIME NULL,
  created_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_rt_user (user_id),
  CONSTRAINT fk_rt_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE device_tokens (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id       BIGINT UNSIGNED NOT NULL,
  platform      ENUM('ios','android','web') NOT NULL,
  push_token    VARCHAR(512) NOT NULL UNIQUE,
  last_seen_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_dt_user (user_id),
  CONSTRAINT fk_dt_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- Proof of consent: which version, when (required by nLPD / GDPR)
CREATE TABLE user_policy_acceptances (
  id                  BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id             BIGINT UNSIGNED NOT NULL,
  policy_document_id  INT UNSIGNED NOT NULL,
  accepted_at         DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  ip_address          VARCHAR(45) NULL,
  UNIQUE KEY uq_accept (user_id, policy_document_id),
  CONSTRAINT fk_upa_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_upa_doc  FOREIGN KEY (policy_document_id) REFERENCES policy_documents(id)
) ENGINE=InnoDB;

-- Created at "setup_profile" step. Location is a map-picked point.
CREATE TABLE user_profiles (
  user_id                     BIGINT UNSIGNED PRIMARY KEY,
  location_label              VARCHAR(255) NULL,           -- address text the user picked
  map_place_id                VARCHAR(255) NULL,           -- Google/Mapbox place id
  location                    POINT NOT NULL SRID 4326,    -- lat/lng (use for nearby players)
  -- main_goal                   ENUM('learn','play_for_fun','improve','compete','stay_fit') NULL,
  reliability_percent         DECIMAL(5,2) NULL,           -- cached; recalculated by a job
  reliability_counted_matches TINYINT UNSIGNED NOT NULL DEFAULT 0,  -- < 5 => show "New player"
  reliability_updated_at      DATETIME NULL,
  profile_completed_at        DATETIME NULL,
  updated_at                  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  SPATIAL INDEX sp_user_location (location),
  CONSTRAINT fk_up_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- CREATE TABLE user_settings (
--   user_id                   BIGINT UNSIGNED PRIMARY KEY,
--   auto_level_post_enabled   TINYINT(1) NOT NULL DEFAULT 1,    -- privacy option for auto level-up posts
--   share_location            TINYINT(1) NOT NULL DEFAULT 1,    -- appear in nearby players
--   notify_push               TINYINT(1) NOT NULL DEFAULT 1,
--   notify_email              TINYINT(1) NOT NULL DEFAULT 1,
--   notify_nearby_games       TINYINT(1) NOT NULL DEFAULT 1,
--   notify_chat               TINYINT(1) NOT NULL DEFAULT 1,
--   search_radius_km          SMALLINT UNSIGNED NOT NULL DEFAULT 20,
--   CONSTRAINT fk_us_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
-- ) ENGINE=InnoDB;

-- =====================================================================
-- 3. SPORTS PROFILE, QUESTIONNAIRE, RATINGS
-- =====================================================================

-- One row per user per sport. Separate level + history per sport (client requirement).
CREATE TABLE user_sports (
  id                    BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id               BIGINT UNSIGNED NOT NULL,
  sport_id              TINYINT UNSIGNED NOT NULL,
  level                 DECIMAL(10,6) NOT NULL DEFAULT 1.000000,   -- 1.00 to 10.00, full precision
  initial_level         DECIMAL(10,6) NULL,                        -- from questionnaire
  rated_matches_count   INT UNSIGNED NOT NULL DEFAULT 0,           -- validated rated matches
  is_provisional        TINYINT(1) GENERATED ALWAYS AS (rated_matches_count < 3) STORED,
  created_at            DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at            DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_user_sport (user_id, sport_id),
  KEY idx_us_sport_level (sport_id, level),
  CONSTRAINT chk_level_range CHECK (level BETWEEN 1 AND 10),
  CONSTRAINT fk_usp_user  FOREIGN KEY (user_id)  REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_usp_sport FOREIGN KEY (sport_id) REFERENCES sports(id)
) ENGINE=InnoDB;

-- Questionnaire is stored in tables (not hard-coded) because questions differ per sport and per language.
CREATE TABLE sport_questions (
  id             INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  sport_id       TINYINT UNSIGNED NOT NULL,
  section        ENUM('experience','skills','goals') NOT NULL,
  code           VARCHAR(50) NOT NULL,                     -- e.g. years_playing, play_frequency
  text_key       VARCHAR(100) NOT NULL,                    -- i18n key, no hard-coded text
  display_order  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  is_active      TINYINT(1) NOT NULL DEFAULT 1,
  UNIQUE KEY uq_q (sport_id, code),
  CONSTRAINT fk_sq_sport FOREIGN KEY (sport_id) REFERENCES sports(id)
) ENGINE=InnoDB;

CREATE TABLE question_options (
  id             INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  question_id    INT UNSIGNED NOT NULL,
  text_key       VARCHAR(100) NOT NULL,
  score_value    DECIMAL(5,2) NOT NULL DEFAULT 0,          -- weight used to compute the initial level
  display_order  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  CONSTRAINT fk_qo_q FOREIGN KEY (question_id) REFERENCES sport_questions(id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE user_sport_answers (
  id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id      BIGINT UNSIGNED NOT NULL,
  question_id  INT UNSIGNED NOT NULL,
  option_id    INT UNSIGNED NOT NULL,
  answered_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_answer (user_id, question_id),
  CONSTRAINT fk_usa_user   FOREIGN KEY (user_id)     REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_usa_q      FOREIGN KEY (question_id) REFERENCES sport_questions(id),
  CONSTRAINT fk_usa_option FOREIGN KEY (option_id)   REFERENCES question_options(id)
) ENGINE=InnoDB;

-- =====================================================================
-- 4. CLUBS
-- =====================================================================

CREATE TABLE clubs (
  id                INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  name              VARCHAR(150) NOT NULL,
  address           VARCHAR(255) NOT NULL,
  city              VARCHAR(100) NOT NULL,
  location          POINT NOT NULL SRID 4326,
  phone             VARCHAR(30)  NULL,
  website           VARCHAR(255) NULL,
  booking_platform  ENUM('sporty','playtomic','club_website','other') NULL,   -- V2: redirect for booking
  booking_url       VARCHAR(500) NULL,
  is_active         TINYINT(1) NOT NULL DEFAULT 1,           -- deactivate instead of delete
  created_at        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  SPATIAL INDEX sp_club_location (location),
  KEY idx_club_city (city, is_active)
) ENGINE=InnoDB;

CREATE TABLE club_sports (
  club_id       INT UNSIGNED NOT NULL,
  sport_id      TINYINT UNSIGNED NOT NULL,
  courts_count  TINYINT UNSIGNED NOT NULL DEFAULT 1,
  PRIMARY KEY (club_id, sport_id),
  CONSTRAINT fk_cs_club  FOREIGN KEY (club_id)  REFERENCES clubs(id) ON DELETE CASCADE,
  CONSTRAINT fk_cs_sport FOREIGN KEY (sport_id) REFERENCES sports(id)
) ENGINE=InnoDB;

-- -- Which user accounts (role = 'club') can manage which club on the web dashboard
-- CREATE TABLE club_staff (
--   club_id   INT UNSIGNED NOT NULL,
--   user_id   BIGINT UNSIGNED NOT NULL,
--   PRIMARY KEY (club_id, user_id),
--   CONSTRAINT fk_cst_club FOREIGN KEY (club_id) REFERENCES clubs(id) ON DELETE CASCADE,
--   CONSTRAINT fk_cst_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
-- ) ENGINE=InnoDB;

-- =====================================================================
-- 5. MATCHES
-- Status flow:
--   open -> full -> awaiting_score -> score_pending -> finalized
--                                         |-> disputed -> finalized | closed_0_0
--   open/full -> cancelled
-- =====================================================================

CREATE TABLE matches (
  id                        BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  public_id                 CHAR(36) NOT NULL UNIQUE,
  creator_id                BIGINT UNSIGNED NOT NULL,
  sport_id                  TINYINT UNSIGNED NOT NULL,
  club_id                   INT UNSIGNED NOT NULL,                -- REQUIRED: club dropdown, no free-text location
  match_type                ENUM('solo','duo') NOT NULL,
  total_slots               TINYINT UNSIGNED NOT NULL,            -- solo = 2, duo = 4 (creator included)
  min_level                 DECIMAL(4,2) NULL,
  max_level                 DECIMAL(4,2) NULL,
  start_at                  DATETIME NOT NULL,
  duration_minutes          SMALLINT UNSIGNED NOT NULL DEFAULT 90,
  end_at                    DATETIME GENERATED ALWAYS AS (DATE_ADD(start_at, INTERVAL duration_minutes MINUTE)) STORED,
  visibility                ENUM('public','invite_only') NOT NULL DEFAULT 'public',
  court_booking_status      ENUM('booked','not_booked') NOT NULL, -- mandatory, NO default (spec)
  court_responsible_user_id BIGINT UNSIGNED NULL,                 -- creator when not_booked
  court_status_updated_at   DATETIME NULL,
  status                    ENUM('open','full','cancelled','awaiting_score','score_pending','disputed','finalized','closed_0_0')NOT NULL DEFAULT 'open',
  is_urgent                 TINYINT(1) NOT NULL DEFAULT 0,        -- "Urgent replacement needed" (< 3h)
  republished_at            DATETIME NULL,                        -- bumps match to top of feed
  rematch_of_match_id       BIGINT UNSIGNED NULL,                 -- "play again" / rematch
  notes                     VARCHAR(500) NULL,
  cancelled_at              DATETIME NULL,
  cancel_reason             VARCHAR(255) NULL,
  created_at                DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at                DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  CONSTRAINT chk_slots CHECK ((match_type='solo' AND total_slots=2) OR (match_type='duo' AND total_slots=4)),
  CONSTRAINT chk_levels CHECK (min_level IS NULL OR max_level IS NULL OR min_level <= max_level),
  KEY idx_m_feed    (status, visibility, start_at),
  KEY idx_m_sport   (sport_id, status, start_at),
  KEY idx_m_club    (club_id, start_at),
  KEY idx_m_creator (creator_id, start_at),
  KEY idx_m_end     (status, end_at),                             -- for 2h block, auto-confirm, chat close jobs
  CONSTRAINT fk_m_creator FOREIGN KEY (creator_id) REFERENCES users(id),
  CONSTRAINT fk_m_sport   FOREIGN KEY (sport_id)   REFERENCES sports(id),
  CONSTRAINT fk_m_club    FOREIGN KEY (club_id)    REFERENCES clubs(id),
  CONSTRAINT fk_m_resp    FOREIGN KEY (court_responsible_user_id) REFERENCES users(id),
  CONSTRAINT fk_m_rematch FOREIGN KEY (rematch_of_match_id) REFERENCES matches(id)
) ENGINE=InnoDB;

-- Who is actually in the match. Also stores what the reliability score needs.
CREATE TABLE match_participants (
  id                    BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  match_id              BIGINT UNSIGNED NOT NULL,
  user_id               BIGINT UNSIGNED NOT NULL,
  team                  ENUM('A','B') NULL,
  participant_role      ENUM('creator','player') NOT NULL DEFAULT 'player',
  status                ENUM('joined','cancelled','removed') NOT NULL DEFAULT 'joined',
  joined_at             DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  left_at               DATETIME NULL,
  level_snapshot        DECIMAL(10,6) NULL,                       -- level at match start (client: record before match)
  attendance_status     ENUM('pending','attended','no_show') NOT NULL DEFAULT 'pending',
  cancel_bucket         ENUM('over_48h','between_24_48h','under_24h') NULL,
  reliability_credit    DECIMAL(3,2) NULL,                        -- 1 / 0.75 / 0.50 / 0 ; NULL = excluded (cancel >= 48h)
  created_at            DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_mp (match_id, user_id),
  KEY idx_mp_user (user_id, status, match_id),
  CONSTRAINT fk_mp_match FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE,
  CONSTRAINT fk_mp_user  FOREIGN KEY (user_id)  REFERENCES users(id)
) ENGINE=InnoDB;

-- "Join" button => request to the creator, who accepts or declines
CREATE TABLE match_join_requests (
  id              BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  match_id        BIGINT UNSIGNED NOT NULL,
  user_id         BIGINT UNSIGNED NOT NULL,
  status          ENUM('pending','accepted','declined','withdrawn','expired') NOT NULL DEFAULT 'pending',
  invite_link_id  BIGINT UNSIGNED NULL,
  decided_at      DATETIME NULL,
  created_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_jr (match_id, user_id),
  KEY idx_jr_match (match_id, status),
  CONSTRAINT fk_jr_match FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE,
  CONSTRAINT fk_jr_user  FOREIGN KEY (user_id)  REFERENCES users(id)
) ENGINE=InnoDB;

-- Unique link per match (invite-only matches + "share_link" API)
CREATE TABLE match_invite_links (
  id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  match_id    BIGINT UNSIGNED NOT NULL,
  token       CHAR(64) NOT NULL UNIQUE,
  created_by  BIGINT UNSIGNED NOT NULL,
  expires_at  DATETIME NULL,
  max_uses    SMALLINT UNSIGNED NULL,
  use_count   SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  is_active   TINYINT(1) NOT NULL DEFAULT 1,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT fk_il_match FOREIGN KEY (match_id)   REFERENCES matches(id) ON DELETE CASCADE,
  CONSTRAINT fk_il_user  FOREIGN KEY (created_by) REFERENCES users(id)
) ENGINE=InnoDB;

ALTER TABLE match_join_requests
  ADD CONSTRAINT fk_jr_link FOREIGN KEY (invite_link_id) REFERENCES match_invite_links(id) ON DELETE SET NULL;

-- Direct invitation of a specific player (V2 PDF: invite by name/username)
CREATE TABLE match_invitations (
  id               BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  match_id         BIGINT UNSIGNED NOT NULL,
  invited_user_id  BIGINT UNSIGNED NOT NULL,
  invited_by       BIGINT UNSIGNED NOT NULL,
  status           ENUM('pending','accepted','declined','expired') NOT NULL DEFAULT 'pending',
  created_at       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_inv (match_id, invited_user_id),
  CONSTRAINT fk_inv_match FOREIGN KEY (match_id)        REFERENCES matches(id) ON DELETE CASCADE,
  CONSTRAINT fk_inv_user  FOREIGN KEY (invited_user_id) REFERENCES users(id),
  CONSTRAINT fk_inv_by    FOREIGN KEY (invited_by)      REFERENCES users(id)
) ENGINE=InnoDB;

-- Spec section 10: first person on the waitlist is contacted before public republication
CREATE TABLE match_waitlist (
  id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  match_id     BIGINT UNSIGNED NOT NULL,
  user_id      BIGINT UNSIGNED NOT NULL,
  position_no  INT UNSIGNED NOT NULL,
  status       ENUM('waiting','offered','accepted','expired','removed') NOT NULL DEFAULT 'waiting',
  notified_at  DATETIME NULL,
  created_at   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_wl (match_id, user_id),
  KEY idx_wl_order (match_id, status, position_no),
  CONSTRAINT fk_wl_match FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE,
  CONSTRAINT fk_wl_user  FOREIGN KEY (user_id)  REFERENCES users(id)
) ENGINE=InnoDB;

-- =====================================================================
-- 6. SCORES, VALIDATION, DISPUTES, RESULTS
-- round_no: 0 = organiser's initial score, 1 = first correction, 2 = second (final) correction.
-- =====================================================================

CREATE TABLE match_score_proposals (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  match_id      BIGINT UNSIGNED NOT NULL,
  round_no      TINYINT UNSIGNED NOT NULL,
  proposed_by   BIGINT UNSIGNED NOT NULL,
  winner_side   ENUM('A','B') NOT NULL,
  note          VARCHAR(500) NULL,
  status        ENUM('pending','confirmed','rejected','auto_confirmed','superseded') NOT NULL DEFAULT 'pending',
  created_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  resolved_at   DATETIME NULL,
  UNIQUE KEY uq_proposal (match_id, round_no),
  CONSTRAINT chk_round CHECK (round_no BETWEEN 0 AND 2),
  CONSTRAINT fk_msp_match FOREIGN KEY (match_id)    REFERENCES matches(id) ON DELETE CASCADE,
  CONSTRAINT fk_msp_user  FOREIGN KEY (proposed_by) REFERENCES users(id)
) ENGINE=InnoDB;

CREATE TABLE match_score_sets (
  id                BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  proposal_id       BIGINT UNSIGNED NOT NULL,
  set_no            TINYINT UNSIGNED NOT NULL,
  team_a_score      SMALLINT UNSIGNED NOT NULL,
  team_b_score      SMALLINT UNSIGNED NOT NULL,
  is_match_tiebreak TINYINT(1) NOT NULL DEFAULT 0,   -- standalone tie-break is excluded from margin M
  UNIQUE KEY uq_set (proposal_id, set_no),
  CONSTRAINT fk_mss_proposal FOREIGN KEY (proposal_id) REFERENCES match_score_proposals(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- 1v1: opponent must confirm. 2v2: 3 of 4 (the proposer counts as one).
CREATE TABLE score_confirmations (
  id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  proposal_id  BIGINT UNSIGNED NOT NULL,
  user_id      BIGINT UNSIGNED NOT NULL,
  decision     ENUM('confirmed','rejected') NOT NULL,
  decided_at   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_conf (proposal_id, user_id),
  KEY idx_conf_user (user_id),
  CONSTRAINT fk_sc_proposal FOREIGN KEY (proposal_id) REFERENCES match_score_proposals(id) ON DELETE CASCADE,
  CONSTRAINT fk_sc_user     FOREIGN KEY (user_id)     REFERENCES users(id)
) ENGINE=InnoDB;

CREATE TABLE score_disputes (
  id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  match_id     BIGINT UNSIGNED NOT NULL UNIQUE,
  opened_by    BIGINT UNSIGNED NOT NULL,
  status       ENUM('open','resolved','closed_0_0') NOT NULL DEFAULT 'open',
  resolution   ENUM('original','proposed','admin_0_0') NULL,
  resolved_by  BIGINT UNSIGNED NULL,
  admin_note   VARCHAR(1000) NULL,
  opened_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  resolved_at  DATETIME NULL,
  KEY idx_sd_status (status, opened_at),
  CONSTRAINT fk_sd_match FOREIGN KEY (match_id)    REFERENCES matches(id) ON DELETE CASCADE,
  CONSTRAINT fk_sd_open  FOREIGN KEY (opened_by)   REFERENCES users(id),
  CONSTRAINT fk_sd_res   FOREIGN KEY (resolved_by) REFERENCES users(id)
) ENGINE=InnoDB;

-- Final agreed result. rating_applied_at guarantees a result is applied to ratings only once.
CREATE TABLE match_results (
  match_id           BIGINT UNSIGNED PRIMARY KEY,
  final_proposal_id  BIGINT UNSIGNED NULL,
  outcome            ENUM('win','admin_0_0') NOT NULL,
  winner_side        ENUM('A','B') NULL,
  finalized_at       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  rating_applied_at  DATETIME NULL,
  CONSTRAINT fk_mr_match    FOREIGN KEY (match_id)          REFERENCES matches(id) ON DELETE CASCADE,
  CONSTRAINT fk_mr_proposal FOREIGN KEY (final_proposal_id) REFERENCES match_score_proposals(id)
) ENGINE=InnoDB;

-- Admin resolves "absence contests" (a player marked no-show disagrees)
CREATE TABLE attendance_contests (
  id                    BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  match_participant_id  BIGINT UNSIGNED NOT NULL,
  reason                VARCHAR(1000) NULL,
  status                ENUM('open','accepted','rejected') NOT NULL DEFAULT 'open',
  resolved_by           BIGINT UNSIGNED NULL,
  resolved_at           DATETIME NULL,
  created_at            DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT fk_ac_mp   FOREIGN KEY (match_participant_id) REFERENCES match_participants(id) ON DELETE CASCADE,
  CONSTRAINT fk_ac_user FOREIGN KEY (resolved_by)          REFERENCES users(id)
) ENGINE=InnoDB;

-- Full audit of every rating change: powers "Your level increased from 4.90 to 5.07 because..."
CREATE TABLE rating_history (
  id              BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id         BIGINT UNSIGNED NOT NULL,
  sport_id        TINYINT UNSIGNED NOT NULL,
  match_id        BIGINT UNSIGNED NULL,
  source          ENUM('initial','match','admin_correction') NOT NULL,
  previous_level  DECIMAL(10,6) NOT NULL,
  new_level       DECIMAL(10,6) NOT NULL,
  delta           DECIMAL(10,6) NOT NULL,
  k_factor        DECIMAL(5,3) NULL,
  r_factor        DECIMAL(5,3) NULL,
  m_factor        DECIMAL(6,4) NULL,
  p_expected      DECIMAL(8,6) NULL,
  s_result        TINYINT UNSIGNED NULL,
  reason_key      VARCHAR(100) NULL,           -- i18n key for the explanation text
  changed_by      BIGINT UNSIGNED NULL,        -- admin id for manual corrections
  note            VARCHAR(500) NULL,
  created_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_rh_once (match_id, user_id),   -- apply each validated result only once
  KEY idx_rh_user (user_id, sport_id, created_at),
  CONSTRAINT fk_rh_user  FOREIGN KEY (user_id)    REFERENCES users(id),
  CONSTRAINT fk_rh_sport FOREIGN KEY (sport_id)   REFERENCES sports(id),
  CONSTRAINT fk_rh_match FOREIGN KEY (match_id)   REFERENCES matches(id),
  CONSTRAINT fk_rh_admin FOREIGN KEY (changed_by) REFERENCES users(id)
) ENGINE=InnoDB;

-- =====================================================================
-- 7. COMMUNITY (posts, likes, comments, stories, reports)
-- =====================================================================

CREATE TABLE posts (
  id             BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  public_id      CHAR(36) NOT NULL UNIQUE,
  author_id      BIGINT UNSIGNED NOT NULL,          -- a player OR a club account
  post_type      ENUM('user','level_up','club_court','club_event','rematch') NOT NULL DEFAULT 'user',
  body           TEXT NULL,
  sport_id       TINYINT UNSIGNED NULL,
  match_id       BIGINT UNSIGNED NULL,
  meta           JSON NULL,                         -- e.g. {"new_level":5,"sport":"padel"} for auto posts
  like_count     INT UNSIGNED NOT NULL DEFAULT 0,   -- denormalised counters
  comment_count  INT UNSIGNED NOT NULL DEFAULT 0,
  is_hidden      TINYINT(1) NOT NULL DEFAULT 0,
  hidden_by      BIGINT UNSIGNED NULL,
  hidden_at      DATETIME NULL,
  created_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleted_at     DATETIME NULL,
  KEY idx_posts_feed (is_hidden, created_at),
  KEY idx_posts_author (author_id, created_at),
  CONSTRAINT fk_p_author FOREIGN KEY (author_id) REFERENCES users(id),
  CONSTRAINT fk_p_sport  FOREIGN KEY (sport_id)  REFERENCES sports(id),
  CONSTRAINT fk_p_match  FOREIGN KEY (match_id)  REFERENCES matches(id),
  CONSTRAINT fk_p_hider  FOREIGN KEY (hidden_by) REFERENCES users(id)
) ENGINE=InnoDB;

CREATE TABLE post_media (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  post_id       BIGINT UNSIGNED NOT NULL,
  media_type    ENUM('image','video') NOT NULL,
  url           VARCHAR(500) NOT NULL,
  thumbnail_url VARCHAR(500) NULL,
  position_no   TINYINT UNSIGNED NOT NULL DEFAULT 0,
  CONSTRAINT fk_pm_post FOREIGN KEY (post_id) REFERENCES posts(id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE post_likes (
  post_id     BIGINT UNSIGNED NOT NULL,
  user_id     BIGINT UNSIGNED NOT NULL,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (post_id, user_id),
  CONSTRAINT fk_pl_post FOREIGN KEY (post_id) REFERENCES posts(id) ON DELETE CASCADE,
  CONSTRAINT fk_pl_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE post_comments (
  id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  post_id     BIGINT UNSIGNED NOT NULL,
  user_id     BIGINT UNSIGNED NOT NULL,
  body        VARCHAR(1000) NOT NULL,
  is_hidden   TINYINT(1) NOT NULL DEFAULT 0,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleted_at  DATETIME NULL,
  KEY idx_pc_post (post_id, created_at),
  CONSTRAINT fk_pc_post FOREIGN KEY (post_id) REFERENCES posts(id) ON DELETE CASCADE,
  CONSTRAINT fk_pc_user FOREIGN KEY (user_id) REFERENCES users(id)
) ENGINE=InnoDB;

CREATE TABLE stories (
  id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  author_id   BIGINT UNSIGNED NOT NULL,
  media_type  ENUM('image','video') NOT NULL,
  media_url   VARCHAR(500) NOT NULL,
  caption     VARCHAR(255) NULL,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at  DATETIME NOT NULL,                      -- created_at + 24h
  is_hidden   TINYINT(1) NOT NULL DEFAULT 0,
  KEY idx_story_active (expires_at, author_id),
  CONSTRAINT fk_st_author FOREIGN KEY (author_id) REFERENCES users(id)
) ENGINE=InnoDB;

CREATE TABLE story_views (
  story_id   BIGINT UNSIGNED NOT NULL,
  viewer_id  BIGINT UNSIGNED NOT NULL,
  viewed_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (story_id, viewer_id),
  CONSTRAINT fk_sv_story  FOREIGN KEY (story_id)  REFERENCES stories(id) ON DELETE CASCADE,
  CONSTRAINT fk_sv_viewer FOREIGN KEY (viewer_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- Admin dashboard needs "reports that need review"
CREATE TABLE content_reports (
  id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  reporter_id  BIGINT UNSIGNED NOT NULL,
  target_type  ENUM('post','comment','story','user') NOT NULL,
  target_id    BIGINT UNSIGNED NOT NULL,
  reason       VARCHAR(500) NULL,
  status       ENUM('open','reviewed','dismissed','actioned') NOT NULL DEFAULT 'open',
  handled_by   BIGINT UNSIGNED NULL,
  handled_at   DATETIME NULL,
  created_at   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_cr_status (status, created_at),
  KEY idx_cr_target (target_type, target_id),
  CONSTRAINT fk_cr_reporter FOREIGN KEY (reporter_id) REFERENCES users(id),
  CONSTRAINT fk_cr_handler  FOREIGN KEY (handled_by)  REFERENCES users(id)
) ENGINE=InnoDB;

-- =====================================================================
-- 8. CHAT (one group per match + admin announcements)
-- The client wants an AUTOMATIC GROUP CHAT PER MATCH, not only user-to-user DMs.
-- =====================================================================

CREATE TABLE conversations (
  id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  type        ENUM('match_group','direct') NOT NULL,
  match_id    BIGINT UNSIGNED NULL UNIQUE,                -- set for match_group
  name        VARCHAR(150) NULL,                          -- "Padel . Urban Padel Club . 12.10.2026"
  status      ENUM('open','read_only') NOT NULL DEFAULT 'open',
  closed_at   DATETIME NULL,                              -- match end + 24h => read-only (never deleted)
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT fk_cv_match FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE conversation_members (
  id                   BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  conversation_id      BIGINT UNSIGNED NOT NULL,
  user_id              BIGINT UNSIGNED NOT NULL,
  joined_at            DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  left_at              DATETIME NULL,                     -- cancelled player keeps read access
  last_read_message_id BIGINT UNSIGNED NULL,
  is_muted             TINYINT(1) NOT NULL DEFAULT 0,
  UNIQUE KEY uq_cm (conversation_id, user_id),
  KEY idx_cm_user (user_id),
  CONSTRAINT fk_cm_conv FOREIGN KEY (conversation_id) REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_cm_user FOREIGN KEY (user_id)         REFERENCES users(id)
) ENGINE=InnoDB;

CREATE TABLE messages (
  id               BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  conversation_id  BIGINT UNSIGNED NOT NULL,
  sender_id        BIGINT UNSIGNED NULL,                  -- NULL for system messages
  message_type     ENUM('text','image','system') NOT NULL DEFAULT 'text',
  body             TEXT NULL,
  media_url        VARCHAR(500) NULL,
  created_at       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleted_at       DATETIME NULL,
  KEY idx_msg_conv (conversation_id, id),
  CONSTRAINT fk_msg_conv   FOREIGN KEY (conversation_id) REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_msg_sender FOREIGN KEY (sender_id)       REFERENCES users(id)
) ENGINE=InnoDB;

-- Admin announcements: pinned read-only channel, delivered in each user's language
CREATE TABLE announcements (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  created_by    BIGINT UNSIGNED NOT NULL,
  published_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT fk_an_user FOREIGN KEY (created_by) REFERENCES users(id)
) ENGINE=InnoDB;

CREATE TABLE announcement_translations (
  announcement_id  BIGINT UNSIGNED NOT NULL,
  language         CHAR(2) NOT NULL,
  title            VARCHAR(200) NOT NULL,
  body             TEXT NOT NULL,
  PRIMARY KEY (announcement_id, language),
  CONSTRAINT fk_at_an FOREIGN KEY (announcement_id) REFERENCES announcements(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- =====================================================================
-- 9. NOTIFICATIONS (in-app inbox; push/email are sent from these)
-- Store i18n KEYS + params, render in the user's language at send time.
-- =====================================================================

CREATE TABLE notifications (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id       BIGINT UNSIGNED NOT NULL,
  type          VARCHAR(60) NOT NULL,                     -- join_request, match_cancelled, score_to_validate, ...
  title_key     VARCHAR(100) NOT NULL,
  body_key      VARCHAR(100) NOT NULL,
  params        JSON NULL,
  related_type  VARCHAR(30) NULL,
  related_id    BIGINT UNSIGNED NULL,
  priority      ENUM('normal','high') NOT NULL DEFAULT 'normal',
  is_read       TINYINT(1) NOT NULL DEFAULT 0,
  push_sent_at  DATETIME NULL,
  created_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  read_at       DATETIME NULL,
  KEY idx_n_user (user_id, is_read, created_at),
  CONSTRAINT fk_n_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- =====================================================================
-- 10. SUPPORT TICKETS (client's last message)
-- =====================================================================

CREATE TABLE ticket_categories (
  id                INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  code              VARCHAR(50) NOT NULL UNIQUE,
  name_key          VARCHAR(100) NOT NULL,
  default_priority  ENUM('low','medium','high') NOT NULL DEFAULT 'medium',
  is_active         TINYINT(1) NOT NULL DEFAULT 1
) ENGINE=InnoDB;

CREATE TABLE tickets (
  id                 BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,     -- show as T-000123
  user_id            BIGINT UNSIGNED NOT NULL,
  category_id        INT UNSIGNED NOT NULL,                          -- mandatory
  subject            VARCHAR(200) NULL,
  status             ENUM('open','in_progress','waiting_for_user','resolved','closed') NOT NULL DEFAULT 'open',
  priority           ENUM('low','medium','high') NOT NULL DEFAULT 'medium',
  user_marked_urgent TINYINT(1) NOT NULL DEFAULT 0,                  -- admin still decides final priority
  assigned_admin_id  BIGINT UNSIGNED NULL,
  related_match_id   BIGINT UNSIGNED NULL,
  reported_user_id   BIGINT UNSIGNED NULL,                           -- for "Report a Player"
  first_response_at  DATETIME NULL,                                  -- avg first response time
  resolved_at        DATETIME NULL,                                  -- avg resolution time
  closed_at          DATETIME NULL,
  created_at         DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at         DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  KEY idx_t_admin_list (status, priority, category_id, created_at),
  KEY idx_t_user (user_id, created_at),
  CONSTRAINT fk_t_user     FOREIGN KEY (user_id)           REFERENCES users(id),
  CONSTRAINT fk_t_cat      FOREIGN KEY (category_id)       REFERENCES ticket_categories(id),
  CONSTRAINT fk_t_admin    FOREIGN KEY (assigned_admin_id) REFERENCES users(id),
  CONSTRAINT fk_t_match    FOREIGN KEY (related_match_id)  REFERENCES matches(id),
  CONSTRAINT fk_t_reported FOREIGN KEY (reported_user_id)  REFERENCES users(id)
) ENGINE=InnoDB;

CREATE TABLE ticket_messages (
  id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  ticket_id    BIGINT UNSIGNED NOT NULL,
  sender_id    BIGINT UNSIGNED NOT NULL,
  sender_role  ENUM('user','admin') NOT NULL,
  body         TEXT NOT NULL,
  created_at   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_tm_ticket (ticket_id, created_at),
  CONSTRAINT fk_tm_ticket FOREIGN KEY (ticket_id) REFERENCES tickets(id) ON DELETE CASCADE,
  CONSTRAINT fk_tm_sender FOREIGN KEY (sender_id) REFERENCES users(id)
) ENGINE=InnoDB;

CREATE TABLE ticket_attachments (
  id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  ticket_id   BIGINT UNSIGNED NOT NULL,
  message_id  BIGINT UNSIGNED NULL,
  url         VARCHAR(500) NOT NULL,
  mime_type   VARCHAR(100) NULL,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT fk_ta_ticket  FOREIGN KEY (ticket_id)  REFERENCES tickets(id) ON DELETE CASCADE,
  CONSTRAINT fk_ta_message FOREIGN KEY (message_id) REFERENCES ticket_messages(id) ON DELETE SET NULL
) ENGINE=InnoDB;

-- =====================================================================
-- 11. ADMIN, MODERATION, SYSTEM
-- =====================================================================

-- Append-only: level corrections, suspensions, dispute resolutions, club edits...
CREATE TABLE audit_logs (
  id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  actor_id     BIGINT UNSIGNED NULL,
  action       VARCHAR(80) NOT NULL,
  target_type  VARCHAR(40) NOT NULL,
  target_id    BIGINT UNSIGNED NULL,
  before_json  JSON NULL,
  after_json   JSON NULL,
  reason       VARCHAR(500) NULL,
  ip_address   VARCHAR(45) NULL,
  created_at   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_al_target (target_type, target_id, created_at),
  KEY idx_al_actor (actor_id, created_at),
  CONSTRAINT fk_al_actor FOREIGN KEY (actor_id) REFERENCES users(id)
) ENGINE=InnoDB;

-- Warnings / temporary restriction on rated matches / suspensions (client: never reduce level as punishment)
CREATE TABLE user_sanctions (
  id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id     BIGINT UNSIGNED NOT NULL,
  type        ENUM('warning','rated_match_restriction','suspension') NOT NULL,
  reason      VARCHAR(500) NULL,
  starts_at   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  ends_at     DATETIME NULL,
  issued_by   BIGINT UNSIGNED NOT NULL,
  revoked_at  DATETIME NULL,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_sanc_user (user_id, type, ends_at),
  CONSTRAINT fk_sanc_user   FOREIGN KEY (user_id)   REFERENCES users(id),
  CONSTRAINT fk_sanc_issuer FOREIGN KEY (issued_by) REFERENCES users(id)
) ENGINE=InnoDB;

-- Transactional outbox: write the event in the SAME transaction as the data change,
-- a Celery worker processes it (rating update, notification, auto post ...)
CREATE TABLE outbox_events (
  id              BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  event_type      VARCHAR(80) NOT NULL,                   -- ScoreConfirmed, MatchCancelled, ...
  aggregate_type  VARCHAR(40) NOT NULL,
  aggregate_id    BIGINT UNSIGNED NOT NULL,
  payload         JSON NOT NULL,
  status          ENUM('pending','processed','failed') NOT NULL DEFAULT 'pending',
  attempts        TINYINT UNSIGNED NOT NULL DEFAULT 0,
  available_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  created_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  processed_at    DATETIME NULL,
  KEY idx_outbox_pending (status, available_at)
) ENGINE=InnoDB;

-- =====================================================================
-- 12. OPTIONAL - from the V2 PDF (build only if confirmed in scope)
-- =====================================================================

CREATE TABLE user_preferences (
  user_id               BIGINT UNSIGNED PRIMARY KEY,
  preferred_radius_km   SMALLINT UNSIGNED NULL,
  preferred_sports      JSON NULL,
  preferred_club_ids    JSON NULL,
  preferred_weekdays    JSON NULL,
  preferred_time_slots  JSON NULL,
  opponent_level_min    DECIMAL(4,2) NULL,
  opponent_level_max    DECIMAL(4,2) NULL,
  CONSTRAINT fk_pref_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE favorite_partners (
  user_id     BIGINT UNSIGNED NOT NULL,
  partner_id  BIGINT UNSIGNED NOT NULL,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (user_id, partner_id),
  CONSTRAINT fk_fp_user    FOREIGN KEY (user_id)    REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_fp_partner FOREIGN KEY (partner_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE badges (
  id        INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  code      VARCHAR(50) NOT NULL UNIQUE,
  name_key  VARCHAR(100) NOT NULL
) ENGINE=InnoDB;

CREATE TABLE user_badges (
  user_id    BIGINT UNSIGNED NOT NULL,
  badge_id   INT UNSIGNED NOT NULL,
  earned_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (user_id, badge_id),
  CONSTRAINT fk_ub_user  FOREIGN KEY (user_id)  REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_ub_badge FOREIGN KEY (badge_id) REFERENCES badges(id)
) ENGINE=InnoDB;

-- =====================================================================
-- 13. SEED DATA
-- =====================================================================

INSERT INTO sports (code, name, allows_solo, allows_duo, scoring_unit) VALUES
 ('padel','Padel',0,1,'games'),
 ('tennis','Tennis',1,1,'games'),
 ('badminton','Badminton',1,1,'points'),
 ('squash','Squash',1,0,'points');

INSERT INTO sport_rating_config (sport_id) SELECT id FROM sports;

INSERT INTO ticket_categories (code, name_key, default_priority) VALUES
 ('account_profile','ticket.cat.account_profile','medium'),
 ('match_reservation','ticket.cat.match_reservation','medium'),
 ('scores_results','ticket.cat.scores_results','high'),
 ('clubs','ticket.cat.clubs','low'),
 ('community_content','ticket.cat.community_content','medium'),
 ('technical_bugs','ticket.cat.technical_bugs','medium'),
 ('report_player','ticket.cat.report_player','high'),
 ('other','ticket.cat.other','low');