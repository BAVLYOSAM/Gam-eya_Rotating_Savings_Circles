# Optional helper: rebuilds gameya.db from the SQL scripts, runs every query and every test,
# and writes 04_query_results.txt and 05_test_report.txt.  Usage:  python run_all.py
import sqlite3, re, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
def P(n): return os.path.join(HERE, n)

def fmt(v):
    if v is None: return ""
    if isinstance(v, float) and v == int(v): return str(int(v))
    return str(v)
def table(cur):
    cols = [d[0] for d in cur.description]; rows = cur.fetchall()
    if not rows: return "(no rows)"
    data = [[fmt(v) for v in r] for r in rows]
    w = [max(len(c), *(len(r[i]) for r in data)) for i, c in enumerate(cols)]
    head = " | ".join(c.ljust(w[i]) for i, c in enumerate(cols))
    sep = "-+-".join("-" * x for x in w)
    body = "\n".join(" | ".join(r[i].ljust(w[i]) for i in range(len(cols))) for r in data)
    return f"{head}\n{sep}\n{body}\n({len(rows)} row{'s' if len(rows) != 1 else ''})"

def statements(text):
    out, buf = [], ""
    for line in text.splitlines():
        if line.strip().startswith("--") and not buf.strip(): continue
        buf += line + "\n"
        if sqlite3.complete_statement(buf):
            out.append(buf.strip()); buf = ""
    return out

# 1. rebuild
if os.path.exists(P("gameya.db")): os.remove(P("gameya.db"))
con = sqlite3.connect(P("gameya.db"), isolation_level=None)
con.execute("PRAGMA foreign_keys = ON")
con.executescript(open(P("01_schema.sql")).read())
con.executescript(open(P("02_load_data.sql")).read())
con.execute("PRAGMA foreign_keys = ON")

# 2. queries
out = ["GAM'EYA DATABASE - QUERY RESULTS (data date 2026-12-05)", "=" * 64, ""]
for part in re.split(r"(?m)^-- (?=Q\d+:)", open(P("03_queries.sql")).read())[1:]:
    head, _, rest = part.partition("\n")
    out.append(f"{head.strip()}\n{'-' * 64}\n{table(con.execute(rest))}\n")
open(P("04_query_results.txt"), "w", encoding="utf-8").write("\n".join(out))

# 3. tests
rep = ["GAM'EYA - CONSTRAINT / TRIGGER / BUSINESS-RULE TEST REPORT", "=" * 64, ""]
counts = {"PASS": 0, "FAIL": 0}
blocks = re.split(r"(?m)^-- (?=T\d+ \[)", open(P("05_constraint_tests.sql")).read())[1:]
for b in blocks:
    head, _, body = b.partition("\n")
    m = (re.match(r"(T\d+) \[(COMMIT-REJECT:)(.*?)\] (.*)", head) or re.match(r"(T\d+) \[(COMMIT-ACCEPT)()\] (.*)", head)
         or re.match(r"(T\d+) \[(ACCEPT|REJECT:)(.*?)\] (.*)", head) or re.match(r"(T\d+) \[(ACCEPT)()\] (.*)", head))
    tid, kind, expect, desc = m.group(1), m.group(2), m.group(3), m.group(4)
    stmts = statements(body)
    # COMMIT-* tests check rules that run only at COMMIT (deferred foreign keys). They run, with a REAL
    # BEGIN ... COMMIT, on a throw-away in-memory copy of the database so that gameya.db never changes.
    at_commit = kind.startswith("COMMIT-")
    reject = kind.endswith("REJECT:")
    if at_commit:
        db = sqlite3.connect(":memory:", isolation_level=None); con.backup(db); db.execute("PRAGMA foreign_keys = ON")
    else:
        db = con
    db.execute("BEGIN")
    status, detail = "PASS", ""
    try:
        evidence = None
        for i, s in enumerate(stmts + (["COMMIT"] if at_commit else [])):
            last = i == len(stmts) - (0 if at_commit else 1)
            try:
                cur = db.execute(s)
                if s.upper().startswith("SELECT") and (i == len(stmts) - 1): evidence = table(cur)
            except sqlite3.Error as e:
                if reject and last:
                    msg = str(e)
                    if expect in msg: detail = "rejected" + (" at COMMIT" if at_commit else "") + ": " + msg
                    else: status, detail = "FAIL", f"rejected for the WRONG reason: {msg}"
                else:
                    status, detail = "FAIL", f"unexpected error at statement {i+1}: {e}"
                break
        else:
            if reject: status, detail = "FAIL", "was ACCEPTED but should be rejected"
            else: detail = "accepted" + (" and committed" if at_commit else "")
        if evidence and status == "PASS": detail += "\n" + "\n".join("      " + l for l in evidence.splitlines())
    finally:
        try: db.execute("ROLLBACK")
        except sqlite3.Error: pass
        if at_commit: db.close()
    counts[status] += 1
    exp = ("must be ACCEPTED" if not reject else "must be REJECTED (" + expect + ")") + (" (checked at COMMIT)" if at_commit else "")
    rep.append(f"{tid} {status}  {desc}\n      expected: {exp}\n      actual:   {detail}\n")
# integrity checks
fk = con.execute("PRAGMA foreign_key_check").fetchall()
ic = con.execute("PRAGMA integrity_check").fetchone()[0]
q11 = con.execute(re.split(r"(?m)^-- (?=Q\d+:)", open(P("03_queries.sql")).read())[11].partition("\n")[2]).fetchall()
rep.append("DATABASE INTEGRITY AFTER ALL TESTS (every test was rolled back)")
rep.append(f"  PRAGMA foreign_key_check: {'no violations' if not fk else fk}")
rep.append(f"  PRAGMA integrity_check:   {ic}")
rep.append(f"  Q11 data-quality checks:  {'no rows (all good)' if not q11 else q11}")
rep.append("")
rep.append(f"SUMMARY: {counts['PASS']} passed, {counts['FAIL']} failed, 0 not executed")
open(P("05_test_report.txt"), "w", encoding="utf-8").write("\n".join(rep))
print("\n".join(rep))
