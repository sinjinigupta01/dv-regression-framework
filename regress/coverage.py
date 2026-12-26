"""Covergroup bins from Verilator databases, and ranking of runs by coverage."""
from collections import defaultdict
import re


def covergroup_bins(path):
    """Return {bin name: hits}. Instances of the same covergroup are summed."""
    bins = defaultdict(int)
    with open(path, encoding="latin1") as handle:
        for line in handle:
            if not line.startswith("C '") or "\x02covergroup" not in line:
                continue
            key, count = line[3:].rsplit("' ", 1)
            fields = dict(part.split("\x02", 1) for part in key.split("\x01") if "\x02" in part)
            name = fields["h"].split("::")[-1]
            name = re.sub(r"#\([^)]*\)", "", name)
            name = name.replace("[", ":").replace("]", "").replace(",", "-")
            bins[re.sub(r"[^A-Za-z0-9_.:-]", "", name)] += int(count)
    return dict(bins)


def rank(results):
    """Greedy set cover per suite: the fewest runs that keep all coverage.

    At each step take the run that adds most new bins; break ties by run time.
    """
    suites = defaultdict(list)
    for r in results:
        hit = {b for b, n in r.get("coverage", {}).items() if n > 0}
        seconds = r.get("process", {}).get("duration_s") or 0
        if r["status"] == "PASS":
            suites[r["case"].get("suite", "manifest")].append((r["id"], hit, seconds))
    ranked = {}
    for suite, runs in suites.items():
        goal = set().union(*(hit for _, hit, _ in runs))
        covered, picks, left = set(), [], list(runs)
        while covered != goal:
            best = max(left, key=lambda run: (len(run[1] - covered), -run[2]))
            covered |= best[1]
            left.remove(best)
            picks.append({"id": best[0], "covered": len(covered), "seconds": best[2]})
        ranked[suite] = {"runs": len(runs), "bins": len(goal), "picks": picks,
                         "seconds_all": round(sum(s for _, _, s in runs), 1),
                         "seconds_ranked": round(sum(p["seconds"] for p in picks), 1)}
    return ranked


def rank_text(ranked):
    lines = []
    for suite, r in ranked.items():
        lines.append(f"{suite}: {len(r['picks'])} of {r['runs']} passing runs keep all {r['bins']} covered bins "
                     f"({r['seconds_ranked']} s instead of {r['seconds_all']} s)")
        lines += [f"  {p['covered']:4d} bins  {p['id']}" for p in r["picks"]]
    return "\n".join(lines)
