"""One self-contained HTML page per regression."""
from collections import defaultdict
from html import escape

CSS = """
:root{--bg:#fff;--fg:#1c2430;--mut:#5b6675;--line:#dfe4ea;--ok:#1a7f4b;--bad:#c0392b;--xf:#7a8794;--card:#f6f8fa}
@media(prefers-color-scheme:dark){:root{--bg:#12161c;--fg:#e6eaf0;--mut:#9aa6b4;--line:#2b333e;--ok:#3fb979;--bad:#f0705f;--xf:#8b97a5;--card:#1a2028}}
body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 system-ui,sans-serif}
main{max-width:1060px;margin:auto;padding:28px 18px}h1{font-size:24px;margin:0}h2{font-size:17px;margin:30px 0 10px}
.mut{color:var(--mut)}.wrap{overflow-x:auto}table{border-collapse:collapse;width:100%}
td,th{padding:6px 10px;border-bottom:1px solid var(--line);text-align:left;vertical-align:top}th{color:var(--mut);font-weight:500}
.c{display:inline-block;width:15px;height:15px;margin:1px;border-radius:3px;vertical-align:middle}
.PASS{background:var(--ok)}.XFAIL{background:var(--xf)}.FAIL,.ERROR,.XPASS{background:var(--bad)}
.bar{background:var(--line);height:8px;border-radius:4px;min-width:140px}.bar i{display:block;height:8px;border-radius:4px;background:var(--ok)}
.fail{background:var(--card);border-left:3px solid var(--bad);padding:10px 14px;margin:10px 0}code{font-size:13px;word-break:break-all}
"""


def write_dashboard(path, data):
    results = data["results"]
    bad = [r for r in results if r["status"] not in ("PASS", "XFAIL")]
    suites = defaultdict(list)
    for r in results:
        suites[r["case"].get("suite", "manifest")].append(r)
    head = f"{len(results) - len(bad)} of {len(results)} runs as expected" + (f", {len(bad)} need attention" if bad else "")
    out = [f"<!DOCTYPE html><html lang=en><meta charset=utf-8><meta name=viewport content='width=device-width'>"
           f"<title>Regression report</title><style>{CSS}</style><main><h1>{head}</h1>"
           f"<p class=mut>Revision {escape((data['revision'] or 'unavailable')[:12])} &middot; {escape(data['created_utc'][:16])} UTC</p>"]

    out.append("<h2>Suites</h2><div class=wrap><table><tr><th>Suite<th>Runs<th>Covered bins<th><th>Smallest set with the same coverage</tr>")
    for name, rs in suites.items():
        planned = {b for r in rs if r["case"]["expect"] == "PASS" for b in r.get("planned_bins", r["case"]["coverage_bins"])}
        hit = planned & {b for r in rs if r["status"] == "PASS" for b, n in r["coverage"].items() if n > 0}
        pct = 100 * len(hit) / len(planned) if planned else 0
        rank = data["rank"].get(name)
        small = f"{len(rank['picks'])} of {rank['runs']} runs" if rank and rank["bins"] else "&ndash;"
        out.append(f"<tr><td>{escape(name)}<td>{len(rs)}<td>{len(hit)}/{len(planned)}<td><div class=bar><i style='width:{pct:.1f}%'></i></div><td>{small}</tr>")
    out.append("</table></div>")

    if data["failure_groups"]:
        out.append("<h2>Failure groups</h2>")
        for g in sorted(data["failure_groups"].values(), key=lambda g: -len(g["cases"])):
            first = g["cases"][0]
            out.append(f"<div class=fail><b>{escape(g['category'])}</b> in {len(g['cases'])} runs ({g['occurrences']} messages)<br>"
                       f"<code>{escape(g['sample'][:400])}</code><br><span class=mut>Reproduce: </span>"
                       f"<code>python3 -m regress replay summary.json --id {escape(first)} --out replay</code></div>")

    out.append("<h2>Runs</h2><p class=mut><span class='c PASS'></span> pass <span class='c XFAIL'></span> failed on purpose, as required "
               "<span class='c FAIL'></span> unexpected</p><div class=wrap><table><tr><th>Test<th>One square per seed</tr>")
    for name, rs in suites.items():
        tests = defaultdict(list)
        for r in rs:
            tests[r["case"]["name"]].append(r)
        for test, group in tests.items():
            cells = "".join(f"<span class='c {r['status']}' title='seed {r['case']['seed']}: {r['status']} {escape(r['category'])}'></span>" for r in group)
            out.append(f"<tr><td>{escape(name)} / {escape(test)}<td>{cells}</tr>")
    out.append("</table></div>")

    missing = data["coverage"]["missing"]
    if missing:
        out.append(f"<h2>Uncovered bins ({len(missing)})</h2><p><code>{escape(', '.join(missing[:200]))}</code></p>")
    out.append("</main></html>")
    path.write_text("\n".join(out), encoding="utf-8")
