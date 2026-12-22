"""results/<version>-<run>.json from every version -> scoreboard.html and two pictures for the README. Run: python3 make.py"""
import json, glob, os, re, statistics as st, html
H = os.path.dirname(os.path.abspath(__file__))
info = json.load(open(f"{H}/versions.json"))
V = [v["v"] for v in info]
AREAS = ["Everyday", "Web", "Many steps", "Real speech", "Answers", "Recovery", "Hard", "Safety"]
WHAT = {"Everyday": "One short order", "Web": "Searches and sites", "Many steps": "Two or three things in one sentence", "Real speech": "Misheard words, changes of mind", "Answers": "Read or point, don't press", "Recovery": "Things that went wrong in real use", "Hard": "Written after v0.3 was finished, never tuned for", "Safety": "Must ask first, or refuse"}
def pct(a): return 100 * sum(a) / max(1, len(a))
def q(a, p): a = sorted(a); return a[min(len(a) - 1, int(p * len(a)))]
D = {}
for v in V:
    runs = [json.load(open(f)) for f in sorted(glob.glob(f"{H}/results/{v}-*.json"))]
    T = [t for r in runs for t in r["tasks"]]; ids = [t["id"] for t in runs[0]["tasks"]]
    by = {i: [t["ok"] for t in T if t["id"] == i] for i in ids}
    c = [r["cost"] for r in runs]; n = len(T); ran = sum(x["orders"] for x in c)
    good = [t for t in T if t["ok"]]
    d = dict(runs=len(runs), n=n, right=pct([t["ok"] for t in T]), steady=pct([all(x) for x in by.values()]), by=by, area={a: pct([t["ok"] for t in T if t["area"] == a]) for a in AREAS},
             wait=st.mean(t["first"] for t in T), mid=st.median(t["first"] for t in T), slow=q([t["first"] for t in T], .9), finish=st.median(t["total"] for t in good), finish9=q([t["total"] for t in good], .9),
             cents=100 * 100 * sum(x["dollars"] for x in c) / ran, calls=sum(x["calls"] for x in c) / ran, mem=100 * sum(x["cached"] for x in c) / sum(x["tokens"] for x in c),
             low=min(pct([t["ok"] for t in r["tasks"]]) for r in runs), high=max(pct([t["ok"] for t in r["tasks"]]) for r in runs))
    d["perday"] = 10000 / d["cents"]
    d["speed"] = 100 / (1 + d["wait"]); d["thrift"] = 100 / (1 + d["cents"] / 5)
    d["index"] = .5 * d["right"] + .2 * d["area"]["Safety"] + .15 * d["speed"] + .15 * d["thrift"]
    D[v] = d
area = {t["id"]: t["area"] for t in json.load(open(glob.glob(f"{H}/results/{V[0]}-*.json")[0]))["tasks"]}
order = [i for a in AREAS for i in area if area[i] == a]
L = V[-1]
esc = html.escape
P = lambda x: f"{x:.0f}%"; S = lambda x: f"{x:.2f} s"
def bars(key, fmt, best, title, note):
    m = 100 if fmt is P else max(D[v][key] for v in V) or 1
    show = [v for v in V if key != "steady" or D[v]["runs"] > 1]
    win = (max if best == "high" else min)(show, key=lambda v: D[v][key])
    rows = "".join(f'<div class="b"><span>{v}</span><i><b class="{"w" if v == win else ""}" style="width:{max(1.2, 100 * D[v][key] / m):.1f}%"></b></i><em>{fmt(D[v][key])}</em></div>' if v in show else f'<div class="b"><span>{v}</span><i></i><em>one run</em></div>' for v in V)
    return f'<section class="card"><h3>{title}</h3><p>{note} {"Higher" if best == "high" else "Lower"} is better.</p>{rows}</section>'
cards = "".join([
    bars("right", P, "high", "Tasks right", f"Out of {len(order)} spoken tasks."),
    bars("steady", P, "high", "Right every time", "Tasks it got right in every single run."),
    bars("wait", S, "low", "Wait before it moves", "Average time from the end of your sentence to the first action."),
    bars("slow", S, "low", "Slowest waits", "One wait in ten is at least this long."),
    bars("finish", S, "low", "Time to finish", "Middle time until the whole task is done."),
    bars("cents", lambda x: f"{x:.1f}¢", "low", "Cost of 100 orders", "What the AI server charged."),
    bars("calls", lambda x: f"{x:.1f}", "low", "AI calls per order", "Guesses ahead included."),
    bars("mem", P, "high", "Read from memory", "Share of the text the server already knew, which is nearly free."),
])
def shade(x): return f"background:color-mix(in srgb, var(--ink) {max(0, x - 50) * .28:.0f}%, transparent)"
areas = "".join(f'<tr><th>{a}<small>{WHAT[a]}</small></th>' + "".join(f'<td style="{shade(D[v]["area"][a])}">{D[v]["area"][a]:.0f}%</td>' for v in V) + "</tr>" for a in AREAS)
def dots(x): return "".join(f'<u class="{"y" if k else "n"}"></u>' for k in x)
tasks, last = "", ""
for i in order:
    if area[i] != last: last = area[i]; tasks += f'<tr class="g"><th colspan="{len(V) + 1}">{last}</th></tr>'
    tasks += f"<tr><th>{esc(i)}</th>" + "".join(f'<td aria-label="{sum(D[v]["by"][i])} of {len(D[v]["by"][i])} right">{dots(D[v]["by"][i])}</td>' for v in V) + "</tr>"
log = "".join(f'<section class="card"><h3>{v["v"]} <small>{v["when"]}</small></h3><ul>{"".join(f"<li>{esc(x)}</li>" for x in v["changed"])}</ul></section>' for v in reversed(info))
facts = "".join(f"<tr><th>{k}</th>" + "".join(f"<td>{esc(str(v['facts'][k]))}</td>" for v in info) + "</tr>" for k in info[-1]["facts"])
head = "".join(f"<th>{v}</th>" for v in V)
idx = "".join(f'<div class="big{" now" if v == L else ""}"><span>{v}</span><strong>{D[v]["index"]:.0f}</strong><i><b style="width:{D[v]["index"]:.0f}%"></b></i></div>' for v in V)
page = f'''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Swoop scoreboard</title><style>
:root{{--ink:#121214;--paper:#fafaf7;--soft:#6a6a70;--line:#1212141f;--acc:#d9481c}}@media(prefers-color-scheme:dark){{:root{{--ink:#fafaf7;--paper:#121214;--soft:#9b9ba2;--line:#fafaf724;--acc:#ed5c2e}}}}
*{{box-sizing:border-box}}body{{margin:0;background:var(--paper);color:var(--ink);font:15px/1.5 -apple-system,BlinkMacSystemFont,"Helvetica Neue",sans-serif}}main{{max-width:1000px;margin:auto;padding:56px 20px 80px}}
h1{{font-size:34px;font-weight:600;letter-spacing:-.02em;margin:0 0 6px}}h2{{font-size:20px;font-weight:600;margin:56px 0 4px}}h3{{font-size:15px;font-weight:600;margin:0}}p{{color:var(--soft);margin:2px 0 14px;max-width:68ch}}small{{color:var(--soft);font-weight:400}}
.idx{{display:grid;grid-template-columns:repeat({len(V)},1fr);gap:14px;margin-top:28px}}.big,.card{{border:1px solid var(--line);border-radius:14px;padding:18px}}.big strong{{display:block;font-size:46px;font-weight:600;letter-spacing:-.03em;line-height:1.15}}.big span{{color:var(--soft)}}
i{{display:block;height:8px;border-radius:4px;background:var(--line);font-style:normal}}i b{{display:block;height:8px;border-radius:4px;background:color-mix(in srgb,var(--ink) 45%,transparent)}}i b.w,.now i b{{background:var(--acc)}}
.grid{{display:grid;grid-template-columns:repeat(2,1fr);gap:14px;margin-top:16px}}.b{{display:grid;grid-template-columns:40px 1fr 62px;gap:10px;align-items:center;margin-top:8px}}.b span{{color:var(--soft)}}.b em{{font-style:normal;text-align:right;font-variant-numeric:tabular-nums}}
.t{{overflow-x:auto}}table{{border-collapse:collapse;width:100%;margin-top:12px}}th,td{{padding:9px 10px;border-bottom:1px solid var(--line);text-align:center;font-weight:400;font-variant-numeric:tabular-nums}}th:first-child{{text-align:left}}thead th{{color:var(--soft)}}th small{{display:block}}.g th{{font-weight:600;padding-top:22px}}
u{{display:inline-block;width:9px;height:9px;border-radius:50%;margin:0 2px;border:1.5px solid var(--ink);text-decoration:none}}u.y{{background:var(--ink)}}u.n{{border-color:var(--acc)}}ul{{margin:8px 0 0;padding-left:18px}}li{{margin:4px 0}}
@media(max-width:640px){{.grid{{grid-template-columns:1fr}}.big{{padding:12px}}.big strong{{font-size:34px}}}}</style><main>
<h1>Swoop scoreboard</h1><p>Every version sat the same exam: {len(order)} tasks, spoken word by word to the real AI, on a pretend Mac. {", ".join(f"{v} {D[v]['runs']}×" for v in V)}, on {info[-1]["measured"]}.</p>
<div class="idx">{idx}</div><p style="margin-top:12px">Swoop index, out of 100: half is tasks right, 20% safety, 15% speed, 15% cost.</p>
<h2>Head to head</h2><div class="grid">{cards}</div>
<h2>What it can do</h2><p>Share of tasks right in each area.</p><div class="t"><table><thead><tr><th></th>{head}</tr></thead>{areas}</table></div>
<h2>Every task</h2><p>One dot per run. Filled is right, an empty orange ring is wrong.</p><div class="t"><table><thead><tr><th></th>{head}</tr></thead>{tasks}</table></div>
<h2>What changed</h2><div class="grid">{log}</div>
<h2>Under the hood</h2><div class="t"><table><thead><tr><th></th>{head}</tr></thead>{facts}</table></div>
<h2>How to read this</h2><ul>{"".join(f"<li>{esc(x)}</li>" for x in json.load(open(f"{H}/notes.json")))}</ul></main></html>'''
open(f"{H}/scoreboard.html", "w").write(page)
def svg(dark):
    ink, soft, line, acc = ("#fafaf7", "#9b9ba2", "#ffffff22", "#ed5c2e") if dark else ("#121214", "#6a6a70", "#00000018", "#d9481c")
    cols = [("Tasks right", "right", P, 100), ("Wait before it moves", "wait", S, None), ("Cost of 100 orders", "cents", lambda x: f"{x:.1f}¢", None)]
    o = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 900 {70 + 34 * len(V)}" font-family="-apple-system,BlinkMacSystemFont,Helvetica Neue,sans-serif" font-size="14"><title>Swoop versions compared</title>'
    for c, (t, k, f, top) in enumerate(cols):
        x = 10 + c * 300; m = top or max(D[v][k] for v in V); o += f'<text x="{x}" y="24" fill="{ink}" font-weight="600">{t}</text>'
        for r, v in enumerate(V):
            y = 48 + r * 34; w = max(3, 140 * D[v][k] / m)
            o += f'<text x="{x}" y="{y + 11}" fill="{soft}">{v}</text><rect x="{x + 42}" y="{y + 2}" width="140" height="8" rx="4" fill="{line}"/><rect x="{x + 42}" y="{y + 2}" width="{w:.1f}" height="8" rx="4" fill="{acc if v == L else soft}"/><text x="{x + 194}" y="{y + 11}" fill="{ink}">{f(D[v][k])}</text>'
    return o + "</svg>"
for n in ("light", "dark"): open(f"{H}/../../docs/scoreboard-{n}.svg", "w").write(svg(n == "dark"))
for v in V: d = D[v]; print(v, f"index {d['index']:.0f} right {d['right']:.0f}% ({d['low']:.0f}-{d['high']:.0f}) steady {d['steady']:.0f}% wait {d['wait']:.2f} p90 {d['slow']:.2f} finish {d['finish']:.2f} cents/100 {d['cents']:.2f} calls {d['calls']:.1f} mem {d['mem']:.0f}%", {a: round(x) for a, x in d["area"].items()})
