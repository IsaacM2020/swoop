"""race.py - which model is fast AND right? Made-up screens only.
Run:  SWOOP_API_KEY=... uv run --with openai python bench/race.py model [model...]"""
import re, sys, time, statistics as st
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from client import client as connect

SYSTEM = (Path(__file__).parent.parent / "prompt.txt").read_text()
PAD = "\n".join(f'[{n}] link "{t}"' for n, t in enumerate(
    ["Home", "Shop", "Sport", "Weather", "Culture", "Travel", "Science", "Letters", "Archive", "Podcasts", "Crossword", "About us",
     "Contact", "Careers", "Privacy", "Terms", "Cookies", "Newsletter", "Events", "Partners"], 40))
SAFARI = f'App: Safari\n[1] button "Back"\n[2] button "Reload"\n[3] text field "Address and search" = "news.example"\n[4] button "New Tab"\n{PAD}'
KEYNOTE = ('App: Report editor\n[1] button "Undo"\n[2] button "Share"\n[3] button "Export"\n[4] button "Print"\n[5] text area "Body" = "Quarterly notes"\n'
           '[6] pop-up "Zoom" = "100%"\n[7] table row "First draft"\n[8] table row "Second draft"\n[9] table row "Final"\n' + PAD)
CHAT = 'App: WhatsApp\n[1] text field "Search"\n[2] row "Sam: What time are you coming?" (selected)\n[3] row "Class group"\n[9] text area "Type a message" (focused)\n[10] button "Voice message"'
BILL = 'App: Preview\n[1] text "Rent 900"\n[2] text "Power 184"\n[3] text "Water 200"\n[4] text "Total 1,284"\n[5] button "Markup"'

def first(p): return lambda L: bool(re.match(p, L[0], re.I))
def any_(p): return lambda L: any(re.match(p, x, re.I) for x in L)
CASES = [
    ("partial-open", "open spotify and", True, "", SAFARI, lambda L: L[0].lower() == "open spotify" and L[-1] == "wait" and len(L) == 2),
    ("partial-nothing", "can you open the", True, "", SAFARI, lambda L: L == ["wait"]),
    ("partial-growing", "search youtube for simple", True, "", SAFARI, lambda L: not any("search_query" in x for x in L)),
    ("search", "search youtube for simple harmonic motion", False, "", SAFARI, first(r"url https://www\.youtube\.com/results\?search_query=simple.harmonic")),
    ("press", "export this please", False, "", KEYNOTE, first(r"press 3$")),
    ("correct", "open the first draft no wait the other one the second draft", False, 'press 7 "First draft" -> ok', KEYNOTE, first(r"press 8$")),
    ("reply", "tell sam I'll be there at six", False, "", CHAT, lambda L: any_(r"type 9 .*six.*<enter>")(L) and L[-1] == "done"),
    ("question", "what's the total on this", False, "", BILL, any_(r"say .*1,?284")),
    ("show", "where do I change the zoom", False, "", KEYNOTE, lambda L: any_(r"draw 6")(L) and not any_(r"press")(L)),
    ("sum", "open calculator and work out 347 times 28", False, "", SAFARI, lambda L: L[0].lower() == "open calculator" and (any_(r"write 347\s*[*x×]\s*28")(L) or L[-1] == "more")),
]

def ask(client, model, case):
    name, said, talking, did, screen, ok = case
    user = f"Words so far: {said}\nStill talking: {'yes' if talking else 'no'}\nAlready done: {did or 'nothing'}\n\n{screen}"
    t0 = time.monotonic(); line1 = None; buf = ""; use = None
    kw = dict(model=model, stream=True, max_tokens=200, temperature=0, stream_options={"include_usage": True},
              messages=[{"role": "system", "content": SYSTEM}, {"role": "user", "content": user}])
    prov = {"sort": "latency"}
    if "@" in model:
        kw["model"], p = model.split("@"); prov = {"only": [p]}
    for think in ({"enabled": False}, {"effort": "minimal"}, {"effort": "low"}, None):
        try:
            s = client.chat.completions.create(extra_body={"provider": prov, **({"reasoning": think} if think else {})}, **kw)
            break
        except Exception as e:
            if getattr(e, "status_code", 0) != 400: raise
    for ch in s:
        use = ch.usage or use
        if ch.choices and ch.choices[0].delta.content:
            buf += ch.choices[0].delta.content
            if line1 is None and "\n" in buf.strip("\n"): line1 = time.monotonic() - t0
    total = time.monotonic() - t0
    lines = [x.strip() for x in buf.strip().splitlines() if x.strip()]
    return name, bool(lines) and bool(ok(lines)), line1 or total, total, lines, use

def run(model, rounds=2):
    client = connect().with_options(timeout=15, max_retries=0)
    got, bad, err, tin, tout = [], [], [], 0, 0
    for _ in range(rounds):
        for c in CASES:
            try: r = ask(client, model, c)
            except Exception as e:
                err.append(f"{type(e).__name__} {str(e)[:110]}")
                if len(err) >= 3: break
                continue
            got.append(r)
            if r[5]: tin += r[5].prompt_tokens; tout += r[5].completion_tokens
            if not r[1]: bad.append(f"{r[0]}: {' | '.join(r[4])[:90]}")
        if len(err) >= 3: break
    if not got: return f"{model:42} FAILED {err[:1]}"
    f = sorted(x[2] for x in got)
    return (f"{model:42} right {sum(x[1] for x in got)}/{len(got)}  first command {st.median(f):.2f}s (worst {f[-1]:.2f})  all {st.median(x[3] for x in got):.2f}s  "
            f"tokens {tin//len(got)}+{tout//len(got)}" + (f"  errors {len(err)}" if err else "") + "".join("\n      x " + b for b in sorted(set(bad))[:5]))

if __name__ == "__main__":
    with ThreadPoolExecutor(4) as ex:
        for line in ex.map(run, sys.argv[1:]): print(line, flush=True)
