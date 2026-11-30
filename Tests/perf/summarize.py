#!/usr/bin/env python3
"""Speedometer results from Tests/perf/results, side by side: each setup's
score (mean of its runs) and the suites PERFORMANCE.md follows.

    python3 Tests/perf/summarize.py
"""
import glob, json, os, re, statistics

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "results")
SUITES = ["TodoMVC-JavaScript-ES5", "TodoMVC-JavaScript-ES6-Webpack-Complex-DOM", "TodoMVC-React-Complex-DOM",
          "TodoMVC-jQuery", "TodoMVC-Angular-Complex-DOM", "TodoMVC-Lit-Complex-DOM", "NewsSite-Next", "Charts-chartjs"]

def runs():
    out = {}
    for f in sorted(glob.glob(os.path.join(HERE, "baseline-*.json"))):
        out.setdefault("baseline (plain WKWebView)", []).append(json.load(open(f)))
    for f in sorted(glob.glob(os.path.join(HERE, "*.txt")) + glob.glob(os.path.join(HERE, "*.jsonl"))):
        label = os.path.basename(f).rsplit(".", 1)[0]
        for line in open(f):
            line = line.strip()
            if line.startswith("=="):
                label = os.path.basename(f).rsplit(".", 1)[0] + ": " + line[2:].strip()
            elif line.startswith('{"score"'):
                out.setdefault(label, []).append(json.loads(line))
    return out

def main():
    short = [re.sub(r"^TodoMVC-|-Complex-DOM$", "", s) for s in SUITES]
    print(f"{'setup':38} {'runs':>4} {'score':>12} " + " ".join(f"{s[:10]:>10}" for s in short))
    for label, rs in runs().items():
        scores = [float(r["score"]) for r in rs]
        sd = f"±{statistics.stdev(scores):.1f}" if len(scores) > 1 else rs[0]["delta"].replace(" ", "")
        cells = [statistics.mean(r["means"][s] for r in rs) for s in SUITES]
        print(f"{label[:38]:38} {len(rs):>4} {statistics.mean(scores):6.1f} {sd:>5} " + " ".join(f"{c:10.1f}" for c in cells))

if __name__ == "__main__":
    main()
