-- =====================================================================
-- Gam'eya - Constraint, trigger and business-rule tests (FINAL VERSION)
-- Every test runs inside a transaction that is ROLLED BACK, so the database never changes.
-- Header format:   -- T## [REJECT:<text that must appear in the error>] description
--                  -- T## [ACCEPT] description
-- A REJECT test passes ONLY if the LAST statement fails with the expected message
-- (so a test cannot pass because of an unrelated error). An ACCEPT test passes if nothing fails.
-- If the last statement is a SELECT, its rows are shown as evidence.
-- To try one test by hand in DB Browser: run its statements, then press Revert Changes.
-- =====================================================================

-- T01 [REJECT:Rule 1] Overlapping holding for share 1 (Mona already holds it from 2026-07-05)
INSERT INTO share_holding (share_id, person_id, from_date) VALUES (1, 5, '2026-09-01');

-- T02 [REJECT:Rule 1] Making holding 8 (Karim) start before Youssef's holding of share 7 ends (UPDATE path)
UPDATE share_holding SET from_date = '2026-01-01' WHERE holding_id = 8;

-- T03 [ACCEPT] Adjacent holdings are allowed: Karim leaves on 2026-12-01 and Salma starts the same day (to_date is exclusive)
UPDATE share_holding SET to_date = '2026-12-01', end_reason = 'replaced' WHERE holding_id = 8;
INSERT INTO share_holding (share_id, person_id, from_date) VALUES (7, 14, '2026-12-01');
SELECT holding_id, person_id, from_date, to_date, end_reason FROM share_holding WHERE share_id = 7 ORDER BY from_date;

-- T04 [REJECT:CHECK constraint failed: to_date IS NULL OR to_date > from_date] A holding that ends before it starts (holding 7 starts 2026-07-05)
UPDATE share_holding SET to_date = '2026-01-01' WHERE holding_id = 7;

-- T05 [REJECT:CHECK constraint failed] A holding with an end_reason but no end date
UPDATE share_holding SET end_reason = 'dropout' WHERE holding_id = 1;

-- T06 [REJECT:Rule 2] A guarantor guaranteeing his own share (holding 6 belongs to Heba, person 5)
INSERT INTO guarantee (holding_id, guarantor_id, from_date) VALUES (6, 5, '2026-12-01');

-- T07 [REJECT:FOREIGN KEY constraint failed] A guarantee for a holding that does not exist
INSERT INTO guarantee (holding_id, guarantor_id, from_date) VALUES (999, 12, '2026-12-01');

-- T08 [REJECT:UNIQUE constraint failed: contribution.round_id, contribution.share_id] A second contribution for the same share in the same round
INSERT INTO contribution (round_id, share_id, amount_due) VALUES (1, 1, 1000);
