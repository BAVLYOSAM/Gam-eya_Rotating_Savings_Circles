-- =====================================================================
-- Gam'eya - Queries (FINAL VERSION)
-- "Today" is 2026-12-05. To run them against the real current date,
-- replace every '2026-12-05' with date('now').
-- Debts are attributed to the person who HELD the share on the due date
-- (view v_contribution_balance), so dropouts and replacements do not mix up who owes what.
-- Queries Q1-Q4 are the four queries required by the assignment for Idea 6.
-- Run ONE query at a time: select its text and press the run button.
-- =====================================================================

-- Q1: Members who have received the pot but have not fully paid  (required query 1)
-- Business question: who has already taken at least one pot in a cycle and still owes money in the SAME cycle?
-- Definition: the member is the person recorded in payout.paid_to. "Owes" = what the member personally owes
-- (as holder on the due dates) on contributions already due on or before the data date, i.e. due + charged
-- penalties - paid, summed over all his shares of that cycle. Other cycles and other holders of the same
-- share are not mixed in.
WITH recipients AS (
    SELECT cy.cycle_id, cy.circle_id, cy.cycle_no, po.paid_to AS person_id,
           COUNT(*) AS pots_received, MIN(po.payout_date) AS first_pot_on
    FROM payout po
    JOIN circle_round r ON r.round_id = po.round_id
    JOIN cycle cy       ON cy.cycle_id = r.cycle_id
    GROUP BY cy.cycle_id, po.paid_to
),
owed AS (
    SELECT b.cycle_id, b.holder_id AS person_id, SUM(b.balance) AS outstanding
    FROM v_contribution_balance b
    WHERE b.due_date <= '2026-12-05'
    GROUP BY b.cycle_id, b.holder_id
)
SELECT ci.name AS circle, rc.cycle_no, p.full_name AS member,
       rc.pots_received, rc.first_pot_on, o.outstanding AS outstanding_egp
FROM recipients rc
JOIN owed o    ON o.cycle_id = rc.cycle_id AND o.person_id = rc.person_id
JOIN person p  ON p.person_id = rc.person_id
JOIN circle ci ON ci.circle_id = rc.circle_id
WHERE o.outstanding > 0
ORDER BY ci.circle_id, rc.cycle_no, o.outstanding DESC, p.full_name;

-- Q2: Total owed by each member in each circle (due + charged penalties - paid)  (required query 2)
SELECT ci.name         AS circle,
       p.full_name     AS member,
       SUM(b.amount_due) AS due,
       SUM(b.penalties)  AS penalties,
       SUM(b.paid)       AS paid,
       SUM(b.balance)    AS total_owed
FROM v_contribution_balance b
JOIN circle ci ON ci.circle_id = b.circle_id
JOIN person p  ON p.person_id = b.holder_id
WHERE b.due_date <= '2026-12-05'
GROUP BY ci.circle_id, p.person_id
ORDER BY ci.circle_id, total_owed DESC, p.full_name;

-- Q3: Turn order after all swaps (current version of every round)  (required query 3)
SELECT ci.name        AS circle,
       r.round_no,
       r.due_date,
       s.share_no     AS receiving_share,
       p.full_name    AS receiver,
       ct.version_no  AS versions,
       CASE WHEN ct.version_no > 1
            THEN 'swapped (original share ' ||
                 (SELECT s0.share_no FROM turn_assignment t0
                  JOIN share s0 ON s0.share_id = t0.share_id
                  WHERE t0.round_id = r.round_id AND t0.version_no = 1) || ')'
            ELSE 'original' END AS order_status
FROM v_current_turn ct
JOIN circle_round r  ON r.round_id = ct.round_id
JOIN cycle cy        ON cy.cycle_id = r.cycle_id
JOIN circle ci       ON ci.circle_id = cy.circle_id
JOIN share s         ON s.share_id = ct.share_id
JOIN share_holding h ON h.share_id = s.share_id
                    AND r.due_date >= h.from_date
                    AND (h.to_date IS NULL OR r.due_date < h.to_date)
JOIN person p        ON p.person_id = h.person_id
ORDER BY ci.circle_id, r.round_no;

-- Q4: Late PAYMENTS per member  (required query 4)
-- Counts payments that were made after due_date + grace_days of the circle.
-- It does NOT show contributions that are still unpaid or partly paid: see Q12 for those.
SELECT ci.name      AS circle,
       p.full_name  AS member,
       COUNT(*)     AS late_payments,
       SUM(CAST(julianday(pay.paid_date) - julianday(r.due_date) AS INTEGER)) AS total_days_late,
       MAX(CAST(julianday(pay.paid_date) - julianday(r.due_date) AS INTEGER)) AS worst_delay_days
FROM payment pay
JOIN contribution c  ON c.contribution_id = pay.contribution_id
JOIN circle_round r  ON r.round_id = c.round_id
JOIN cycle cy        ON cy.cycle_id = r.cycle_id
JOIN circle ci       ON ci.circle_id = cy.circle_id
JOIN share_holding h ON h.share_id = c.share_id
                    AND r.due_date >= h.from_date
                    AND (h.to_date IS NULL OR r.due_date < h.to_date)
JOIN person p        ON p.person_id = h.person_id
WHERE julianday(pay.paid_date) > julianday(r.due_date) + ci.grace_days
GROUP BY ci.circle_id, p.person_id
ORDER BY total_days_late DESC;

-- Q5: Automatic statement for one member (Hossam Gad, circle 1): every round, with installments and penalties
SELECT b.round_no,
       b.due_date,
       b.amount_due,
       (SELECT COUNT(*) FROM payment p WHERE p.contribution_id = b.contribution_id)  AS payments,
       b.paid,
       b.penalties                                                                   AS penalties_charged,
       COALESCE((SELECT SUM(pe.amount) FROM penalty pe
                 WHERE pe.contribution_id = b.contribution_id AND pe.status = 'waived'), 0) AS penalties_waived,
       b.balance
FROM v_contribution_balance b
JOIN person p ON p.person_id = b.holder_id
WHERE p.full_name = 'Hossam Gad' AND b.circle_id = 1
ORDER BY b.round_no;

-- Q6: Rounds where the pot was not fully collected, and what was paid out anyway
SELECT ci.name  AS circle,
       r.round_no,
       r.due_date,
       SUM(b.amount_due)                    AS expected,
       SUM(MIN(b.paid, b.amount_due))       AS collected,
       SUM(b.amount_due) - SUM(MIN(b.paid, b.amount_due)) AS shortfall,
       po.amount                            AS pot_paid_out
FROM v_contribution_balance b
JOIN circle_round r ON r.round_id = b.round_id
JOIN circle ci      ON ci.circle_id = b.circle_id
LEFT JOIN payout po ON po.round_id = r.round_id
WHERE b.due_date <= '2026-12-05'
GROUP BY r.round_id
HAVING shortfall > 0
ORDER BY ci.circle_id, r.round_no;

-- Q7: Members holding more than one share in the same circle (currently)
SELECT ci.name       AS circle,
       p.full_name   AS member,
       COUNT(*)      AS shares_held,
       GROUP_CONCAT(s.share_no, ', ') AS share_numbers,
       COUNT(*) * ci.share_amount     AS monthly_payment
FROM share_holding h
JOIN share s   ON s.share_id = h.share_id
JOIN circle ci ON ci.circle_id = s.circle_id
JOIN person p  ON p.person_id = h.person_id
WHERE h.to_date IS NULL
GROUP BY ci.circle_id, p.person_id
HAVING COUNT(*) > 1;

-- Q8: Payments made by a guarantor for a member, and what the member still owes the guarantor
SELECT ci.name       AS circle,
       m.full_name   AS covered_member,
       g.full_name   AS guarantor,
       v.round_no,
       v.due_date,
       v.paid_date,
       v.paid_for_member,
       v.reimbursed,
       v.member_still_owes_guarantor
FROM v_guarantor_payment v
JOIN circle ci ON ci.circle_id = v.circle_id
JOIN person m  ON m.person_id = v.member_id
JOIN person g  ON g.person_id = v.guarantor_id
ORDER BY ci.circle_id, v.due_date;

-- Q9: Dropouts and replacements, with what the member who left still owes
SELECT ci.name           AS circle,
       s.share_no,
       old_p.full_name   AS member_who_left,
       h.to_date         AS left_on,
       h.end_reason,
       new_p.full_name   AS replacement,
       (SELECT COALESCE(SUM(b.balance), 0)
        FROM v_contribution_balance b
        WHERE b.share_id = h.share_id AND b.holder_id = h.person_id) AS still_owed_by_leaver
FROM share_holding h
JOIN share s     ON s.share_id = h.share_id
JOIN circle ci   ON ci.circle_id = s.circle_id
JOIN person old_p ON old_p.person_id = h.person_id
LEFT JOIN share_holding h2 ON h2.share_id = h.share_id AND h2.from_date = h.to_date
LEFT JOIN person new_p     ON new_p.person_id = h2.person_id
WHERE h.end_reason IS NOT NULL;

-- Q10: Penalties per circle by status (charged / waived)
SELECT ci.name        AS circle,
       pe.status,
       COUNT(*)       AS penalties,
       SUM(pe.amount) AS total_egp
FROM penalty pe
JOIN contribution c ON c.contribution_id = pe.contribution_id
JOIN circle_round r ON r.round_id = c.round_id
JOIN cycle cy       ON cy.cycle_id = r.cycle_id
JOIN circle ci      ON ci.circle_id = cy.circle_id
GROUP BY ci.circle_id, pe.status
ORDER BY ci.circle_id, pe.status;

-- Q11: Data-quality checks. A correct database returns NO rows.
SELECT 'share without exactly one current turn in its cycle' AS check_name,
       'cycle ' || cy.cycle_id || ', share ' || s.share_no AS detail
FROM cycle cy
JOIN share s ON s.circle_id = cy.circle_id
LEFT JOIN circle_round r  ON r.cycle_id = cy.cycle_id
LEFT JOIN v_current_turn ct ON ct.round_id = r.round_id AND ct.share_id = s.share_id
GROUP BY cy.cycle_id, s.share_id
HAVING COUNT(ct.round_id) <> 1
UNION ALL
SELECT 'cycle whose number of rounds is not total_shares', 'cycle ' || cy.cycle_id
FROM cycle cy JOIN circle ci ON ci.circle_id = cy.circle_id
WHERE (SELECT COUNT(*) FROM circle_round r WHERE r.cycle_id = cy.cycle_id) <> ci.total_shares
UNION ALL
SELECT 'circle whose number of shares is not total_shares', 'circle ' || ci.circle_id
FROM circle ci
WHERE (SELECT COUNT(*) FROM share s WHERE s.circle_id = ci.circle_id) <> ci.total_shares
UNION ALL
SELECT 'swap that did not change exactly two rounds', 'swap ' || sw.swap_id
FROM turn_swap sw
WHERE (SELECT COUNT(*) FROM turn_assignment t WHERE t.swap_id = sw.swap_id) <> 2
UNION ALL
SELECT 'contribution with no holder on its due date', 'contribution ' || c.contribution_id
FROM contribution c
JOIN circle_round r ON r.round_id = c.round_id
WHERE NOT EXISTS (SELECT 1 FROM share_holding h
                  WHERE h.share_id = c.share_id AND r.due_date >= h.from_date
                    AND (h.to_date IS NULL OR r.due_date < h.to_date))
UNION ALL
SELECT 'contribution paid more than due + penalties', 'contribution ' || b.contribution_id
FROM v_contribution_balance b WHERE b.balance < 0
UNION ALL
SELECT 'payout not to the current turn or not to the holder on the payout date', 'payout ' || po.payout_id
FROM payout po
WHERE po.share_id IS NOT (SELECT share_id FROM v_current_turn WHERE round_id = po.round_id)
   OR NOT EXISTS (SELECT 1 FROM share_holding h
                  WHERE h.share_id = po.share_id AND h.person_id = po.paid_to
                    AND po.payout_date >= h.from_date
                    AND (h.to_date IS NULL OR po.payout_date < h.to_date))
UNION ALL
SELECT 'overlapping holdings of one share', 'holdings ' || h1.holding_id || ' and ' || h2.holding_id
FROM share_holding h1
JOIN share_holding h2 ON h2.share_id = h1.share_id AND h2.holding_id > h1.holding_id
WHERE h1.from_date < COALESCE(h2.to_date, '9999-12-31')
  AND h2.from_date < COALESCE(h1.to_date, '9999-12-31');

-- Q12: Overdue contributions that are unpaid or only partly paid (past the grace period)
-- Business question: who is behind with a contribution right now? (Q4 only lists payments that were made late.)
SELECT ci.name        AS circle,
       p.full_name    AS member,
       b.round_no,
       b.due_date,
       b.amount_due,
       b.paid,
       b.penalties    AS penalties_charged,
       b.balance      AS still_owed,
       CASE WHEN b.paid = 0 THEN 'unpaid'
            WHEN b.paid < b.amount_due THEN 'partly paid'
            ELSE 'only penalty unpaid' END AS status,
       CAST(julianday('2026-12-05') - julianday(b.due_date) AS INTEGER) AS days_since_due
FROM v_contribution_balance b
JOIN circle ci ON ci.circle_id = b.circle_id
JOIN person p  ON p.person_id = b.holder_id
WHERE b.balance > 0
  AND julianday('2026-12-05') > julianday(b.due_date) + ci.grace_days
ORDER BY days_since_due DESC, p.full_name;
