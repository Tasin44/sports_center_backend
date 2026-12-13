-- =====================================================================
-- Padelink / AceArena - MySQL 8.0 schema (v2, reviewed from db1.sql + details.txt)
-- Roles: admin, player (only two).
-- Conventions:
--   * All DATETIME values are stored in UTC. Convert to Europe/Zurich in the app.
--   * Public IDs (users, matches, posts) use public_id CHAR(36) UUID; internal joins use BIGINT.
--   * Levels use DECIMAL for full precision (display 2 decimals).
--   * POINT columns: MySQL SRID 4326 uses (latitude, longitude) axis order: ST_SRID(POINT(lat,lng),4326).
--   * CHECK constraints need MySQL 8.0.16+.
--
-- CHANGES vs db1.sql (see also the review notes in chat):
--   [1]  users: added phone + phone_verified_at (signup collects phone; verification reserved for future).
--   [2]  Arabic ('ar') added to supported languages (Part 3 of details.txt).
--   [3]  user_settings UNCOMMENTED + extended (auto level post privacy, biometric, radius, notifications).
--   [4]  policy_documents split into policy_documents (doc_type+version) and
--        policy_document_translations (one version -> many languages). Acceptance is per version, not per language.
--   [5]  matches.club_id is now NULLABLE + match_candidate_clubs: when court is NOT booked the creator may pick
--        several clubs (Part 3 item 9). When booked, exactly one club is required (CHECK).
--   [6]  matches: court_reminder_sent_at (reminder is 48h BEFORE, not 24h), score workflow timestamps.
--   [7]  match_score_proposals: auto_confirm_at (5 days, NOT 7), required_confirmations, D+1 / D+3 reminder flags.
--   [8]  user_blocks table added (block user feature).
--   [9]  content_reports: 'message' target type added.
--   [10] posts: removed 'club_court','club_event' types (there is no club role); added rating_history_id
--        to guarantee ONE auto level-up post per threshold crossing.
--   [11] messages: FULLTEXT index for message search; conversations.direct_key makes DM pair unique.
--   [12] match_participants: reliability CHECK + cancel_bucket/credit consistency.
--   [13] score_disputes: rounds_used (max 2 correction rounds), restriction on admin flow.
--   [14] user_sports: provisional threshold documented; added wins/losses counters for stats.
--   [15] clubs: club_sports.courts_count allows 0..255 + is_active kept (deactivate, never delete).
--   [16] Added tickets.auto_priority flag + ticket_messages.email_sent flag; users.suspended_until.
--   [17] announcements: is_pinned/ push tracking; announcement_reads removed (not required).
--   [18] audit_logs / outbox kept unchanged.
-- =====================================================================

CREATE DATABASE IF NOT EXISTS padelink CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE padelink;

-- =====================================================================
-- 1. REFERENCE DATA
-- =====================================================================

-- sports টেবিল:
-- ৪টি খেলার (Padel, Tennis, Badminton, Squash) নিয়ম আলাদা — যেমন Padel শুধু Duo (2v2), Squash শুধু Solo (1v1), আবার Tennis/Padel-এ games আর Badminton/Squash-এ points গোনা হয়।
-- এগুলো টেবিলে রাখলে কোডে হার্ডকোড করতে হয় না, ভুল ডেটা ঢোকে না, এবং ভবিষ্যতে নতুন খেলা যোগ করা সহজ হয়।


CREATE TABLE sports (
  id             TINYINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  code           VARCHAR(20)  NOT NULL UNIQUE,            -- padel, tennis, badminton, squash
  name           VARCHAR(50)  NOT NULL,
  allows_solo    TINYINT(1)   NOT NULL DEFAULT 1,         -- 1v1 (padel = 0, always 2v2)
  allows_duo     TINYINT(1)   NOT NULL DEFAULT 1,         -- 2v2 (squash = 0)
  scoring_unit   ENUM('games','points') NOT NULL,         -- tennis/padel = games, badminton/squash = points
  is_active      TINYINT(1)   NOT NULL DEFAULT 1
) ENGINE=InnoDB;


-- sport_rating_config টেবিল:
-- ক্লায়েন্টের (details.txt, Part 2) স্পষ্ট শর্ত হলো: রেটিং ফর্মুলার p_scale (1.5) এবং margin_coefficient (0.20) প্রতিটি খেলার জন্য আলাদাভাবে পরিবর্তনযোগ্য হতে হবে (লঞ্চের আগে টেস্ট করে ক্যালিব্রেট করার জন্য)
-- এই টেবিল থাকলে কোড বদলানো বা নতুন করে ডিপ্লয় না করেই ডেটাবেস/অ্যাডমিন প্যানেল থেকে প্রতিটি খেলার K, R, M, P মান টিউন করা যাবে।

-- P-scale (1.5) and margin coefficient configurable PER SPORT.
CREATE TABLE sport_rating_config (
  sport_id              TINYINT UNSIGNED PRIMARY KEY,
  p_scale               DECIMAL(5,3) NOT NULL DEFAULT 1.500,
  margin_coefficient    DECIMAL(4,3) NOT NULL DEFAULT 0.200,
  margin_max            DECIMAL(4,3) NOT NULL DEFAULT 1.200,   -- M capped at 1.20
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

-- policy_documents টেবিল:
-- Privacy Policy ও Terms of Service-এর ভার্সন সংরক্ষণ করে। অ্যাডমিন নতুন ভার্সন পাবলিশ করলে ইউজারদের পরবর্তী লগইনে আবার অ্যাক্সেপ্ট করতে হবে।
-- [4] One row per (doc_type, version). Translations live in a child table.
CREATE TABLE policy_documents (
  id            INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  doc_type      ENUM('privacy_policy','terms_of_service') NOT NULL,
  version       VARCHAR(20)  NOT NULL,
  is_current    TINYINT(1)   NOT NULL DEFAULT 0,        -- only one current row per doc_type (enforce in app/trigger)
  published_by  BIGINT UNSIGNED NULL,                   -- admin
  published_at  DATETIME     NULL,
  created_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_policy (doc_type, version),
  KEY idx_policy_current (doc_type, is_current)
) ENGINE=InnoDB;

-- policy_document_translations টেবিল:
-- একই পলিসি ভার্সনের বিভিন্ন ভাষার (fr, en, es, de, it, ar) কনটেন্ট/লিংক আলাদা করে রাখে।
CREATE TABLE policy_document_translations (
  document_id   INT UNSIGNED NOT NULL,
  language      CHAR(2)      NOT NULL,
  content_url   VARCHAR(500) NULL,
  content_body  MEDIUMTEXT   NULL,
  PRIMARY KEY (document_id, language),
  CONSTRAINT chk_pdt_lang CHECK (language IN ('fr','en','es','de','it','ar')),
  CONSTRAINT fk_pdt_doc FOREIGN KEY (document_id) REFERENCES policy_documents(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- =====================================================================
-- 2. USERS & AUTH
-- =====================================================================

-- users টেবিল:
-- সব প্লেয়ার ও অ্যাডমিনের মূল অ্যাকাউন্ট তথ্য (লগইন, রোল, ভাষা, ফোন, ইমেইল ভেরিফিকেশন ও অ্যাকাউন্ট স্ট্যাটাস) সংরক্ষণ করে।
CREATE TABLE users (
  id                 BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  public_id          CHAR(36)     NOT NULL UNIQUE,
  role               ENUM('player','admin') NOT NULL DEFAULT 'player',
  username           VARCHAR(30)  NULL UNIQUE,
  full_name          VARCHAR(100) NOT NULL,
  email              VARCHAR(255) NOT NULL UNIQUE,         -- duplicate email rejected
  password_hash      VARCHAR(255) NOT NULL,
  phone              VARCHAR(30)  NULL,                    -- [1] collected at signup, contact info only
  phone_verified_at  DATETIME     NULL,                    -- [1] reserved for future rollout
  date_of_birth      DATE         NULL,
  gender             ENUM('male','female','other') NULL,
  profile_image_url  VARCHAR(500) NULL,
  language           CHAR(2)      NOT NULL DEFAULT 'fr',   -- [2] fr, en, es, de, it, ar
  email_verified_at  DATETIME     NULL,
  status             ENUM('active','suspended','deleted') NOT NULL DEFAULT 'active',
  suspended_until    DATETIME     NULL,                    -- [16] NULL + suspended = indefinite
  last_login_at      DATETIME     NULL,
  created_at         DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at         DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  deleted_at         DATETIME     NULL,
  CONSTRAINT chk_users_language CHECK (language IN ('fr','en','es','de','it','ar')),
  KEY idx_users_role_status (role, status),
  KEY idx_users_created (created_at)
) ENGINE=InnoDB;

ALTER TABLE policy_documents
  ADD CONSTRAINT fk_pd_admin FOREIGN KEY (published_by) REFERENCES users(id);

-- email_otps টেবিল:
-- ইমেইল ভেরিফিকেশন ও পাসওয়ার্ড রিসেটের ৬-ডিজিট OTP-এর হ্যাশ, মেয়াদ (২৪ ঘণ্টা) ও রিসেন্ড রেট-লিমিট (প্রতি ২ মিনিটে ১ বার) ট্র্যাক করে।
-- 6-digit OTP (email verification / password reset). Store a HASH, never the raw code.
CREATE TABLE email_otps (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id       BIGINT UNSIGNED NOT NULL,
  purpose       ENUM('email_verification','password_reset') NOT NULL,
  code_hash     VARCHAR(255) NOT NULL,
  expires_at    DATETIME NOT NULL,                         -- valid 24h
  attempts      TINYINT UNSIGNED NOT NULL DEFAULT 0,
  consumed_at   DATETIME NULL,
  created_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,   -- "resend max once / 2 min"
  KEY idx_otp_user (user_id, purpose, created_at),
  CONSTRAINT fk_otp_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- refresh_tokens টেবিল:
-- ইউজারের সেভড সেশন চালু রাখে, যাতে প্রতিবার অ্যাপ খোলার সময় নতুন করে পাসওয়ার্ড দিতে না হয় এবং লগআউট/ডিভাইস রিভোক করা যায়।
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

-- device_tokens টেবিল:
-- প্রতিটি ইউজারের মোবাইল/ওয়েব ডিভাইসের পুশ নোটিফিকেশন টোকেন (FCM/APNs) সংরক্ষণ করে।
CREATE TABLE device_tokens (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id       BIGINT UNSIGNED NOT NULL,
  platform      ENUM('ios','android','web') NOT NULL,
  push_token    VARCHAR(512) NOT NULL UNIQUE,
  last_seen_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_dt_user (user_id),
  CONSTRAINT fk_dt_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- user_policy_acceptances টেবিল:
-- কোন ইউজার কোন ভার্সনের Privacy Policy/Terms কখন ও কোন IP থেকে অ্যাক্সেপ্ট করেছে তার আইনি প্রমাণ রাখে (Swiss nLPD ও GDPR-এর জন্য বাধ্যতামূলক)।
-- Proof of consent (nLPD / GDPR): which version, when, from where.
CREATE TABLE user_policy_acceptances (
  id                  BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id             BIGINT UNSIGNED NOT NULL,
  policy_document_id  INT UNSIGNED NOT NULL,
  language            CHAR(2) NULL,                         -- language displayed when accepted
  accepted_at         DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  ip_address          VARCHAR(45) NULL,
  UNIQUE KEY uq_accept (user_id, policy_document_id),
  CONSTRAINT fk_upa_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_upa_doc  FOREIGN KEY (policy_document_id) REFERENCES policy_documents(id)
) ENGINE=InnoDB;

-- user_profiles টেবিল:
-- প্রোফাইল সেটআপের লোকেশন (Nearby players সার্চের জন্য), মূল গোল এবং ক্যাশ করা Reliability Score (%) সংরক্ষণ করে।
-- Created at "setup_profile" step. Location is a map-picked point.
CREATE TABLE user_profiles (
  user_id                     BIGINT UNSIGNED PRIMARY KEY,
  location_label              VARCHAR(255) NULL,
  map_place_id                VARCHAR(255) NULL,
  location                    POINT NOT NULL SRID 4326,
  main_goal                   ENUM('learn','play_for_fun','improve','compete','stay_fit') NULL,
  reliability_percent         DECIMAL(5,2) NULL,                    -- cached; recalculated by a job
  reliability_counted_matches TINYINT UNSIGNED NOT NULL DEFAULT 0,  -- < 5 => "New player"
  reliability_updated_at      DATETIME NULL,
  profile_completed_at        DATETIME NULL,
  updated_at                  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  SPATIAL INDEX sp_user_location (location),
  CONSTRAINT fk_up_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- user_settings টেবিল:
-- ইউজারের প্রাইভেসি ও অ্যাপ সেটিংস (অটো লেভেল-আপ পোস্ট অন/অফ, বায়োমেট্রিক লগইন, নোটিফিকেশন ও সার্চ রেডিয়াস) সংরক্ষণ করে।
-- [3] Settings (auto level-up post privacy, biometric, nearby, notifications)
CREATE TABLE user_settings (
  user_id                   BIGINT UNSIGNED PRIMARY KEY,
  auto_level_post_enabled   TINYINT(1) NOT NULL DEFAULT 1,    -- privacy: auto level-up post (default ON)
  biometric_enabled         TINYINT(1) NOT NULL DEFAULT 0,    -- Face ID / Touch ID quick re-login
  share_location            TINYINT(1) NOT NULL DEFAULT 1,    -- appear in nearby players
  notify_push               TINYINT(1) NOT NULL DEFAULT 1,
  notify_email              TINYINT(1) NOT NULL DEFAULT 1,
  notify_nearby_games       TINYINT(1) NOT NULL DEFAULT 1,
  notify_chat               TINYINT(1) NOT NULL DEFAULT 1,
  search_radius_km          SMALLINT UNSIGNED NOT NULL DEFAULT 20,
  updated_at                DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  CONSTRAINT fk_us_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- user_blocks টেবিল:
-- কোন ইউজার কাকে ব্লক করেছে তা রাখে, যাতে ব্লকড ইউজার প্রোফাইল, পোস্ট বা মেসেজে যোগাযোগ করতে না পারে।
-- [8] Block user (blocked users cannot see/contact the blocker)
CREATE TABLE user_blocks (
  blocker_id  BIGINT UNSIGNED NOT NULL,
  blocked_id  BIGINT UNSIGNED NOT NULL,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (blocker_id, blocked_id),
  KEY idx_ub_blocked (blocked_id),
  CONSTRAINT chk_no_self_block CHECK (blocker_id <> blocked_id),
  CONSTRAINT fk_ubl_blocker FOREIGN KEY (blocker_id) REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_ubl_blocked FOREIGN KEY (blocked_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- =====================================================================
-- 3. SPORTS PROFILE, QUESTIONNAIRE, RATINGS
-- =====================================================================

-- user_sports টেবিল:
-- প্রতিটি ইউজারের প্রতিটি খেলার আলাদা লেভেল (১–১০), জয়-পরাজয় এবং প্রথম ৩ ম্যাচের Provisional স্ট্যাটাস সংরক্ষণ করে।
-- One row per user per sport. Separate level + history per sport.
CREATE TABLE user_sports (
  id                    BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id               BIGINT UNSIGNED NOT NULL,
  sport_id              TINYINT UNSIGNED NOT NULL,
  level                 DECIMAL(10,6) NOT NULL DEFAULT 1.000000,   -- 1.00 to 10.00, full precision
  initial_level         DECIMAL(10,6) NULL,                        -- from questionnaire
  rated_matches_count   INT UNSIGNED NOT NULL DEFAULT 0,           -- validated rated matches
  wins_count            INT UNSIGNED NOT NULL DEFAULT 0,
  losses_count          INT UNSIGNED NOT NULL DEFAULT 0,
  is_provisional        TINYINT(1) GENERATED ALWAYS AS (rated_matches_count < 3) STORED,  -- 3 = sport_rating_config.provisional_matches
  created_at            DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at            DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_user_sport (user_id, sport_id),
  KEY idx_us_sport_level (sport_id, level),
  CONSTRAINT chk_level_range CHECK (level BETWEEN 1 AND 10),
  CONSTRAINT fk_usp_user  FOREIGN KEY (user_id)  REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_usp_sport FOREIGN KEY (sport_id) REFERENCES sports(id)
) ENGINE=InnoDB;

-- sport_questions টেবিল:
-- প্রোফাইল সেটআপের সময় প্রতিটি খেলার প্রাথমিক লেভেল নির্ধারণের প্রশ্নগুলো (i18n key সহ) ডাইনামিকভাবে সংরক্ষণ করে।
CREATE TABLE sport_questions (
  id             INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  sport_id       TINYINT UNSIGNED NOT NULL,
  section        ENUM('experience','skills','goals') NOT NULL,
  code           VARCHAR(50) NOT NULL,
  text_key       VARCHAR(100) NOT NULL,                    -- i18n key
  display_order  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  is_active      TINYINT(1) NOT NULL DEFAULT 1,
  UNIQUE KEY uq_q (sport_id, code),
  CONSTRAINT fk_sq_sport FOREIGN KEY (sport_id) REFERENCES sports(id)
) ENGINE=InnoDB;

-- question_options টেবিল:
-- প্রতিটি প্রশ্নের সম্ভাব্য উত্তর (অপশন) ও তার স্কোর ওয়েট রাখে, যা দিয়ে প্রাথমিক লেভেল হিসাব করা হয়।
CREATE TABLE question_options (
  id             INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  question_id    INT UNSIGNED NOT NULL,
  text_key       VARCHAR(100) NOT NULL,
  score_value    DECIMAL(5,2) NOT NULL DEFAULT 0,
  display_order  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  CONSTRAINT fk_qo_q FOREIGN KEY (question_id) REFERENCES sport_questions(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- user_sport_answers টেবিল:
-- প্রোফাইল সেটআপ বা এডিটের সময় ইউজার কোন প্রশ্নের কোন উত্তর বেছে নিয়েছে তা সংরক্ষণ করে।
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
-- 4. CLUBS (managed by admin dashboard; 37 clubs to be seeded from Nadia's file)
-- =====================================================================

-- clubs টেবিল:
-- রেজিস্টার্ড ৩৭+ ক্লাবের নাম, ঠিকানা, লোকেশন, ফোন ও ওয়েবসাইট রাখে; ম্যাচ তৈরিতে ফ্রি-টেক্সটের বদলে এখান থেকেই ক্লাব সিলেক্ট করতে হয়।
CREATE TABLE clubs (
  id                INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  name              VARCHAR(150) NOT NULL,
  address           VARCHAR(255) NOT NULL,
  city              VARCHAR(100) NOT NULL,
  location          POINT NOT NULL SRID 4326,
  phone             VARCHAR(30)  NULL,
  website           VARCHAR(255) NULL,
  booking_platform  ENUM('sporty','playtomic','club_website','other') NULL,
  booking_url       VARCHAR(500) NULL,
  is_active         TINYINT(1) NOT NULL DEFAULT 1,           -- deactivate instead of delete
  created_by        BIGINT UNSIGNED NULL,
  created_at        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  SPATIAL INDEX sp_club_location (location),
  KEY idx_club_city (city, is_active),
  KEY idx_club_name (name),
  CONSTRAINT fk_club_creator FOREIGN KEY (created_by) REFERENCES users(id)
) ENGINE=InnoDB;

-- club_sports টেবিল:
-- কোন ক্লাবে কোন কোন খেলা আছে এবং প্রতিটি খেলার কয়টি কোর্ট আছে তা নির্ধারণ করে (সার্চে শুধু ওই খেলার ক্লাব দেখানোর জন্য)।
CREATE TABLE club_sports (
  club_id       INT UNSIGNED NOT NULL,
  sport_id      TINYINT UNSIGNED NOT NULL,
  courts_count  TINYINT UNSIGNED NOT NULL DEFAULT 1,
  PRIMARY KEY (club_id, sport_id),
  CONSTRAINT fk_cs_club  FOREIGN KEY (club_id)  REFERENCES clubs(id) ON DELETE CASCADE,
  CONSTRAINT fk_cs_sport FOREIGN KEY (sport_id) REFERENCES sports(id)
) ENGINE=InnoDB;

-- =====================================================================
-- 5. MATCHES
-- Status flow:
--   open -> full -> awaiting_score -> score_pending -> finalized
--                                        |-> disputed -> finalized | closed_0_0
--   open/full -> cancelled
-- =====================================================================

-- matches টেবিল:
-- ম্যাচের মূল তথ্য (খেলা, Solo/Duo, লেভেল রেঞ্জ, সময়, কোর্ট বুকিং স্ট্যাটাস, ৪৮ ঘণ্টার রিমাইন্ডার, রিপাবলিশ ও স্ট্যাটাস ফ্লো) সংরক্ষণ করে।
CREATE TABLE matches (
  id                        BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  public_id                 CHAR(36) NOT NULL UNIQUE,
  creator_id                BIGINT UNSIGNED NOT NULL,
  sport_id                  TINYINT UNSIGNED NOT NULL,
  club_id                   INT UNSIGNED NULL,                    -- [5] registered club (when booked & in list); see match_candidate_clubs when not_booked
  custom_club_name          VARCHAR(150) NULL,                    -- "Others" fallback when booked club is not in registered list
  custom_club_address       VARCHAR(255) NULL,                    -- address/location for "Others" club
  custom_club_lat           DECIMAL(9,6) NULL,                    -- optional coordinates for distance search on "Others" club
  custom_club_lng           DECIMAL(9,6) NULL,
  court_name                VARCHAR(50)  NULL,                    -- optional booked court label/number (e.g. "Court 3")
  match_type                ENUM('solo','duo') NOT NULL,
  total_slots               TINYINT UNSIGNED NOT NULL,            -- solo = 2, duo = 4 (creator included)
  min_level                 DECIMAL(4,2) NULL,                    -- app: within +-1 of creator's own level
  max_level                 DECIMAL(4,2) NULL,
  start_at                  DATETIME NOT NULL,
  duration_minutes          SMALLINT UNSIGNED NOT NULL DEFAULT 90,
  end_at                    DATETIME GENERATED ALWAYS AS (DATE_ADD(start_at, INTERVAL duration_minutes MINUTE)) STORED,
  visibility                ENUM('public','invite_only') NOT NULL DEFAULT 'public',
  court_booking_status      ENUM('booked','not_booked') NOT NULL, -- mandatory, NO default
  court_responsible_user_id BIGINT UNSIGNED NULL,                 -- creator when not_booked
  court_status_updated_at   DATETIME NULL,
  court_reminder_sent_at    DATETIME NULL,                        -- [6] reminder 48h before if still not_booked
  status                    ENUM('open','full','cancelled','awaiting_score','score_pending','disputed','finalized','closed_0_0') NOT NULL DEFAULT 'open',
  is_urgent                 TINYINT(1) NOT NULL DEFAULT 0,        -- "Urgent replacement needed" (< 3h)
  republished_at            DATETIME NULL,
  rematch_of_match_id       BIGINT UNSIGNED NULL,
  notes                     VARCHAR(500) NULL,
  cancelled_at              DATETIME NULL,
  cancel_reason             VARCHAR(255) NULL,
  created_at                DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at                DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  CONSTRAINT chk_slots   CHECK ((match_type='solo' AND total_slots=2) OR (match_type='duo' AND total_slots=4)),
  CONSTRAINT chk_levels  CHECK (min_level IS NULL OR max_level IS NULL OR min_level <= max_level),
  CONSTRAINT chk_booked_club CHECK (
    court_booking_status <> 'booked'
    OR club_id IS NOT NULL
    OR (custom_club_name IS NOT NULL AND custom_club_address IS NOT NULL)
  ),
  KEY idx_m_feed    (status, visibility, start_at),
  KEY idx_m_sport   (sport_id, status, start_at),
  KEY idx_m_club    (club_id, start_at),
  KEY idx_m_creator (creator_id, start_at),
  KEY idx_m_end     (status, end_at),
  KEY idx_m_court_reminder (court_booking_status, court_reminder_sent_at, start_at),
  CONSTRAINT fk_m_creator FOREIGN KEY (creator_id) REFERENCES users(id),
  CONSTRAINT fk_m_sport   FOREIGN KEY (sport_id)   REFERENCES sports(id),
  CONSTRAINT fk_m_club    FOREIGN KEY (club_id)    REFERENCES clubs(id),
  CONSTRAINT fk_m_resp    FOREIGN KEY (court_responsible_user_id) REFERENCES users(id),
  CONSTRAINT fk_m_rematch FOREIGN KEY (rematch_of_match_id) REFERENCES matches(id)
) ENGINE=InnoDB;

-- match_candidate_clubs টেবিল:
-- কোর্ট আগে থেকে বুক করা না থাকলে ক্রিয়েটর যে একাধিক সম্ভাব্য ক্লাবে খেলতে রাজি, সেই তালিকা সংরক্ষণ করে।
-- [5] Clubs the creator is willing to play at when the court is NOT yet booked (multi-select).
CREATE TABLE match_candidate_clubs (
  match_id  BIGINT UNSIGNED NOT NULL,
  club_id   INT UNSIGNED NOT NULL,
  PRIMARY KEY (match_id, club_id),
  CONSTRAINT fk_mcc_match FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE,
  CONSTRAINT fk_mcc_club  FOREIGN KEY (club_id)  REFERENCES clubs(id)
) ENGINE=InnoDB;

-- match_participants টেবিল:
-- ম্যাচে কারা অংশগ্রহণ করছে, কোন টিমে (A/B), ম্যাচ শুরুর লেভেল স্ন্যাপশট এবং উপস্থিতি/ক্যান্সেলেশন অনুযায়ী Reliability Credit সংরক্ষণ করে।
CREATE TABLE match_participants (
  id                    BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  match_id              BIGINT UNSIGNED NOT NULL,
  user_id               BIGINT UNSIGNED NOT NULL,
  team                  ENUM('A','B') NULL,
  participant_role      ENUM('creator','player') NOT NULL DEFAULT 'player',
  status                ENUM('joined','cancelled','removed') NOT NULL DEFAULT 'joined',
  joined_at             DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  left_at               DATETIME NULL,
  level_snapshot        DECIMAL(10,6) NULL,                       -- level at match start
  attendance_status     ENUM('pending','attended','no_show') NOT NULL DEFAULT 'pending',
  cancel_bucket         ENUM('over_48h','between_24_48h','under_24h') NULL,
  reliability_credit    DECIMAL(3,2) NULL,                        -- 1 / 0.75 / 0.50 / 0 ; NULL = excluded (cancel >= 48h)
  created_at            DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_mp (match_id, user_id),
  KEY idx_mp_user (user_id, status, match_id),
  CONSTRAINT chk_credit CHECK (reliability_credit IS NULL OR reliability_credit IN (0,0.50,0.75,1)),
  CONSTRAINT fk_mp_match FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE,
  CONSTRAINT fk_mp_user  FOREIGN KEY (user_id)  REFERENCES users(id)
) ENGINE=InnoDB;

-- match_join_requests টেবিল:
-- ওপেন ম্যাচে জয়েন করার রিকোয়েস্ট রাখে; ক্রিয়েটর অ্যাক্সেপ্ট করলেই কেবল প্লেয়ার ম্যাচে যুক্ত হয়।
-- "Join" => request to the creator, who accepts or declines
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

-- match_invite_links টেবিল:
-- প্রতিটি ম্যাচের ইউনিক শেয়ার লিংক/টোকেন সংরক্ষণ করে, বিশেষ করে invite-only ম্যাচে অন্যদের আমন্ত্রণ জানানোর জন্য।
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

-- match_invitations টেবিল:
-- নির্দিষ্ট কোনো প্লেয়ারকে সরাসরি (ইউজারনেম/প্রোফাইল থেকে) ম্যাচে ইনভাইট করা ও তার স্ট্যাটাস ট্র্যাক করে।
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

-- match_waitlist টেবিল:
-- ম্যাচ ফুল থাকলে অপেক্ষমাণ প্লেয়ারদের সিরিয়াল রাখে; কেউ ক্যান্সেল করলে পাবলিক রিপাবলিশের আগে ওয়েটলিস্টের প্রথম জনকে নোটিফাই করা হয়।
-- First person on the waitlist is contacted before public republication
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
-- Only the organiser enters round 0. Max 2 correction rounds in total per match.
-- =====================================================================

-- match_score_proposals টেবিল:
-- অর্গানাইজারের দেওয়া মূল স্কোর (round 0) ও ডিসপিউট হলে সর্বোচ্চ ২টি কারেকশন প্রপোজাল (round 1–2), ৫ দিনের অটো-কনফার্ম এবং D+1/D+3 রিমাইন্ডার ট্র্যাক করে।
CREATE TABLE match_score_proposals (
  id                      BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  match_id                BIGINT UNSIGNED NOT NULL,
  round_no                TINYINT UNSIGNED NOT NULL,
  proposed_by             BIGINT UNSIGNED NOT NULL,
  winner_side             ENUM('A','B') NOT NULL,
  note                    VARCHAR(500) NULL,
  required_confirmations  TINYINT UNSIGNED NOT NULL,                 -- [7] singles: 2 (proposer+opponent), doubles: 3
  status                  ENUM('pending','confirmed','rejected','auto_confirmed','superseded') NOT NULL DEFAULT 'pending',
  auto_confirm_at         DATETIME NOT NULL,                         -- [7] created_at + 5 days (NOT 7)
  reminder_d1_sent_at     DATETIME NULL,                             -- [7] Day 1 reminder
  reminder_d3_sent_at     DATETIME NULL,                             -- [7] Day 3 reminder
  created_at              DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  resolved_at             DATETIME NULL,
  UNIQUE KEY uq_proposal (match_id, round_no),
  KEY idx_msp_auto (status, auto_confirm_at),
  CONSTRAINT chk_round CHECK (round_no BETWEEN 0 AND 2),
  CONSTRAINT fk_msp_match FOREIGN KEY (match_id)    REFERENCES matches(id) ON DELETE CASCADE,
  CONSTRAINT fk_msp_user  FOREIGN KEY (proposed_by) REFERENCES users(id)
) ENGINE=InnoDB;

-- match_score_sets টেবিল:
-- প্রতিটি স্কোর প্রপোজালের সেট-বাই-সেট স্কোর (আনলিমিটেড "+ Add Set") এবং আলাদা ম্যাচ টাই-ব্রেক (যা মার্জিন M থেকে বাদ যায়) সংরক্ষণ করে।
CREATE TABLE match_score_sets (
  id                BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  proposal_id       BIGINT UNSIGNED NOT NULL,
  set_no            TINYINT UNSIGNED NOT NULL,                  -- unlimited sets ("+ Add Set")
  team_a_score      SMALLINT UNSIGNED NOT NULL,
  team_b_score      SMALLINT UNSIGNED NOT NULL,
  is_match_tiebreak TINYINT(1) NOT NULL DEFAULT 0,              -- excluded from margin M
  UNIQUE KEY uq_set (proposal_id, set_no),
  CONSTRAINT fk_mss_proposal FOREIGN KEY (proposal_id) REFERENCES match_score_proposals(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- score_confirmations টেবিল:
-- কোন প্লেয়ার স্কোর কনফার্ম বা রিজেক্ট করেছে তা রাখে (1v1-এ অপোনেন্ট, 2v2-এ ৪ জনে ৩ জন কনফার্ম লাগবে এবং ২ ঘণ্টার ব্লক তুলতেও এটি চেক হয়)।
-- A reject counts as "action taken" (player is not blocked while dispute pending).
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

-- score_disputes টেবিল:
-- স্কোর নিয়ে বিরোধ হলে তা রেকর্ড করে, সর্বোচ্চ ২ রাউন্ড কারেকশন ও অ্যাডমিন রিভিউ/০–০ ক্লোজ হিস্ট্রি ট্র্যাক করে।
CREATE TABLE score_disputes (
  id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  match_id     BIGINT UNSIGNED NOT NULL UNIQUE,
  opened_by    BIGINT UNSIGNED NOT NULL,
  rounds_used  TINYINT UNSIGNED NOT NULL DEFAULT 1,             -- [13] max 2
  status       ENUM('open','resolved','closed_0_0') NOT NULL DEFAULT 'open',
  resolution   ENUM('original','proposed','admin_0_0') NULL,
  resolved_by  BIGINT UNSIGNED NULL,                            -- NULL when system closed it (0-0 after 2 rounds)
  admin_note   VARCHAR(1000) NULL,
  opened_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  resolved_at  DATETIME NULL,
  KEY idx_sd_status (status, opened_at),
  CONSTRAINT chk_rounds_used CHECK (rounds_used BETWEEN 1 AND 2),
  CONSTRAINT fk_sd_match FOREIGN KEY (match_id)    REFERENCES matches(id) ON DELETE CASCADE,
  CONSTRAINT fk_sd_open  FOREIGN KEY (opened_by)   REFERENCES users(id),
  CONSTRAINT fk_sd_res   FOREIGN KEY (resolved_by) REFERENCES users(id)
) ENGINE=InnoDB;

-- match_results টেবিল:
-- ম্যাচের চূড়ান্ত রেজাল্ট (win বা administrative 0–0) রাখে এবং rating_applied_at দিয়ে নিশ্চিত করে যে রেটিং ফর্মুলা প্রতিটি ম্যাচে কেবল একবারই প্রয়োগ হয়।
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

-- attendance_contests টেবিল:
-- কোনো প্লেয়ারকে ভুল করে no-show মার্ক করা হলে সে আপত্তি (contest) করতে পারে এবং অ্যাডমিন তা সমাধান করে।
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

-- rating_history টেবিল:
-- প্রতিটি লেভেল পরিবর্তনের পূর্ণ অডিট লগ (আগের লেভেল, নতুন লেভেল, K/R/M/P, ব্যাখ্যা ও অ্যাডমিন ম্যানুয়াল কারেকশন) সংরক্ষণ করে।
-- Full audit of every rating change. Admin corrections are inserted here too (match_id NULL).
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
  reason_key      VARCHAR(100) NULL,
  changed_by      BIGINT UNSIGNED NULL,        -- admin id for manual corrections
  note            VARCHAR(500) NULL,
  created_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_rh_once (match_id, user_id),   -- NULL match_id (initial/admin) is allowed multiple times
  KEY idx_rh_user (user_id, sport_id, created_at),
  CONSTRAINT fk_rh_user  FOREIGN KEY (user_id)    REFERENCES users(id),
  CONSTRAINT fk_rh_sport FOREIGN KEY (sport_id)   REFERENCES sports(id),
  CONSTRAINT fk_rh_match FOREIGN KEY (match_id)   REFERENCES matches(id),
  CONSTRAINT fk_rh_admin FOREIGN KEY (changed_by) REFERENCES users(id)
) ENGINE=InnoDB;

-- =====================================================================
-- 7. COMMUNITY
-- =====================================================================

-- posts টেবিল:
-- কমিউনিটি ফিডের সাধারণ পোস্ট, অটো লেভেল-আপ পোস্ট (পূর্ণ সংখ্যা পার হলে) ও রিম্যাচ পোস্ট এবং অ্যাডমিন হাইড স্ট্যাটাস সংরক্ষণ করে।
CREATE TABLE posts (
  id                BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  public_id         CHAR(36) NOT NULL UNIQUE,
  author_id         BIGINT UNSIGNED NOT NULL,
  post_type         ENUM('user','level_up','rematch') NOT NULL DEFAULT 'user',  -- [10]
  body              TEXT NULL,
  sport_id          TINYINT UNSIGNED NULL,
  match_id          BIGINT UNSIGNED NULL,
  rating_history_id BIGINT UNSIGNED NULL UNIQUE,   -- [10] one level_up post per rating change
  meta              JSON NULL,                     -- e.g. {"new_level":5,"sport":"padel"}
  like_count        INT UNSIGNED NOT NULL DEFAULT 0,
  comment_count     INT UNSIGNED NOT NULL DEFAULT 0,
  is_hidden         TINYINT(1) NOT NULL DEFAULT 0,
  hidden_by         BIGINT UNSIGNED NULL,
  hidden_at         DATETIME NULL,
  created_at        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleted_at        DATETIME NULL,
  KEY idx_posts_feed (is_hidden, created_at),
  KEY idx_posts_author (author_id, created_at),
  CONSTRAINT fk_p_author FOREIGN KEY (author_id) REFERENCES users(id),
  CONSTRAINT fk_p_sport  FOREIGN KEY (sport_id)  REFERENCES sports(id),
  CONSTRAINT fk_p_match  FOREIGN KEY (match_id)  REFERENCES matches(id),
  CONSTRAINT fk_p_hider  FOREIGN KEY (hidden_by) REFERENCES users(id),
  CONSTRAINT fk_p_rh     FOREIGN KEY (rating_history_id) REFERENCES rating_history(id)
) ENGINE=InnoDB;

-- post_media টেবিল:
-- একটি পোস্টের সাথে যুক্ত একাধিক ছবি বা ভিডিওর URL ও ক্রম সংরক্ষণ করে।
CREATE TABLE post_media (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  post_id       BIGINT UNSIGNED NOT NULL,
  media_type    ENUM('image','video') NOT NULL,
  url           VARCHAR(500) NOT NULL,
  thumbnail_url VARCHAR(500) NULL,
  position_no   TINYINT UNSIGNED NOT NULL DEFAULT 0,
  CONSTRAINT fk_pm_post FOREIGN KEY (post_id) REFERENCES posts(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- post_likes টেবিল:
-- কোন ইউজার কোন পোস্টে লাইক দিয়েছে তা রাখে এবং একই ইউজারের ডুপ্লিকেট লাইক আটকায়।
CREATE TABLE post_likes (
  post_id     BIGINT UNSIGNED NOT NULL,
  user_id     BIGINT UNSIGNED NOT NULL,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (post_id, user_id),
  CONSTRAINT fk_pl_post FOREIGN KEY (post_id) REFERENCES posts(id) ON DELETE CASCADE,
  CONSTRAINT fk_pl_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- post_comments টেবিল:
-- কমিউনিটি পোস্টের কমেন্টগুলো ও অ্যাডমিন মডারেশন (হাইড/ডিলিট) সংরক্ষণ করে।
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

-- stories টেবিল:
-- ২৪ ঘণ্টার জন্য দৃশ্যমান ছবি/ভিডিও স্টোরি সংরক্ষণ করে।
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

-- story_views টেবিল:
-- কোন ইউজার কোন স্টোরি দেখেছে তা ট্র্যাক করে।
CREATE TABLE story_views (
  story_id   BIGINT UNSIGNED NOT NULL,
  viewer_id  BIGINT UNSIGNED NOT NULL,
  viewed_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (story_id, viewer_id),
  CONSTRAINT fk_sv_story  FOREIGN KEY (story_id)  REFERENCES stories(id) ON DELETE CASCADE,
  CONSTRAINT fk_sv_viewer FOREIGN KEY (viewer_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- content_reports টেবিল:
-- আপত্তিকর পোস্ট, কমেন্ট, স্টোরি, মেসেজ বা ইউজার রিপোর্ট সংরক্ষণ করে, যা অ্যাডমিন ড্যাশবোর্ডে রিভিউ ও অ্যাকশন নেওয়ার জন্য দেখানো হয়।
CREATE TABLE content_reports (
  id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  reporter_id  BIGINT UNSIGNED NOT NULL,
  target_type  ENUM('post','comment','story','user','message') NOT NULL,   -- [9]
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
-- 8. CHAT (one group per match + direct messages + admin announcements)
-- Open/Closed tab = conversations.status (open / read_only).
-- =====================================================================

-- conversations টেবিল:
-- প্রতিটি ম্যাচের অটোমেটিক গ্রুপ চ্যাট (ম্যাচ শেষের ২৪ ঘণ্টা পর read-only) এবং ইউজার-টু-ইউজার ডাইরেক্ট মেসেজ (Open/Closed ট্যাব সহ) পরিচালনা করে।
CREATE TABLE conversations (
  id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  type        ENUM('match_group','direct') NOT NULL,
  match_id    BIGINT UNSIGNED NULL UNIQUE,                -- set for match_group
  direct_key  VARCHAR(80) NULL UNIQUE,                    -- [11] 'minUserId:maxUserId' => one DM per pair
  name        VARCHAR(150) NULL,                          -- "Padel . Urban Padel Club . 12.10.2026"
  status      ENUM('open','read_only') NOT NULL DEFAULT 'open',
  closed_at   DATETIME NULL,                              -- match end + 24h => read-only (never deleted)
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_cv_status (status, type),
  CONSTRAINT chk_cv_kind CHECK ((type='match_group' AND match_id IS NOT NULL) OR (type='direct' AND match_id IS NULL)),
  CONSTRAINT fk_cv_match FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- conversation_members টেবিল:
-- চ্যাটে কারা মেম্বার, কে ক্যান্সেল করে বের হয়ে গেছে (তবে আগের মেসেজ পড়তে পারবে) এবং সর্বশেষ পড়া মেসেজ ট্র্যাক করে।
CREATE TABLE conversation_members (
  id                   BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  conversation_id      BIGINT UNSIGNED NOT NULL,
  user_id              BIGINT UNSIGNED NOT NULL,
  joined_at            DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  left_at              DATETIME NULL,                     -- cancelled player keeps read access, cannot post
  last_read_message_id BIGINT UNSIGNED NULL,
  is_muted             TINYINT(1) NOT NULL DEFAULT 0,
  UNIQUE KEY uq_cm (conversation_id, user_id),
  KEY idx_cm_user (user_id),
  CONSTRAINT fk_cm_conv FOREIGN KEY (conversation_id) REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_cm_user FOREIGN KEY (user_id)         REFERENCES users(id)
) ENGINE=InnoDB;

-- messages টেবিল:
-- গ্রুপ ও ডাইরেক্ট চ্যাটের টেক্সট/ছবি/সিস্টেম মেসেজ সংরক্ষণ করে এবং FULLTEXT ইনডেক্সের মাধ্যমে মেসেজ সার্চ সাপোর্ট করে।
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
  FULLTEXT KEY ft_msg_body (body),                        -- [11] message search bar
  CONSTRAINT fk_msg_conv   FOREIGN KEY (conversation_id) REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_msg_sender FOREIGN KEY (sender_id)       REFERENCES users(id)
) ENGINE=InnoDB;

-- announcements টেবিল:
-- অ্যাডমিনের পিন করা রিড-অনলি অ্যানাউন্সমেন্ট চ্যানেলের ঘোষণা ও পুশ স্ট্যাটাস সংরক্ষণ করে।
-- Admin announcements: pinned read-only channel for everyone, shown in each user's language
CREATE TABLE announcements (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  created_by    BIGINT UNSIGNED NOT NULL,
  published_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  push_sent_at  DATETIME NULL,
  CONSTRAINT fk_an_user FOREIGN KEY (created_by) REFERENCES users(id)
) ENGINE=InnoDB;

-- announcement_translations টেবিল:
-- প্রতিটি অ্যানাউন্সমেন্টের একাধিক ভাষার অনুবাদ রাখে, যাতে প্রত্যেক ইউজার নিজের ভাষায় নোটিফিকেশন ও লেখা পায়।
CREATE TABLE announcement_translations (
  announcement_id  BIGINT UNSIGNED NOT NULL,
  language         CHAR(2) NOT NULL,
  title            VARCHAR(200) NOT NULL,
  body             TEXT NOT NULL,
  PRIMARY KEY (announcement_id, language),
  CONSTRAINT chk_at_lang CHECK (language IN ('fr','en','es','de','it','ar')),
  CONSTRAINT fk_at_an FOREIGN KEY (announcement_id) REFERENCES announcements(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- =====================================================================
-- 9. NOTIFICATIONS (store i18n KEYS + params, render in user's language)
-- =====================================================================

-- notifications টেবিল:
-- ইন-অ্যাপ নোটিফিকেশন ইনবক্স (i18n key + params সহ), যেখান থেকে ইউজারের ভাষায় পুশ/ইমেইল পাঠানো হয়।
CREATE TABLE notifications (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id       BIGINT UNSIGNED NOT NULL,
  type          VARCHAR(60) NOT NULL,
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
-- 10. SUPPORT TICKETS
-- =====================================================================

-- ticket_categories টেবিল:
-- সাপোর্ট টিকিটের ৮টি বাধ্যতামূলক ক্যাটাগরি ও প্রতিটির ডিফল্ট প্রায়োরিটি (Low/Medium/High) সংরক্ষণ করে।
CREATE TABLE ticket_categories (
  id                INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  code              VARCHAR(50) NOT NULL UNIQUE,
  name_key          VARCHAR(100) NOT NULL,
  default_priority  ENUM('low','medium','high') NOT NULL DEFAULT 'medium',
  is_active         TINYINT(1) NOT NULL DEFAULT 1
) ENGINE=InnoDB;

-- tickets টেবিল:
-- ইউজারের সাপোর্ট/কমপ্লেইন্ট টিকিট, ৫টি স্ট্যাটাস, প্রায়োরিটি, অ্যাসাইনড অ্যাডমিন এবং রেসপন্স/রিজোলিউশন টাইম মেট্রিক্স সংরক্ষণ করে।
CREATE TABLE tickets (
  id                 BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,     -- show as T-000123
  user_id            BIGINT UNSIGNED NOT NULL,
  category_id        INT UNSIGNED NOT NULL,                          -- mandatory
  subject            VARCHAR(200) NULL,
  status             ENUM('open','in_progress','waiting_for_user','resolved','closed') NOT NULL DEFAULT 'open',
  priority           ENUM('low','medium','high') NOT NULL DEFAULT 'medium',
  priority_set_by_admin TINYINT(1) NOT NULL DEFAULT 0,               -- [16] 0 = automatic from category
  user_marked_urgent TINYINT(1) NOT NULL DEFAULT 0,
  assigned_admin_id  BIGINT UNSIGNED NULL,
  related_match_id   BIGINT UNSIGNED NULL,
  reported_user_id   BIGINT UNSIGNED NULL,
  first_response_at  DATETIME NULL,
  resolved_at        DATETIME NULL,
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

-- ticket_messages টেবিল:
-- প্রতিটি টিকিটের ভেতরে ইউজার ও অ্যাডমিনের মধ্যে সম্পূর্ণ কথোপকথন এবং পুশ/ইমেইল পাঠানোর রেকর্ড রাখে।
CREATE TABLE ticket_messages (
  id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  ticket_id    BIGINT UNSIGNED NOT NULL,
  sender_id    BIGINT UNSIGNED NOT NULL,
  sender_role  ENUM('user','admin') NOT NULL,
  body         TEXT NOT NULL,
  push_sent_at DATETIME NULL,                                        -- [16] push to user on admin reply
  email_sent_at DATETIME NULL,                                       -- [16] complementary email
  created_at   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_tm_ticket (ticket_id, created_at),
  CONSTRAINT fk_tm_ticket FOREIGN KEY (ticket_id) REFERENCES tickets(id) ON DELETE CASCADE,
  CONSTRAINT fk_tm_sender FOREIGN KEY (sender_id) REFERENCES users(id)
) ENGINE=InnoDB;

-- ticket_attachments টেবিল:
-- টিকিট বা রিপ্লাইয়ের সাথে যুক্ত স্ক্রিনশট/ছবির লিংক সংরক্ষণ করে।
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

-- audit_logs টেবিল:
-- অ্যাডমিনের সব গুরুত্বপূর্ণ কাজের (লেভেল কারেকশন, সাসপেনশন, ডিসপিউট সমাধান, ক্লাব এডিট) অপরিবর্তনীয় অডিট ট্রেইল সংরক্ষণ করে।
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

-- user_sanctions টেবিল:
-- বারবার ডিসপিউট বা অনিয়মের জন্য ওয়ার্নিং, রেটেড ম্যাচে সাময়িক নিষেধাজ্ঞা বা অ্যাকাউন্ট সাসপেনশন রেকর্ড করে (শাস্তি হিসেবে লেভেল কমানো যাবে না)।
-- Warnings / temporary restriction on rated matches / suspensions (never reduce level as punishment)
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

-- outbox_events টেবিল:
-- ডেটাবেস ট্রানজ্যাকশনের সাথে সাথে ইভেন্ট জমা রাখে, যাতে ব্যাকগ্রাউন্ড ওয়ার্কার নিরাপদে রেটিং আপডেট, পুশ নোটিফিকেশন ও অটো পোস্ট প্রসেস করতে পারে।
-- Transactional outbox processed by a worker (rating update, notification, auto post ...)
CREATE TABLE outbox_events (
  id              BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  event_type      VARCHAR(80) NOT NULL,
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
-- 12. OPTIONAL (build only if confirmed in scope)
-- =====================================================================

-- user_preferences টেবিল (ঐচ্ছিক):
-- ম্যাচ খোঁজার জন্য ইউজারের পছন্দের রেডিয়াস, খেলা, ক্লাব, বার ও সময় সংরক্ষণ করে।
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

-- favorite_partners টেবিল (ঐচ্ছিক):
-- ইউজারের পছন্দের খেলার পার্টনারদের তালিকা রাখে, যাতে সহজে আবার ইনভাইট করা যায়।
CREATE TABLE favorite_partners (
  user_id     BIGINT UNSIGNED NOT NULL,
  partner_id  BIGINT UNSIGNED NOT NULL,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (user_id, partner_id),
  CONSTRAINT fk_fp_user    FOREIGN KEY (user_id)    REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_fp_partner FOREIGN KEY (partner_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- badges টেবিল (ঐচ্ছিক):
-- অ্যাপে অর্জনযোগ্য অ্যাচিভমেন্ট ব্যাজগুলোর তালিকা (i18n key সহ) সংরক্ষণ করে।
CREATE TABLE badges (
  id        INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  code      VARCHAR(50) NOT NULL UNIQUE,
  name_key  VARCHAR(100) NOT NULL
) ENGINE=InnoDB;

-- user_badges টেবিল (ঐচ্ছিক):
-- কোন ইউজার কোন ব্যাজ কখন অর্জন করেছে তা সংরক্ষণ করে।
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
