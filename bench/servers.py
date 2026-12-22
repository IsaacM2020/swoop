"""servers.py - same AI, many servers: which one answers, how fast, how much is cached, what it costs. Made-up screen only.
Run:  SWOOP_API_KEY=... uv run --with openai python bench/servers.py auto NAME NAME ..."""
import sys, time, statistics as st, random
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
from race import SYSTEM
from client import client as connect
MODEL = "deepseek/deepseek-v4.1-flash-1214"
WORDS = ["export this", "export this and", "export this and then", "export this and then zoom out", "export this and then zoom out a bit", "show me where the share button is"]
def screen(seed):
    r = random.Random(seed)
    return "App: Report editor\n[1] button \"Undo\"\n[2] button \"Share\"\n[3] button \"Export\"\n" + "\n".join(
        f'[{i}] {r.choice(["button","link","row","text"])} "{" ".join(r.choice(["north","review","draft","paper","market","team","final","monday","budget","photo"]) for _ in range(5))}"' for i in range(4, 125))
def probe(p):
    c = connect().with_options(timeout=15, max_retries=0)
    prov = {"sort": "latency"} if p == "auto" else {"only": [p], "allow_fallbacks": False}
    s = screen(p + str(time.time())); t1s = []; who = []; cached = []; tin = 0; good = 0; err = ""
    for w in WORDS:
        t0 = time.monotonic(); buf = ""; first = None; use = None
        try:
            r = c.chat.completions.create(model=MODEL, stream=True, max_tokens=120, temperature=0, stream_options={"include_usage": True},
                extra_body={"provider": prov, "reasoning": {"enabled": False}},
                messages=[{"role": "system", "content": SYSTEM}, {"role": "user", "content": f"{s}\n\nWords so far: {w}\nStill talking: no\nAlready done: nothing"}])
            for ch in r:
                use = ch.usage or use; pr = getattr(ch, "provider", None)
                if pr and (not who or len(who) <= len(t1s)): who.append(pr)
                if ch.choices and ch.choices[0].delta.content:
                    buf += ch.choices[0].delta.content
                    if first is None and "\n" in buf.strip("\n"): first = time.monotonic() - t0
            t1s.append(first or time.monotonic() - t0)
            if use: tin = use.prompt_tokens; cached.append((getattr(use.prompt_tokens_details, "cached_tokens", 0) or 0) if use.prompt_tokens_details else 0)
            good += ("draw 2" in buf) if "share" in w else ("press 3" in buf)
        except Exception as e: err = str(e)[:90]
    return f"{p:26} ok {good}/{len(WORDS)}  first line {st.median(t1s) if t1s else 0:.2f}s max {max(t1s, default=0):.2f}  in {tin} cached {cached}  {sorted(set(who))} {err}"
if __name__ == "__main__":
    with ThreadPoolExecutor(6) as ex:
        for l in ex.map(probe, sys.argv[1:]): print(l, flush=True)
