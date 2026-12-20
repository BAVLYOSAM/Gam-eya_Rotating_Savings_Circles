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

-- T09 [REJECT:Rule 3] A swap that mixes a share of circle 1 with a share of circle 2
INSERT INTO turn_swap (cycle_id, share_a, share_b, approved_by, swap_date) VALUES (1, 2, 13, 1, '2026-12-01');

-- T10 [REJECT:Rule 6] A swap approved by Omar, who is not the organizer of circle 1
INSERT INTO turn_swap (cycle_id, share_a, share_b, approved_by, swap_date) VALUES (1, 10, 11, 4, '2026-12-01');

-- T11 [REJECT:CHECK constraint failed: share_a <> share_b] A swap of a share with itself
INSERT INTO turn_swap (cycle_id, share_a, share_b, approved_by, swap_date) VALUES (1, 10, 10, 1, '2026-12-01');

-- T12 [REJECT:Rule 10] A 13th share in a circle with 12 shares
INSERT INTO share (circle_id, share_no) VALUES (1, 13);

-- T13 [REJECT:Rule 10] A 13th round in a cycle of a 12-share circle
INSERT INTO circle_round (cycle_id, round_no, due_date) VALUES (1, 13, '2027-07-05');

-- T14 [REJECT:Rule 4] A contribution whose share (circle 2) and round (circle 1) belong to different circles
INSERT INTO contribution (round_id, share_id, amount_due) VALUES (7, 13, 500);

-- T15 [REJECT:CHECK constraint failed: amount > 0] A negative payment (the payer is valid, so only the CHECK can fail)
INSERT INTO payment (contribution_id, paid_by, amount, paid_date) VALUES (1, 1, -50, '2026-07-05');

-- T16 [REJECT:CHECK constraint failed: date(due_date) IS due_date] An impossible date
UPDATE circle_round SET due_date = '2027-13-45' WHERE round_id = 12;

-- T17 [REJECT:CHECK constraint failed] A national id that contains letters
INSERT INTO person (full_name, phone, national_id) VALUES ('Test Person', '01099999999', 'ABCDEFGHIJKLMN');

-- T18 [REJECT:UNIQUE constraint failed: person.phone] A phone number that already belongs to Mona
INSERT INTO person (full_name, phone) VALUES ('Test Person', '01000000001');

-- T19 [REJECT:Rule 11] A stranger (Salma) pays Tarek's unpaid contribution of round 4
INSERT INTO payment (contribution_id, paid_by, amount, paid_date)
VALUES ((SELECT contribution_id FROM contribution WHERE round_id = 4 AND share_id = 9), 14, 1000, '2026-12-05');

-- T20 [ACCEPT] Tarek's guarantor Mahmoud pays Tarek's unpaid round 4: it appears as a guarantor payment and Tarek owes Mahmoud
INSERT INTO payment (contribution_id, paid_by, amount, paid_date)
VALUES ((SELECT contribution_id FROM contribution WHERE round_id = 4 AND share_id = 9), 15, 1000, '2026-12-05');
SELECT member_id, guarantor_id, paid_for_member, reimbursed, member_still_owes_guarantor FROM v_guarantor_payment WHERE round_no = 4 AND circle_id = 1;

-- T21 [ACCEPT] Youssef (who left on 2026-10-25) pays his own old debt of 200: he was the holder on the due date, so it is accepted
INSERT INTO payment (contribution_id, paid_by, amount, paid_date)
VALUES ((SELECT contribution_id FROM contribution WHERE round_id = 4 AND share_id = 7), 6, 200, '2026-11-30');
SELECT holder_id, amount_due, paid, balance FROM v_contribution_balance WHERE round_id = 4 AND share_id = 7;

-- T22 [REJECT:Rule 11] Karim (the new holder, not the holder on 2026-10-05, not a guarantor) pays Youssef's old debt
INSERT INTO payment (contribution_id, paid_by, amount, paid_date)
VALUES ((SELECT contribution_id FROM contribution WHERE round_id = 4 AND share_id = 7), 13, 200, '2026-11-30');

-- T23 [REJECT:Rule 12] Reimbursing a payment that the holder paid himself (Mona, round 1)
INSERT INTO guarantor_reimbursement (payment_id, amount, reimbursed_date)
VALUES ((SELECT p.payment_id FROM payment p JOIN contribution c ON c.contribution_id = p.contribution_id
         WHERE c.round_id = 1 AND c.share_id = 1), 100, '2026-12-01');

-- T24 [REJECT:Rule 13] Heba has already repaid 500 of Nour's 1,080: repaying another 600 would be too much
INSERT INTO guarantor_reimbursement (payment_id, amount, reimbursed_date)
VALUES ((SELECT p.payment_id FROM payment p JOIN contribution c ON c.contribution_id = p.contribution_id
         WHERE c.round_id = 3 AND c.share_id = 6), 600, '2026-12-01');

-- T25 [REJECT:Rule 14] A reimbursement dated before the guarantor payment (paid 2026-09-12)
INSERT INTO guarantor_reimbursement (payment_id, amount, reimbursed_date)
VALUES ((SELECT p.payment_id FROM payment p JOIN contribution c ON c.contribution_id = p.contribution_id
         WHERE c.round_id = 3 AND c.share_id = 6), 10, '2026-09-01');

-- T26 [ACCEPT] Heba repays the remaining 580: the debt to Nour becomes 0
INSERT INTO guarantor_reimbursement (payment_id, amount, reimbursed_date)
VALUES ((SELECT p.payment_id FROM payment p JOIN contribution c ON c.contribution_id = p.contribution_id
         WHERE c.round_id = 3 AND c.share_id = 6), 580, '2026-12-01');
SELECT member_id, guarantor_id, paid_for_member, reimbursed, member_still_owes_guarantor FROM v_guarantor_payment WHERE round_no = 3 AND circle_id = 1;

-- T27 [REJECT:Rule 15] A penalty assessed on the due date itself (round 4, due 2026-10-05)
INSERT INTO penalty (contribution_id, amount, assessed_date, status)
VALUES ((SELECT contribution_id FROM contribution WHERE round_id = 4 AND share_id = 9), 20, '2026-10-05', 'charged');

-- T28 [ACCEPT] A penalty on a contribution that has NO payment at all (Tarek, round 4): the balance becomes 1,020
INSERT INTO penalty (contribution_id, amount, assessed_date, status)
VALUES ((SELECT contribution_id FROM contribution WHERE round_id = 4 AND share_id = 9), 20, '2026-10-20', 'charged');
SELECT amount_due, paid, penalties, balance FROM v_contribution_balance WHERE round_id = 4 AND share_id = 9;

-- T29 [REJECT:CHECK constraint failed] A penalty with an unknown status (the date is valid, so only the CHECK can fail)
INSERT INTO penalty (contribution_id, amount, assessed_date, status)
VALUES ((SELECT contribution_id FROM contribution WHERE round_id = 4 AND share_id = 9), 20, '2026-12-01', 'cancelled');

-- T30 [REJECT:Rule 7: version_no must be the next version] Turn version 5 for round 3, skipping versions
INSERT INTO turn_assignment (round_id, version_no, share_id, swap_id) VALUES (3, 5, 4, 1);

-- T31 [REJECT:Rule 8] Version 2 of round 3 gives the turn to share 4, which is not part of swap 1 (shares 2 and 6)
INSERT INTO turn_assignment (round_id, version_no, share_id, swap_id) VALUES (3, 2, 4, 1);

-- T32 [REJECT:Rule 9] A valid-looking swap (shares 1 and 2) on round 1, whose pot was already paid out
INSERT INTO turn_swap (cycle_id, share_a, share_b, approved_by, swap_date) VALUES (1, 1, 2, 1, '2026-12-05');
INSERT INTO turn_assignment (round_id, version_no, share_id, swap_id) VALUES (1, 2, 2, (SELECT MAX(swap_id) FROM turn_swap));

-- T33 [ACCEPT] One more valid swap (shares 10 and 11, rounds 10 and 11): the current order changes, nothing is lost
INSERT INTO turn_swap (cycle_id, share_a, share_b, approved_by, swap_date) VALUES (1, 10, 11, 1, '2026-12-05');
INSERT INTO turn_assignment (round_id, version_no, share_id, swap_id) VALUES
  (10, 2, 11, (SELECT MAX(swap_id) FROM turn_swap)),
  (11, 2, 10, (SELECT MAX(swap_id) FROM turn_swap));
SELECT r.round_no, ct.version_no, s.share_no FROM v_current_turn ct JOIN circle_round r ON r.round_id = ct.round_id
JOIN share s ON s.share_id = ct.share_id WHERE r.round_no BETWEEN 8 AND 12 AND r.cycle_id = 1 ORDER BY r.round_no;

-- T34 [ACCEPT] CONSECUTIVE swaps: swap A (shares 10,11) and then swap B (shares 10,12) touch round 11 twice; round 11 ends with 3 versions
INSERT INTO turn_swap (cycle_id, share_a, share_b, approved_by, swap_date) VALUES (1, 10, 11, 1, '2026-12-05');
INSERT INTO turn_assignment (round_id, version_no, share_id, swap_id) VALUES
  (10, 2, 11, (SELECT MAX(swap_id) FROM turn_swap)),
  (11, 2, 10, (SELECT MAX(swap_id) FROM turn_swap));
INSERT INTO turn_swap (cycle_id, share_a, share_b, approved_by, swap_date) VALUES (1, 10, 12, 1, '2026-12-05');
INSERT INTO turn_assignment (round_id, version_no, share_id, swap_id) VALUES
  (11, 3, 12, (SELECT MAX(swap_id) FROM turn_swap)),
  (9, 3, 10, (SELECT MAX(swap_id) FROM turn_swap));
SELECT r.round_no, ct.version_no, s.share_no FROM v_current_turn ct JOIN circle_round r ON r.round_id = ct.round_id
JOIN share s ON s.share_id = ct.share_id WHERE r.round_no BETWEEN 8 AND 12 AND r.cycle_id = 1 ORDER BY r.round_no;

-- T35 [REJECT:Rule 5c] Payout of round 6 to the right share (2, Ahmed) but the WRONG person (Omar)
INSERT INTO payout (round_id, share_id, paid_to, amount, payout_date) VALUES (6, 2, 4, 12000, '2026-12-06');

-- T36 [ACCEPT] Payout of round 6 to the right share and the right person (Ahmed)
INSERT INTO payout (round_id, share_id, paid_to, amount, payout_date) VALUES (6, 2, 2, 12000, '2026-12-06');
SELECT round_id, share_id, paid_to, payout_date FROM payout WHERE round_id = 6;

-- T37 [REJECT:Rule 5a] Payout of round 8 to share 12, which held the turn in an OLD version (the current turn is share 9)
INSERT INTO payout (round_id, share_id, paid_to, amount, payout_date) VALUES (8, 12, 11, 12000, '2027-02-06');

-- T38 [REJECT:Rule 5b] Payout of round 6 dated before the round's due date (2026-12-05)
INSERT INTO payout (round_id, share_id, paid_to, amount, payout_date) VALUES (6, 2, 2, 12000, '2026-12-04');

-- T39 [REJECT:Rule 5c] Payout of round 7 (share 7) to Youssef in 2027: he left share 7 on 2026-10-25
INSERT INTO payout (round_id, share_id, paid_to, amount, payout_date) VALUES (7, 7, 6, 12000, '2027-01-06');

-- T40 [ACCEPT] Payout of round 7 (share 7) to Karim, the current holder
INSERT INTO payout (round_id, share_id, paid_to, amount, payout_date) VALUES (7, 7, 13, 12000, '2027-01-06');
SELECT round_id, share_id, paid_to, payout_date FROM payout WHERE round_id = 7;

-- T41 [REJECT:UNIQUE constraint failed: payout.round_id] A second payout for round 1 (every payout rule is satisfied, only the uniqueness fails)
INSERT INTO payout (round_id, share_id, paid_to, amount, payout_date) VALUES (1, 1, 1, 12000, '2026-07-07');

-- T42 [REJECT:Rule 5c] Changing the recipient of an existing payout to a person who does not hold the share (UPDATE path)
UPDATE payout SET paid_to = 4 WHERE round_id = 1;

-- T43 [REJECT:FOREIGN KEY constraint failed] A share for a circle that does not exist
INSERT INTO share (circle_id, share_no) VALUES (99, 1);

-- T44 [REJECT:FOREIGN KEY constraint failed] Deleting Mona, who is the organizer of circle 1 and holds share 1
DELETE FROM person WHERE person_id = 1;


-- T45 [REJECT:NOT NULL constraint failed: turn_swap.approved_by] A swap with no approval at all (approved_by missing)
INSERT INTO turn_swap (cycle_id, share_a, share_b, swap_date) VALUES (1, 10, 11, '2026-12-05');

-- T46 [COMMIT-ACCEPT] A valid swap approved by Mona (the organizer) with its two turn versions, inserted in one transaction
INSERT INTO turn_swap (cycle_id, share_a, share_b, approved_by, swap_date) VALUES (1, 10, 11, 1, '2026-12-05');
INSERT INTO turn_assignment (round_id, version_no, share_id, swap_id) VALUES
  (10, 2, 11, (SELECT MAX(swap_id) FROM turn_swap)),
  (11, 2, 10, (SELECT MAX(swap_id) FROM turn_swap));
SELECT swap_id, approved_by, (SELECT COUNT(*) FROM turn_assignment t WHERE t.swap_id = s.swap_id) AS versions FROM turn_swap s WHERE swap_id = (SELECT MAX(swap_id) FROM turn_swap);

-- T47 [COMMIT-REJECT:FOREIGN KEY constraint failed] Rule 8b: a swap with only ONE turn version (round 10 only) cannot be committed
INSERT INTO turn_swap (cycle_id, share_a, share_b, approved_by, swap_date) VALUES (1, 10, 11, 1, '2026-12-05');
INSERT INTO turn_assignment (round_id, version_no, share_id, swap_id) VALUES (10, 2, 11, (SELECT MAX(swap_id) FROM turn_swap));

-- T48 [COMMIT-REJECT:FOREIGN KEY constraint failed] Rule 8b: a swap with NO turn version at all cannot be committed
INSERT INTO turn_swap (cycle_id, share_a, share_b, approved_by, swap_date) VALUES (1, 10, 11, 1, '2026-12-05');

-- T49 [REJECT:Rule 8b] Rule 8b: a THIRD turn version for the same swap is rejected (the swap already created versions for rounds 10 and 11)
INSERT INTO turn_swap (cycle_id, share_a, share_b, approved_by, swap_date) VALUES (1, 10, 11, 1, '2026-12-05');
INSERT INTO turn_assignment (round_id, version_no, share_id, swap_id) VALUES
  (10, 2, 11, (SELECT MAX(swap_id) FROM turn_swap)),
  (11, 2, 10, (SELECT MAX(swap_id) FROM turn_swap));
INSERT INTO turn_assignment (round_id, version_no, share_id, swap_id) VALUES (11, 3, 11, (SELECT MAX(swap_id) FROM turn_swap));
