#!/usr/bin/env python3
"""PERFORMANCE.md's runner: one page measured in a fresh Sero test world.

    python3 Tests/perf/run.py URL JS [--env K=V ...] [--runs N] [--timeout S] [--app PATH]

Each run launches build/Sero.app (or --app) as SERO_PROBE=perf, on screen
(SERO_PERF_SHOWN) — Speedometer waits on animation frames, which a page
out of sight never gets —
opens URL in a bench tab, evaluates JS in the page every 2 s until it
returns something, prints that, and quits that Sero (only the one it
started). --env passes diagnostic switches such as SERO_PERF_OFF=forms.
"""
import json, os, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
WORLD = "perf"
SOCK = os.path.expanduser(f"~/Library/Application Support/Sero ({WORLD})/bench.sock")

def bench(*args):
    out = subprocess.run([os.path.join(ROOT, "bench"), "--world", WORLD, *args],
                         capture_output=True, text=True, timeout=60)
    return out.stdout.strip()

def pids():
    out = subprocess.run(["pgrep", "-x", "Sero"], capture_output=True, text=True).stdout
    return {int(p) for p in out.split()}

SUITE = f"com.surajbagal.sero.test.{WORLD}"

def ours(pid):
    """Only a Sero this runner started: its environment names the world."""
    out = subprocess.run(["ps", "eww", "-o", "command=", "-p", str(pid)], capture_output=True, text=True).stdout
    return f"SERO_PROBE={WORLD}" in out.split()

def run(url, js, env, timeout, app):
    for key in ("bench", "welcomed"):
        subprocess.run(["defaults", "write", SUITE, key, "-bool", "true"])
    if os.path.exists(SOCK): os.remove(SOCK)
    before = pids()
    flags = []
    for kv in [f"SERO_PROBE={WORLD}", "SERO_MEASURE=1", "SERO_PERF_SHOWN=1", *env]: flags += ["--env", kv]
    subprocess.run(["open", "-n", *flags, app])
    for _ in range(600):
        if os.path.exists(SOCK): break
        time.sleep(0.05)
    time.sleep(1.5)
    mine = {p for p in pids() - before if ours(p)}
    try:
        # In front before the page starts: a background tab's timers are
        # slowed to one a second, and it gets no animation frames.
        tab = bench("open", "about:blank").split()[0]
        bench("select", tab)
        time.sleep(3)
        bench("go", tab, url)
        started = time.time()
        covered = False
        while time.time() - started < timeout:
            time.sleep(2)
            # A window another app covers gets no animation frames: the run
            # would measure the wait, not the page. Said, and not counted.
            if '"windowUncovered" : false' in bench("probe").replace('": ', '" : '):
                covered = True
            value = bench("eval", tab, js)
            if value and value not in ("null", "undefined", "None", '""'):
                return ("covered " if covered else "") + value
        return "timeout"
    finally:
        for p in mine:
            try: os.kill(p, 15)
            except ProcessLookupError: pass
        time.sleep(2)

def main(argv):
    env, runs, timeout, app, rest = [], 1, 1800, os.path.join(ROOT, "build/Sero.app"), []
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--env": env.append(argv[i + 1]); i += 2
        elif a == "--runs": runs = int(argv[i + 1]); i += 2
        elif a == "--timeout": timeout = float(argv[i + 1]); i += 2
        elif a == "--app": app = argv[i + 1]; i += 2
        else: rest.append(a); i += 1
    url, js = rest
    if js.startswith("@"): js = open(js[1:]).read()
    done = tries = 0
    while done < runs and tries < runs * 3:
        tries += 1
        value = run(url, js, env, timeout, app)
        print(value, flush=True)
        if not value.startswith(("covered", "timeout")): done += 1

if __name__ == "__main__":
    main(sys.argv[1:])
