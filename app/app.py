import os
import re
import sqlite3

import pandas as pd
import streamlit as st

HERE = os.path.dirname(os.path.abspath(__file__))
DB_PATH = os.path.join(HERE, "gameya.db")
DATA_DATE = "2026-12-05"

st.set_page_config(page_title="Gam'eya Database", layout="wide")


@st.cache_resource
def get_connection():
    con = sqlite3.connect(f"file:{DB_PATH}?mode=ro", uri=True, check_same_thread=False)
    con.execute("PRAGMA foreign_keys = ON")
    return con


def run_sql(sql, params=()):
    return pd.read_sql_query(sql, get_connection(), params=params)


@st.cache_data
def load_queries():
    text = open(os.path.join(HERE, "03_queries.sql"), encoding="utf-8").read()
    queries = []
    for part in re.split(r"(?m)^-- (?=Q\d+:)", text)[1:]:
        head, _, rest = part.partition("\n")
        number, _, title = head.partition(":")
        notes = [l[2:].strip() for l in rest.splitlines() if l.startswith("--")]
        queries.append({"id": number.strip(), "title": title.strip(), "notes": notes, "sql": rest.strip()})
    return queries


def split_statements(text):
    out, buf = [], ""
    for line in text.splitlines():
        if line.strip().startswith("--") and not buf.strip():
            continue
        buf += line + "\n"
        if sqlite3.complete_statement(buf):
            out.append(buf.strip())
            buf = ""
    return out


def format_table(cur):
    cols = [d[0] for d in cur.description]
    rows = cur.fetchall()
    if not rows:
        return "(no rows)"
    data = [[("" if v is None else str(v)) for v in r] for r in rows]
    widths = [max(len(c), *(len(r[i]) for r in data)) for i, c in enumerate(cols)]
    head = " | ".join(c.ljust(widths[i]) for i, c in enumerate(cols))
    body = "\n".join(" | ".join(r[i].ljust(widths[i]) for i in range(len(cols))) for r in data)
    return head + "\n" + body


def run_tests():
    source = get_connection()
    text = open(os.path.join(HERE, "05_constraint_tests.sql"), encoding="utf-8").read()
    results = []
    for block in re.split(r"(?m)^-- (?=T\d+ \[)", text)[1:]:
        head, _, body = block.partition("\n")
        match = (
            re.match(r"(T\d+) \[(COMMIT-REJECT:)(.*?)\] (.*)", head)
            or re.match(r"(T\d+) \[(COMMIT-ACCEPT)()\] (.*)", head)
            or re.match(r"(T\d+) \[(ACCEPT|REJECT:)(.*?)\] (.*)", head)
        )
        if not match:
            continue
        test_id, kind, expect, description = match.groups()
        statements = split_statements(body)
        at_commit = kind.startswith("COMMIT-")
        reject = kind.endswith("REJECT:")
        db = sqlite3.connect(":memory:", isolation_level=None)
        source.backup(db)
        db.execute("PRAGMA foreign_keys = ON")
        db.execute("BEGIN")
        status, detail, evidence = "PASS", "", ""
        sequence = statements + (["COMMIT"] if at_commit else [])
        for i, statement in enumerate(sequence):
            is_last = i == len(sequence) - 1
            try:
                cur = db.execute(statement)
                if statement.upper().startswith("SELECT") and i == len(statements) - 1:
                    evidence = format_table(cur)
            except sqlite3.Error as error:
                message = str(error)
                if reject and is_last:
                    if expect in message:
                        detail = "Rejected: " + message
                    else:
                        status, detail = "FAIL", "Rejected for the wrong reason: " + message
                else:
                    status, detail = "FAIL", f"Unexpected error at statement {i + 1}: {message}"
                break
        else:
            if reject:
                status, detail = "FAIL", "Was accepted but should be rejected"
            else:
                detail = "Accepted"
        db.close()
        results.append({
            "Test": test_id,
            "Result": status,
            "Rule": description,
            "Expected": ("Must be rejected (" + expect + ")") if reject else "Must be accepted",
            "Actual": detail,
            "Evidence": evidence,
        })
    return results


def show_query(query, show_sql=True):
    st.markdown(f"**{query['id']}: {query['title']}**")
    notes = [n for n in query["notes"] if n]
    if notes:
        st.caption(" ".join(notes))
    if show_sql:
        with st.expander("Show the SQL"):
            st.code(query["sql"], language="sql")
    frame = run_sql(query["sql"])
    if frame.empty:
        st.success("No rows. For the data-quality query this means the data is correct.")
    else:
        st.dataframe(frame, width="stretch", hide_index=True)
        st.caption(f"{len(frame)} row(s)")


def page_overview():
    st.title("Gam'eya: Rotating Savings Circles")
    st.write(
        "A working view of our SQLite database. It reads gameya.db directly and never changes it. "
        f"The data date of all queries is {DATA_DATE}."
    )
    totals = run_sql(
        "SELECT SUM(amount_due) AS due, SUM(paid) AS paid, SUM(penalties) AS penalties, "
        "SUM(CASE WHEN due_date <= ? THEN balance ELSE 0 END) AS outstanding "
        "FROM v_contribution_balance",
        (DATA_DATE,),
    ).iloc[0]
    a, b, c, d = st.columns(4)
    a.metric("Total due (EGP)", f"{totals['due']:,.0f}")
    b.metric("Total paid (EGP)", f"{totals['paid']:,.0f}")
    c.metric("Charged penalties (EGP)", f"{totals['penalties']:,.0f}")
    d.metric("Outstanding on due dates (EGP)", f"{totals['outstanding']:,.0f}")

    tables = run_sql(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name NOT LIKE 'sqlite_%' AND name <> 'swap_complete' ORDER BY name"
    )["name"].tolist()
    counts = [{"Table": t, "Rows": int(run_sql(f"SELECT COUNT(*) AS n FROM {t}")["n"][0])} for t in tables]
    left, right = st.columns([1, 2])
    with left:
        st.subheader("The 14 tables")
        st.dataframe(pd.DataFrame(counts), width="stretch", hide_index=True)
    with right:
        st.subheader("Circles")
        st.dataframe(
            run_sql(
                "SELECT c.name AS circle, p.full_name AS organizer, c.share_amount, c.total_shares, "
                "c.grace_days, c.penalty_per_day, c.start_date, c.status "
                "FROM circle c JOIN person p ON p.person_id = c.organizer_id"
            ),
            width="stretch",
            hide_index=True,
        )
        st.subheader("Browse a table")
        chosen = st.selectbox("Table", tables)
        st.dataframe(run_sql(f"SELECT * FROM {chosen}"), width="stretch", hide_index=True)


def page_required():
    st.title("The four required queries")
    queries = {q["id"]: q for q in load_queries()}
    labels = {
        "Q1": "Q1  Received the pot, not fully paid",
        "Q2": "Q2  Total owed per member",
        "Q3": "Q3  Turn order after swaps",
        "Q4": "Q4  Late payments",
    }
    tabs = st.tabs(list(labels.values()))
    for tab, key in zip(tabs, labels):
        with tab:
            show_query(queries[key])


def page_all():
    st.title("All queries")
    queries = load_queries()
    options = {f"{q['id']}: {q['title']}": q for q in queries}
    choice = st.selectbox("Choose a query", list(options))
    show_query(options[choice])


def page_dropout():
    st.title("A member leaves a share: who owes?")
    st.write(
        "Youssef Nabil left share 7 on 2026-10-25 with 200 EGP unpaid for round 4, and Karim Fathy took over. "
        "Ownership is stored as dated holdings, and a debt belongs to the person who held the share on the due date."
    )
    st.subheader("Holdings of share 7")
    st.dataframe(
        run_sql(
            "SELECT h.holding_id, p.full_name AS holder, h.from_date, h.to_date AS to_date_exclusive, h.end_reason "
            "FROM share_holding h JOIN person p ON p.person_id = h.person_id "
            "WHERE h.share_id = 7 ORDER BY h.from_date"
        ),
        width="stretch",
        hide_index=True,
    )
    st.subheader("Contributions of share 7 and who owes each one")
    st.dataframe(
        run_sql(
            "SELECT b.round_no, b.due_date, p.full_name AS holder_on_due_date, b.amount_due, b.paid, b.penalties, b.balance "
            "FROM v_contribution_balance b JOIN person p ON p.person_id = b.holder_id "
            "WHERE b.share_id = 7 ORDER BY b.round_no"
        ),
        width="stretch",
        hide_index=True,
    )
    st.subheader("Total owed per member (Q2) and the dropouts report (Q9)")
    queries = {q["id"]: q for q in load_queries()}
    show_query(queries["Q2"], show_sql=False)
    show_query(queries["Q9"], show_sql=False)


def page_statement():
    st.title("Member statement")
    circles = run_sql("SELECT circle_id, name FROM circle ORDER BY circle_id")
    circle_name = st.selectbox("Circle", circles["name"].tolist())
    circle_id = int(circles.loc[circles["name"] == circle_name, "circle_id"].iloc[0])
    members = run_sql(
        "SELECT DISTINCT p.person_id, p.full_name FROM v_contribution_balance b "
        "JOIN person p ON p.person_id = b.holder_id WHERE b.circle_id = ? ORDER BY p.full_name",
        (circle_id,),
    )
    member_name = st.selectbox("Member", members["full_name"].tolist())
    person_id = int(members.loc[members["full_name"] == member_name, "person_id"].iloc[0])
    lines = run_sql(
        "SELECT b.round_no AS round, b.due_date, s.share_no AS share, b.amount_due AS due, "
        "b.penalties, b.paid, b.balance "
        "FROM v_contribution_balance b JOIN share s ON s.share_id = b.share_id "
        "WHERE b.circle_id = ? AND b.holder_id = ? ORDER BY b.round_no, s.share_no",
        (circle_id, person_id),
    )
    due_now = lines[lines["due_date"] <= DATA_DATE]
    a, b, c, d = st.columns(4)
    a.metric("Due so far (EGP)", f"{due_now['due'].sum():,.0f}")
    b.metric("Charged penalties (EGP)", f"{due_now['penalties'].sum():,.0f}")
    c.metric("Paid (EGP)", f"{due_now['paid'].sum():,.0f}")
    d.metric("Still owed (EGP)", f"{due_now['balance'].sum():,.0f}")
    st.dataframe(lines, width="stretch", hide_index=True)
    payments = run_sql(
        "SELECT r.round_no AS round, py.paid_date, py.amount, payer.full_name AS paid_by "
        "FROM payment py JOIN contribution c ON c.contribution_id = py.contribution_id "
        "JOIN circle_round r ON r.round_id = c.round_id JOIN cycle cy ON cy.cycle_id = r.cycle_id "
        "JOIN v_contribution_balance b ON b.contribution_id = c.contribution_id "
        "JOIN person payer ON payer.person_id = py.paid_by "
        "WHERE cy.circle_id = ? AND b.holder_id = ? ORDER BY r.round_no, py.paid_date",
        (circle_id, person_id),
    )
    st.subheader("Payments received for this member")
    st.dataframe(payments, width="stretch", hide_index=True)


def page_tests():
    st.title("Constraint and trigger tests")
    st.write(
        "Every test runs on a temporary in-memory copy of the database, so gameya.db is never changed. "
        "A rejection test passes only if the database refuses the change with the expected message."
    )
    if st.button("Run all tests", type="primary"):
        st.session_state["test_results"] = run_tests()
    results = st.session_state.get("test_results")
    if not results:
        st.info("Press the button to run the tests.")
        return
    passed = sum(1 for r in results if r["Result"] == "PASS")
    a, b = st.columns(2)
    a.metric("Passed", passed)
    b.metric("Failed", len(results) - passed)
    frame = pd.DataFrame(results)[["Test", "Result", "Rule", "Expected", "Actual"]]
    st.dataframe(frame, width="stretch", hide_index=True)
    with st.expander("Evidence rows of the accepted tests"):
        for r in results:
            if r["Evidence"]:
                st.markdown(f"**{r['Test']}**")
                st.code(r["Evidence"])


PAGES = {
    "Overview": page_overview,
    "Required queries": page_required,
    "All queries": page_all,
    "Dropout and replacement": page_dropout,
    "Member statement": page_statement,
    "Constraint tests": page_tests,
}

with st.sidebar:
    st.header("Gam'eya")
    selected = st.radio("Page", list(PAGES))
    st.caption(f"Data date: {DATA_DATE}")

PAGES[selected]()
