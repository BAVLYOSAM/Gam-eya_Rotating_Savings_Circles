-- =====================================================================
-- Gam'eya (Rotating Savings Circles) - Database schema (DDL)  -  FINAL VERSION
-- DBMS: SQLite 3 (runs in DB Browser for SQLite)
-- 14 model tables + 1 internal helper table (swap_complete), 3 views, 16 triggers.
-- Dates are stored as text in ISO format YYYY-MM-DD.
-- IMPORTANT: foreign keys must be ON. In DB Browser: Edit Pragmas -> Foreign Keys (checked).
-- =====================================================================

PRAGMA foreign_keys = ON;

DROP VIEW  IF EXISTS v_guarantor_payment;
DROP VIEW  IF EXISTS v_contribution_balance;
DROP VIEW  IF EXISTS v_current_turn;
DROP TABLE IF EXISTS guarantor_reimbursement;
DROP TABLE IF EXISTS penalty;
DROP TABLE IF EXISTS payment;
DROP TABLE IF EXISTS payout;
DROP TABLE IF EXISTS contribution;
DROP TABLE IF EXISTS turn_assignment;
DROP TABLE IF EXISTS swap_complete;
DROP TABLE IF EXISTS turn_swap;
DROP TABLE IF EXISTS circle_round;
DROP TABLE IF EXISTS cycle;
DROP TABLE IF EXISTS guarantee;
DROP TABLE IF EXISTS share_holding;
DROP TABLE IF EXISTS share;
DROP TABLE IF EXISTS circle;
DROP TABLE IF EXISTS person;

-- ---------------------------------------------------------------------
-- 1. PERSON: anyone who plays a role (organizer, member, guarantor, payer, receiver)
-- ---------------------------------------------------------------------
CREATE TABLE person (
    person_id    INTEGER PRIMARY KEY,
    full_name    TEXT NOT NULL,
    phone        TEXT UNIQUE CHECK (phone IS NULL OR phone NOT GLOB '*[^0-9]*'),
    national_id  TEXT UNIQUE CHECK (national_id IS NULL
                                    OR (length(national_id) = 14 AND national_id NOT GLOB '*[^0-9]*'))
);
