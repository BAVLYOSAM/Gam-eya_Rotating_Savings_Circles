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

-- ---------------------------------------------------------------------
-- 2. CIRCLE: one gam'eya with its rules
-- ---------------------------------------------------------------------
CREATE TABLE circle (
    circle_id        INTEGER PRIMARY KEY,
    name             TEXT NOT NULL,
    organizer_id     INTEGER NOT NULL REFERENCES person(person_id),
    share_amount     NUMERIC NOT NULL CHECK (share_amount > 0),
    total_shares     INTEGER NOT NULL CHECK (total_shares > 1),
    grace_days       INTEGER NOT NULL DEFAULT 0 CHECK (grace_days >= 0),
    penalty_per_day  NUMERIC NOT NULL DEFAULT 0 CHECK (penalty_per_day >= 0),
    start_date       TEXT NOT NULL CHECK (date(start_date) IS start_date),
    status           TEXT NOT NULL CHECK (status IN ('active', 'closed'))
);

-- ---------------------------------------------------------------------
-- 3. SHARE: the unit that pays every round and receives the pot once per cycle
-- ---------------------------------------------------------------------
CREATE TABLE share (
    share_id   INTEGER PRIMARY KEY,
    circle_id  INTEGER NOT NULL REFERENCES circle(circle_id),
    share_no   INTEGER NOT NULL CHECK (share_no > 0),
    UNIQUE (circle_id, share_no)
);

-- ---------------------------------------------------------------------
-- 4. SHARE_HOLDING: who owns a share and for which period (to_date is EXCLUSIVE)
-- ---------------------------------------------------------------------
CREATE TABLE share_holding (
    holding_id  INTEGER PRIMARY KEY,
    share_id    INTEGER NOT NULL REFERENCES share(share_id),
    person_id   INTEGER NOT NULL REFERENCES person(person_id),
    from_date   TEXT NOT NULL CHECK (date(from_date) IS from_date),
    to_date     TEXT CHECK (date(to_date) IS to_date),
    end_reason  TEXT CHECK (end_reason IN ('dropout', 'replaced', 'transfer')),
    UNIQUE (share_id, from_date),
    CHECK (to_date IS NULL OR to_date > from_date),
    CHECK ((to_date IS NULL AND end_reason IS NULL)
        OR (to_date IS NOT NULL AND end_reason IS NOT NULL))
);

-- ---------------------------------------------------------------------
-- 5. GUARANTEE: a guarantor covers a holding for a period
-- ---------------------------------------------------------------------
CREATE TABLE guarantee (
    guarantee_id  INTEGER PRIMARY KEY,
    holding_id    INTEGER NOT NULL REFERENCES share_holding(holding_id),
    guarantor_id  INTEGER NOT NULL REFERENCES person(person_id),
    from_date     TEXT NOT NULL CHECK (date(from_date) IS from_date),
    to_date       TEXT CHECK (date(to_date) IS to_date),
    UNIQUE (holding_id, guarantor_id, from_date),
    CHECK (to_date IS NULL OR to_date > from_date)
);

-- ---------------------------------------------------------------------
-- 6. CYCLE: one complete pass through all shares of a circle
-- ---------------------------------------------------------------------
CREATE TABLE cycle (
    cycle_id    INTEGER PRIMARY KEY,
    circle_id   INTEGER NOT NULL REFERENCES circle(circle_id),
    cycle_no    INTEGER NOT NULL CHECK (cycle_no > 0),
    start_date  TEXT NOT NULL CHECK (date(start_date) IS start_date),
    UNIQUE (circle_id, cycle_no)
);

-- ---------------------------------------------------------------------
-- 7. CIRCLE_ROUND: one monthly event (not called ROUND: that is an SQL function)
-- ---------------------------------------------------------------------
CREATE TABLE circle_round (
    round_id  INTEGER PRIMARY KEY,
    cycle_id  INTEGER NOT NULL REFERENCES cycle(cycle_id),
    round_no  INTEGER NOT NULL CHECK (round_no > 0),
    due_date  TEXT NOT NULL CHECK (date(due_date) IS due_date),
    UNIQUE (cycle_id, round_no),
    UNIQUE (cycle_id, due_date)
);

-- ---------------------------------------------------------------------
-- 8. TURN_SWAP: an approved exchange of turns between two shares
-- ---------------------------------------------------------------------
CREATE TABLE turn_swap (
    swap_id      INTEGER PRIMARY KEY,
    cycle_id     INTEGER NOT NULL REFERENCES cycle(cycle_id),
    share_a      INTEGER NOT NULL REFERENCES share(share_id),
    share_b      INTEGER NOT NULL REFERENCES share(share_id),
    approved_by  INTEGER NOT NULL REFERENCES person(person_id),
    swap_date    TEXT NOT NULL CHECK (date(swap_date) IS swap_date),
    CHECK (share_a <> share_b),
    -- Rule 8b (exactly two versions per swap): a swap row is only allowed to COMMIT if swap_complete
    -- says that it already has its two turn versions. DEFERRED = checked at COMMIT, so the swap and
    -- its two turn versions must be inserted together inside ONE transaction (BEGIN ... COMMIT).
    CONSTRAINT swap_has_two_versions FOREIGN KEY (swap_id) REFERENCES swap_complete(swap_id)
        DEFERRABLE INITIALLY DEFERRED
);

-- ---------------------------------------------------------------------
-- 9. TURN_ASSIGNMENT: versions of "which share receives the pot in this round".
--    Version 1 = original order (no swap). A swap adds a new version; nothing is overwritten.
-- ---------------------------------------------------------------------
CREATE TABLE turn_assignment (
    round_id    INTEGER NOT NULL REFERENCES circle_round(round_id),
    version_no  INTEGER NOT NULL CHECK (version_no > 0),
    share_id    INTEGER NOT NULL REFERENCES share(share_id),
    swap_id     INTEGER REFERENCES turn_swap(swap_id),
    PRIMARY KEY (round_id, version_no),
    UNIQUE (round_id, swap_id),
    CHECK ((version_no = 1 AND swap_id IS NULL)
        OR (version_no > 1 AND swap_id IS NOT NULL))
);

-- ---------------------------------------------------------------------
-- 9b. SWAP_COMPLETE: INTERNAL helper table, NOT an entity of the conceptual model (it is not in the E-R diagram).
--     It holds the swap_id of every swap that already has EXACTLY two turn versions, one for share_a and one for
--     share_b. Only the triggers below write to it. The deferred foreign key of turn_swap points here, so a swap
--     with zero, one or three turn versions can never be committed.
-- ---------------------------------------------------------------------
CREATE TABLE swap_complete (
    swap_id INTEGER PRIMARY KEY
);

-- ---------------------------------------------------------------------
-- 10. CONTRIBUTION: the obligation of one share to pay for one round
-- ---------------------------------------------------------------------
CREATE TABLE contribution (
    contribution_id  INTEGER PRIMARY KEY,
    round_id         INTEGER NOT NULL REFERENCES circle_round(round_id),
    share_id         INTEGER NOT NULL REFERENCES share(share_id),
    amount_due       NUMERIC NOT NULL CHECK (amount_due > 0),
    UNIQUE (round_id, share_id)
);

-- ---------------------------------------------------------------------
-- 11. PAYMENT: one real transfer of money towards a contribution.
--     The payer is the holder of the share on the due date or his guarantor.
--     (A "paid by guarantor" flag is NOT stored: it is derived, see v_guarantor_payment.)
-- ---------------------------------------------------------------------
CREATE TABLE payment (
    payment_id       INTEGER PRIMARY KEY,
    contribution_id  INTEGER NOT NULL REFERENCES contribution(contribution_id),
    paid_by          INTEGER NOT NULL REFERENCES person(person_id),
    amount           NUMERIC NOT NULL CHECK (amount > 0),
    paid_date        TEXT NOT NULL CHECK (date(paid_date) IS paid_date)
);

-- ---------------------------------------------------------------------
-- 12. PENALTY: a charge for a late contribution (can be waived)
-- ---------------------------------------------------------------------
CREATE TABLE penalty (
    penalty_id       INTEGER PRIMARY KEY,
    contribution_id  INTEGER NOT NULL REFERENCES contribution(contribution_id),
    amount           NUMERIC NOT NULL CHECK (amount >= 0),
    assessed_date    TEXT NOT NULL CHECK (date(assessed_date) IS assessed_date),
    status           TEXT NOT NULL CHECK (status IN ('charged', 'waived'))
);

-- ---------------------------------------------------------------------
-- 13. PAYOUT: the pot handed over for a round (at most one per round)
-- ---------------------------------------------------------------------
CREATE TABLE payout (
    payout_id    INTEGER PRIMARY KEY,
    round_id     INTEGER NOT NULL UNIQUE REFERENCES circle_round(round_id),
    share_id     INTEGER NOT NULL REFERENCES share(share_id),
    paid_to      INTEGER NOT NULL REFERENCES person(person_id),
    amount       NUMERIC NOT NULL CHECK (amount > 0),
    payout_date  TEXT NOT NULL CHECK (date(payout_date) IS payout_date),
    UNIQUE (share_id, payout_date)
);

-- ---------------------------------------------------------------------
-- 14. GUARANTOR_REIMBURSEMENT: the member pays back (part of) what a guarantor paid for him
-- ---------------------------------------------------------------------
CREATE TABLE guarantor_reimbursement (
    reimbursement_id  INTEGER PRIMARY KEY,
    payment_id        INTEGER NOT NULL REFERENCES payment(payment_id),
    amount            NUMERIC NOT NULL CHECK (amount > 0),
    reimbursed_date   TEXT NOT NULL CHECK (date(reimbursed_date) IS reimbursed_date)
);

-- Indexes for foreign keys used in joins
CREATE INDEX ix_holding_share    ON share_holding(share_id, from_date);
CREATE INDEX ix_holding_person   ON share_holding(person_id);
CREATE INDEX ix_guarantee_hold   ON guarantee(holding_id);
CREATE INDEX ix_round_cycle      ON circle_round(cycle_id);
CREATE INDEX ix_turn_share       ON turn_assignment(share_id);
CREATE INDEX ix_contrib_share    ON contribution(share_id);
CREATE INDEX ix_payment_contrib  ON payment(contribution_id);
CREATE INDEX ix_payment_payer    ON payment(paid_by);
CREATE INDEX ix_penalty_contrib  ON penalty(contribution_id);
CREATE INDEX ix_payout_share     ON payout(share_id);
CREATE INDEX ix_reimb_payment    ON guarantor_reimbursement(payment_id);

-- =====================================================================
-- VIEWS (used by the queries)
-- =====================================================================

-- The current turn of each round = the highest version
CREATE VIEW v_current_turn AS
SELECT t.round_id, t.version_no, t.share_id, t.swap_id
FROM turn_assignment t
WHERE t.version_no = (SELECT MAX(t2.version_no)
                      FROM turn_assignment t2
                      WHERE t2.round_id = t.round_id);

-- One row per contribution: due, paid, charged penalties, balance, and the person
-- who HELD the share on the due date (the one who owes).
CREATE VIEW v_contribution_balance AS
SELECT c.contribution_id,
       cy.circle_id,
       cy.cycle_id,
       r.round_id,
       r.round_no,
       r.due_date,
       c.share_id,
       h.person_id AS holder_id,
       c.amount_due,
       COALESCE((SELECT SUM(p.amount) FROM payment p
                 WHERE p.contribution_id = c.contribution_id), 0) AS paid,
       COALESCE((SELECT SUM(pe.amount) FROM penalty pe
                 WHERE pe.contribution_id = c.contribution_id
                   AND pe.status = 'charged'), 0)                 AS penalties,
       c.amount_due
         + COALESCE((SELECT SUM(pe.amount) FROM penalty pe
                     WHERE pe.contribution_id = c.contribution_id
                       AND pe.status = 'charged'), 0)
         - COALESCE((SELECT SUM(p.amount) FROM payment p
                     WHERE p.contribution_id = c.contribution_id), 0) AS balance
FROM contribution c
JOIN circle_round r  ON r.round_id = c.round_id
JOIN cycle cy        ON cy.cycle_id = r.cycle_id
JOIN share_holding h ON h.share_id = c.share_id
                    AND r.due_date >= h.from_date
                    AND (h.to_date IS NULL OR r.due_date < h.to_date);

-- Payments made by someone other than the holder (the guarantor), with the debt that is left.
-- The member (holder on the due date) owes this money to the guarantor.
CREATE VIEW v_guarantor_payment AS
SELECT pay.payment_id,
       cy.circle_id,
       r.round_no,
       r.due_date,
       h.person_id  AS member_id,
       pay.paid_by  AS guarantor_id,
       pay.paid_date,
       pay.amount   AS paid_for_member,
       COALESCE((SELECT SUM(g.amount) FROM guarantor_reimbursement g
                 WHERE g.payment_id = pay.payment_id), 0) AS reimbursed,
       pay.amount - COALESCE((SELECT SUM(g.amount) FROM guarantor_reimbursement g
                              WHERE g.payment_id = pay.payment_id), 0) AS member_still_owes_guarantor
FROM payment pay
JOIN contribution c  ON c.contribution_id = pay.contribution_id
JOIN circle_round r  ON r.round_id = c.round_id
JOIN cycle cy        ON cy.cycle_id = r.cycle_id
JOIN share_holding h ON h.share_id = c.share_id
                    AND r.due_date >= h.from_date
                    AND (h.to_date IS NULL OR r.due_date < h.to_date)
WHERE pay.paid_by <> h.person_id;

-- =====================================================================
-- BUSINESS RULES that a simple CHECK cannot express -> triggers
-- Each rule has its own message so the tests can prove WHICH rule fired.
-- =====================================================================

-- Rule 1: holdings of the same share must not overlap in time (insert and update)
CREATE TRIGGER trg_holding_no_overlap
BEFORE INSERT ON share_holding
BEGIN
    SELECT RAISE(ABORT, 'Rule 1: holdings of the same share must not overlap')
    WHERE EXISTS (
        SELECT 1 FROM share_holding h
        WHERE h.share_id = NEW.share_id
          AND NEW.from_date < COALESCE(h.to_date, '9999-12-31')
          AND COALESCE(NEW.to_date, '9999-12-31') > h.from_date);
END;

CREATE TRIGGER trg_holding_no_overlap_upd
BEFORE UPDATE OF share_id, from_date, to_date ON share_holding
BEGIN
    SELECT RAISE(ABORT, 'Rule 1: holdings of the same share must not overlap')
    WHERE EXISTS (
        SELECT 1 FROM share_holding h
        WHERE h.share_id = NEW.share_id
          AND h.holding_id <> NEW.holding_id
          AND NEW.from_date < COALESCE(h.to_date, '9999-12-31')
          AND COALESCE(NEW.to_date, '9999-12-31') > h.from_date);
END;

-- Rule 2: the guarantor must be a different person from the holder
CREATE TRIGGER trg_guarantor_not_holder
BEFORE INSERT ON guarantee
BEGIN
    SELECT RAISE(ABORT, 'Rule 2: a guarantor cannot guarantee his own share')
    WHERE NEW.guarantor_id = (SELECT person_id FROM share_holding
                              WHERE holding_id = NEW.holding_id);
END;

-- Rule 3 and Rule 6: a swap involves two shares of the cycle's circle and is approved by the organizer.
-- (The approval itself is mandatory: approved_by is NOT NULL, so every swap has exactly one approver.)
CREATE TRIGGER trg_swap_rules
BEFORE INSERT ON turn_swap
BEGIN
    SELECT RAISE(ABORT, 'Rule 3: both swapped shares must belong to the cycle''s circle')
    WHERE (SELECT circle_id FROM share WHERE share_id = NEW.share_a)
              <> (SELECT circle_id FROM cycle WHERE cycle_id = NEW.cycle_id)
       OR (SELECT circle_id FROM share WHERE share_id = NEW.share_b)
              <> (SELECT circle_id FROM cycle WHERE cycle_id = NEW.cycle_id);
    SELECT RAISE(ABORT, 'Rule 6: a swap can only be approved by the organizer of the circle')
    WHERE NEW.approved_by <> (SELECT ci.organizer_id FROM cycle cy
                              JOIN circle ci ON ci.circle_id = cy.circle_id
                              WHERE cy.cycle_id = NEW.cycle_id);
END;

-- Rule 4: a contribution's share and round must belong to the same circle
CREATE TRIGGER trg_contribution_same_circle
BEFORE INSERT ON contribution
BEGIN
    SELECT RAISE(ABORT, 'Rule 4: share and round must belong to the same circle')
    WHERE (SELECT circle_id FROM share WHERE share_id = NEW.share_id)
              <> (SELECT cy.circle_id FROM circle_round r
                  JOIN cycle cy ON cy.cycle_id = r.cycle_id
                  WHERE r.round_id = NEW.round_id);
END;

-- Rule 10: a circle cannot have more shares or more rounds per cycle than its total_shares
CREATE TRIGGER trg_share_limit
BEFORE INSERT ON share
BEGIN
    SELECT RAISE(ABORT, 'Rule 10: share_no is larger than total_shares of the circle')
    WHERE NEW.share_no > (SELECT total_shares FROM circle WHERE circle_id = NEW.circle_id);
END;

CREATE TRIGGER trg_round_limit
BEFORE INSERT ON circle_round
BEGIN
    SELECT RAISE(ABORT, 'Rule 10: round_no is larger than total_shares of the circle')
    WHERE NEW.round_no > (SELECT ci.total_shares FROM cycle cy
                          JOIN circle ci ON ci.circle_id = cy.circle_id
                          WHERE cy.cycle_id = NEW.cycle_id);
END;

-- Rules 7, 8, 8b, 9: versions of the turn order (Rule 8 plus UNIQUE(round_id, swap_id) mean a swap can change only two rounds;
-- Rule 8b stops a third version of the same swap; the "not fewer than two" half is the deferred FK swap_has_two_versions)
CREATE TRIGGER trg_turn_version
BEFORE INSERT ON turn_assignment
BEGIN
    SELECT RAISE(ABORT, 'Rule 7: version_no must be the next version of this round')
    WHERE NEW.version_no <> COALESCE((SELECT MAX(version_no) FROM turn_assignment
                                      WHERE round_id = NEW.round_id), 0) + 1;
    SELECT RAISE(ABORT, 'Rule 7: the share must belong to the circle of the round')
    WHERE (SELECT circle_id FROM share WHERE share_id = NEW.share_id)
              <> (SELECT cy.circle_id FROM circle_round r
                  JOIN cycle cy ON cy.cycle_id = r.cycle_id
                  WHERE r.round_id = NEW.round_id);
    SELECT RAISE(ABORT, 'Rule 8: a swap version must exchange the previous share with the swap partner')
    WHERE NEW.swap_id IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM turn_swap s
        JOIN circle_round r ON r.round_id = NEW.round_id
        WHERE s.swap_id = NEW.swap_id
          AND s.cycle_id = r.cycle_id
          AND ((s.share_a = (SELECT share_id FROM turn_assignment WHERE round_id = NEW.round_id
                             ORDER BY version_no DESC LIMIT 1) AND s.share_b = NEW.share_id)
            OR (s.share_b = (SELECT share_id FROM turn_assignment WHERE round_id = NEW.round_id
                             ORDER BY version_no DESC LIMIT 1) AND s.share_a = NEW.share_id)));
    SELECT RAISE(ABORT, 'Rule 8b: a swap creates exactly two turn versions, this swap already has two')
    WHERE NEW.swap_id IS NOT NULL
      AND (SELECT COUNT(*) FROM turn_assignment WHERE swap_id = NEW.swap_id) >= 2;
    SELECT RAISE(ABORT, 'Rule 9: the pot of this round was already paid out, its turn cannot change')
    WHERE NEW.version_no > 1
      AND EXISTS (SELECT 1 FROM payout WHERE round_id = NEW.round_id);
END;

-- Rule 8b (atomic part): keep swap_complete in step with turn_assignment.
-- A swap is complete when it has exactly two versions: one that gives a share to share_a and one to share_b.
CREATE TRIGGER trg_swap_complete_ins
AFTER INSERT ON turn_assignment
WHEN NEW.swap_id IS NOT NULL
BEGIN
    INSERT OR IGNORE INTO swap_complete (swap_id)
    SELECT s.swap_id FROM turn_swap s
    WHERE s.swap_id = NEW.swap_id
      AND (SELECT COUNT(*) FROM turn_assignment t WHERE t.swap_id = s.swap_id) = 2
      AND EXISTS (SELECT 1 FROM turn_assignment t WHERE t.swap_id = s.swap_id AND t.share_id = s.share_a)
      AND EXISTS (SELECT 1 FROM turn_assignment t WHERE t.swap_id = s.swap_id AND t.share_id = s.share_b);
END;

CREATE TRIGGER trg_swap_complete_del
AFTER DELETE ON turn_assignment
WHEN OLD.swap_id IS NOT NULL
BEGIN
    DELETE FROM swap_complete WHERE swap_id = OLD.swap_id;
END;

CREATE TRIGGER trg_swap_complete_upd
AFTER UPDATE OF share_id, swap_id ON turn_assignment
BEGIN
    DELETE FROM swap_complete WHERE swap_id IN (OLD.swap_id, NEW.swap_id);
    INSERT OR IGNORE INTO swap_complete (swap_id)
    SELECT s.swap_id FROM turn_swap s
    WHERE s.swap_id IN (OLD.swap_id, NEW.swap_id)
      AND (SELECT COUNT(*) FROM turn_assignment t WHERE t.swap_id = s.swap_id) = 2
      AND EXISTS (SELECT 1 FROM turn_assignment t WHERE t.swap_id = s.swap_id AND t.share_id = s.share_a)
      AND EXISTS (SELECT 1 FROM turn_assignment t WHERE t.swap_id = s.swap_id AND t.share_id = s.share_b);
END;

-- Rule 11: the payer is the holder of the share on the due date, or an active guarantor of that holding
CREATE TRIGGER trg_payment_payer
BEFORE INSERT ON payment
BEGIN
    SELECT RAISE(ABORT, 'Rule 11: the payer must be the holder on the due date or his guarantor')
    WHERE NOT EXISTS (
        SELECT 1
        FROM contribution c
        JOIN circle_round r  ON r.round_id = c.round_id
        JOIN share_holding h ON h.share_id = c.share_id
                            AND r.due_date >= h.from_date
                            AND (h.to_date IS NULL OR r.due_date < h.to_date)
        WHERE c.contribution_id = NEW.contribution_id
          AND (h.person_id = NEW.paid_by
               OR EXISTS (SELECT 1 FROM guarantee g
                          WHERE g.holding_id = h.holding_id
                            AND g.guarantor_id = NEW.paid_by
                            AND NEW.paid_date >= g.from_date
                            AND (g.to_date IS NULL OR NEW.paid_date < g.to_date))));
END;

-- Rules 12, 13, 14: reimbursement of a guarantor payment
CREATE TRIGGER trg_reimbursement_rules
BEFORE INSERT ON guarantor_reimbursement
BEGIN
    SELECT RAISE(ABORT, 'Rule 12: only a payment made by a guarantor can be reimbursed')
    WHERE NOT EXISTS (SELECT 1 FROM v_guarantor_payment v WHERE v.payment_id = NEW.payment_id);
    SELECT RAISE(ABORT, 'Rule 13: reimbursements cannot be more than the guarantor paid')
    WHERE NEW.amount + COALESCE((SELECT SUM(amount) FROM guarantor_reimbursement
                                 WHERE payment_id = NEW.payment_id), 0)
          > (SELECT amount FROM payment WHERE payment_id = NEW.payment_id);
    SELECT RAISE(ABORT, 'Rule 14: a reimbursement cannot be before the guarantor payment')
    WHERE NEW.reimbursed_date < (SELECT paid_date FROM payment WHERE payment_id = NEW.payment_id);
END;

-- Rule 15: a penalty is charged after the due date
CREATE TRIGGER trg_penalty_after_due
BEFORE INSERT ON penalty
BEGIN
    SELECT RAISE(ABORT, 'Rule 15: a penalty must be assessed after the due date')
    WHERE NEW.assessed_date <= (SELECT r.due_date FROM contribution c
                                JOIN circle_round r ON r.round_id = c.round_id
                                WHERE c.contribution_id = NEW.contribution_id);
END;

-- Rules 5a, 5b, 5c: a payout goes to the share that holds the CURRENT turn, on or after the due date,
-- and to the person who is the holder of that share on the payout date (insert and update)
CREATE TRIGGER trg_payout_rules
BEFORE INSERT ON payout
BEGIN
    SELECT RAISE(ABORT, 'Rule 5a: payout share is not the current turn of this round')
    WHERE NEW.share_id IS NOT (SELECT share_id FROM v_current_turn WHERE round_id = NEW.round_id);
    SELECT RAISE(ABORT, 'Rule 5b: payout date is before the due date of the round')
    WHERE NEW.payout_date < (SELECT due_date FROM circle_round WHERE round_id = NEW.round_id);
    SELECT RAISE(ABORT, 'Rule 5c: paid_to is not the holder of the share on the payout date')
    WHERE NOT EXISTS (SELECT 1 FROM share_holding h
                      WHERE h.share_id = NEW.share_id AND h.person_id = NEW.paid_to
                        AND NEW.payout_date >= h.from_date
                        AND (h.to_date IS NULL OR NEW.payout_date < h.to_date));
END;

CREATE TRIGGER trg_payout_rules_upd
BEFORE UPDATE OF round_id, share_id, paid_to, payout_date ON payout
BEGIN
    SELECT RAISE(ABORT, 'Rule 5a: payout share is not the current turn of this round')
    WHERE NEW.share_id IS NOT (SELECT share_id FROM v_current_turn WHERE round_id = NEW.round_id);
    SELECT RAISE(ABORT, 'Rule 5b: payout date is before the due date of the round')
    WHERE NEW.payout_date < (SELECT due_date FROM circle_round WHERE round_id = NEW.round_id);
    SELECT RAISE(ABORT, 'Rule 5c: paid_to is not the holder of the share on the payout date')
    WHERE NOT EXISTS (SELECT 1 FROM share_holding h
                      WHERE h.share_id = NEW.share_id AND h.person_id = NEW.paid_to
                        AND NEW.payout_date >= h.from_date
                        AND (h.to_date IS NULL OR NEW.payout_date < h.to_date));
END;
