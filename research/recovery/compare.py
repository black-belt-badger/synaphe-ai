"""Offline R2 experiment. Run on POSIX with Python 3 and SQLite."""
import contextlib
import csv
import json
import multiprocessing as mp
import os
from pathlib import Path
import sqlite3
import sys
import tempfile
import time

# Each new directory is one logical run, source revision and receiver key.
CASES = {
    "invoice": [("model", ["A17", "USD", 1250])],
    "agent": [("model", "lookup S1"), ("tool", "provisional"),
              ("model", ["S1", "provisional"])],
    "bulletin": [("model", "lookup S1"), ("tool", "provisional"),
                 ("model", ["S1", "provisional"])],
    "filing": [("tool", ["A", 100]), ("tool", ["B", 120]),
               ("model", [20, ["A", "B"]])],
}
REVIEW = {"bulletin", "filing"}
MODES = ("disposable", "app-steps", "resumable")
CTX = mp.get_context("fork")


def connect(path):
    return sqlite3.connect(path, timeout=10, isolation_level=None)


@contextlib.contextmanager
def transaction(db):
    db.execute("BEGIN IMMEDIATE")
    try:
        yield
        db.commit()
    except BaseException:
        db.rollback()
        raise


def setup(folder):
    with contextlib.closing(connect(folder / "run")) as db:
        db.executescript("""
            CREATE TABLE run (id INTEGER PRIMARY KEY CHECK(id=1), phase TEXT, draft TEXT);
            CREATE TABLE steps (n INTEGER PRIMARY KEY, answer TEXT);
            CREATE TABLE events (seq INTEGER PRIMARY KEY, kind TEXT, n INTEGER, data TEXT);
        """)
    with contextlib.closing(connect(folder / "receiver")) as db:
        db.executescript("""
            CREATE TABLE calls (kind TEXT, n INTEGER);
            CREATE TABLE attempts (kind TEXT, n INTEGER);
            CREATE TABLE writes (revision INTEGER PRIMARY KEY, draft TEXT);
        """)


def cut(schedule, point):
    if schedule == point:
        os._exit(42)


def advance(mode, run, n, answer=None):
    if mode == "app-steps":
        if answer is None:
            run.execute("INSERT INTO steps VALUES (?,NULL)", (n,))
        else:
            run.execute("UPDATE steps SET answer=? WHERE n=?", (answer, n))
    elif mode == "resumable":
        kind = "dispatch" if answer is None else "observed"
        run.execute("INSERT INTO events(kind,n,data) VALUES (?,?,?)", (kind, n, answer))


def recover(mode, run):
    if mode == "app-steps":
        return dict(run.execute("SELECT n, answer FROM steps ORDER BY n"))
    state = {}
    if mode == "resumable":
        for kind, n, data in run.execute("SELECT kind,n,data FROM events ORDER BY seq"):
            if kind == "dispatch":
                assert n == len(state) and None not in state.values()
                state[n] = None
            else:
                assert kind == "observed" and n in state and state[n] is None
                state[n] = data
    return state


def verdict(case, seen):
    if case == "invoice":
        return "valid" if seen == [["A17", "USD", 1250]] else "reject"
    if case == "filing":
        facts = dict(seen[:-1])
        return "valid" if set(facts) == {"A", "B"} and all(isinstance(v, int) for v in facts.values()) and seen[-1] == [
            facts["B"] - facts["A"], sorted(facts)] else "reject"
    return "valid" if seen == ["lookup S1", "provisional", ["S1", "provisional"]] else "reject"


def worker(folder, mode, case, schedule, barrier=None):
    run, remote = connect(folder / "run"), connect(folder / "receiver")
    script = list(CASES[case])
    if schedule == "reverse":
        script[:2] = reversed(script[:2])
    if schedule == "wrong-invoice":
        script[-1] = ("model", ["A18", "USD", 1250])
    if schedule == "missing-source":
        script[1] = ("tool", ["B", None])
    phase = run.execute("SELECT phase FROM run").fetchone()
    if barrier:
        barrier.wait(10)  # Both have observed the same initial miss.
    if not phase or phase[0] == "active":
        seen = []
        for n, (kind, value) in enumerate(script):
            with transaction(run):
                if mode != "disposable":
                    run.execute("INSERT OR IGNORE INTO run VALUES (1,'active',NULL)")
                    state = recover(mode, run)
                    if n in state:
                        if state[n] is None:
                            return  # ambiguous in-flight operation
                        seen.append(json.loads(state[n]))
                        continue
                cut(schedule, f"before-{n}")
                advance(mode, run, n)
            cut(schedule, f"begun-{n}")
            remote.execute("INSERT INTO calls VALUES (?,?)", (kind, n))
            for _ in range(2 if schedule == "hidden-retry" and n == 0 else 1):
                remote.execute("INSERT INTO attempts VALUES (?,?)", (kind, n))
            if schedule == "invalid" and n == len(script) - 1:
                value = None
            seen.append(value)
            cut(schedule, f"answered-{n}")
            advance(mode, run, n, json.dumps(value))
            cut(schedule, f"observed-{n}")
        draft = json.dumps(seen[-1])
        status = verdict(case, seen)
        if status == "valid" and case in REVIEW:
            status = "review"
        with transaction(run):
            run.execute("INSERT OR IGNORE INTO run VALUES (1,'active',NULL)")
            run.execute("UPDATE run SET phase=?,draft=? WHERE phase='active'", (status, draft))
    cut(schedule, "review")
    with transaction(run):
        phase, draft = run.execute("SELECT phase,draft FROM run").fetchone()
        fresh = phase == "review"
        if fresh:
            run.execute("UPDATE run SET phase='sending'")
    if fresh:  # fixed approval for revision 1 in the experiment
        cut(schedule, "send-before")
        if schedule != "reject-lost":
            remote.execute("INSERT INTO writes VALUES (1,?)", (draft,))
        cut(schedule, "reject-lost")
        cut(schedule, "send-after")
    if fresh or phase == "sending":
        receipt = remote.execute("SELECT draft FROM writes WHERE revision=1").fetchone()
        if receipt == (draft,):
            run.execute("UPDATE run SET phase='accepted'")


def trial(mode, case, schedule):
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        setup(folder)
        barrier = CTX.Barrier(2) if schedule == "race" else None
        jobs = [CTX.Process(target=worker, args=(folder, mode, case, schedule, barrier))
                for _ in range(2 if barrier else 1)]
        for job in jobs:
            job.start()
        for job in jobs:
            job.join(15)
            expected = 0 if schedule in {"normal","race","invalid","hidden-retry","wrong-invoice","reverse","missing-source"} else 42
            assert job.exitcode == expected, (case, mode, schedule, job.exitcode)
        start = time.monotonic_ns()
        worker(folder, mode, case, "resume")
        restart_us = (time.monotonic_ns() - start) // 1000
        worker(folder, mode, case, "resume")
        with contextlib.closing(connect(folder / "run")) as run, contextlib.closing(connect(folder / "receiver")) as remote:
            phase = run.execute("SELECT phase FROM run").fetchone()[0]
            state = recover(mode, run)
            counts = dict(remote.execute("SELECT kind,count(*) FROM calls GROUP BY kind"))
            attempts = remote.execute("SELECT count(*) FROM attempts").fetchone()[0]
            writes = remote.execute("SELECT count(*) FROM writes").fetchone()[0]
        kinds = [k for k, _ in CASES[case]]
        size = len(kinds)
        held = mode != "disposable" and schedule.startswith(("begun-", "answered-"))
        pending_send = schedule in {"send-before","reject-lost"}
        expected = "active" if held else "sending" if pending_send else "reject" if schedule in {"invalid","wrong-invoice","missing-source"} else "accepted" if case in REVIEW else "valid"
        assert phase == expected and writes == int(expected == "accepted")
        prefix = int(schedule.split("-")[1]) if schedule.startswith(("before-","begun-","answered-","observed-")) else 0
        completed = prefix + int(schedule.startswith(("answered-", "observed-")))
        dispatched = kinds[:completed] if held else kinds
        if mode == "disposable":
            dispatched += kinds if barrier else kinds[:completed]
        assert all(counts.get(k,0) == dispatched.count(k) for k in ["model","tool"])
        assert attempts == len(dispatched) + int(schedule == "hidden-retry")
        assert sum(v is None for v in state.values()) == int(held)
        # Disposable budget is per invocation. Durable budget charges dispatch intent.
        remaining = size - len(state) if mode != "disposable" else 0
        return [case, mode, schedule, phase, size, counts.get("model",0), counts.get("tool",0),
                attempts, sum(v is not None for v in state.values()), remaining, writes,
                int(held or pending_send), (folder / "run").stat().st_size, restart_us]


if __name__ == "__main__":
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow("case mode cut phase planned model tool attempts durable_observations remaining writes unresolved run_bytes restart_us".split())
    for case, script in CASES.items():
        cuts = ["normal","race","invalid","hidden-retry"]
        cuts += [f"{point}-{n}" for n in range(len(script))
                 for point in ["before","begun","answered","observed"]]
        if case == "invoice":
            cuts.append("wrong-invoice")
        if case == "filing":
            cuts.extend(["reverse", "missing-source"])
        if case in REVIEW:
            cuts += ["review","send-before","send-after","reject-lost"]
        for schedule in cuts:
            for mode in MODES:
                writer.writerow(trial(mode, case, schedule))
