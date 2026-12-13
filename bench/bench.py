#!/usr/bin/env python3
"""A/B decode benchmark for PolyStrata strata-poly configs.

Starts a throwaway server on port 8199 with a copy of your config (plus/minus flags),
sends the same prompts at temperature 0, then prints decode tok/s and draft acceptance
read from the engine log. Your real config is never modified.

Usage:
  python3 bench.py NAME "EXTRA FLAGS" ["FLAGS TO DROP"]

Examples:
  python3 bench.py A_current ""                         # baseline
  python3 bench.py B_threads8 "--threads 8"             # add a flag
  python3 bench.py C_basinkv "--basinkv" "--kv"         # add --basinkv, drop --kv <value>
  CODE_CHARS=240000 SHORT=0 python3 bench.py L_long ""  # ~60K-token context test only

Environment:
  POLYSTRATA  path to the PolyStrata folder        (default ~/PolyStrata)
  CONFIG      path to your strata-*.json config    (default: the Qwen4 IQ2_XS one)
  CODE_CHARS  characters of code in the "agent" prompt (48000 ~ 12K tokens, 240000 ~ 60K)
  SHORT       1 = also run the 3 short chat prompts (default 1)
"""
import json, os, re, signal, subprocess, sys, time, urllib.request

ROOT = os.path.expanduser(os.environ.get("POLYSTRATA", "~/PolyStrata"))
TERM = f"{ROOT}/terminal"
BASE = os.environ.get("CONFIG", f"{TERM}/strata-qwen4-qwen4-35b-a3b-uncensored-ad-iq2_xs.json")
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "runs")
PORT = 8199
os.makedirs(OUT, exist_ok=True)

name, extra = sys.argv[1], sys.argv[2].split()
drop = sys.argv[3].split() if len(sys.argv) > 3 else []  # flags (with their value) to remove

cfg = json.load(open(BASE))
args, out, i = cfg["args"], [], 0
while i < len(args):
    a = args[i]
    if a in drop:
        i += 1
        if i < len(args) and not args[i].startswith("--"):
            i += 1
        continue
    out.append(a); i += 1
cfg["args"] = out + extra
cfg["log"] = f"{OUT}/{name}.log"
cfg["warm_start"] = False
cfgp = f"{OUT}/{name}.json"
json.dump(cfg, open(cfgp, "w"), indent=1)
open(cfg["log"], "w").close()

srv = subprocess.Popen([f"{TERM}/.venv/bin/python", f"{TERM}/serve/server.py", "--engine", "strata",
                        "--config", cfgp, "--port", str(PORT)], cwd=TERM,
                       stdout=open(f"{OUT}/{name}.server.out", "w"), stderr=subprocess.STDOUT,
                       start_new_session=True)
try:
    for _ in range(300):
        try:
            urllib.request.urlopen(f"http://127.0.0.1:{PORT}/health", timeout=2)
            break
        except Exception:
            if srv.poll() is not None:
                sys.exit(f"server died, see {OUT}/{name}.server.out")
            time.sleep(2)

    # Real source code as a long "agent" context (PolyStrata's own server.py).
    code = open(f"{TERM}/serve/server.py").read()[: int(os.environ.get("CODE_CHARS", "48000"))]
    prompts = [("warmup", "Say hi.", 32)]
    if os.environ.get("SHORT", "1") == "1":
        prompts += [
            ("chat1", "Explain how a hash table finds a value, including collisions and one small example.", 512),
            ("chat2", "Write a Python function that parses ISO-8601 durations like P1DT2H30M into seconds, with tests.", 512),
            ("chat3", "Compare TCP and QUIC congestion control in a few paragraphs.", 512),
        ]
    prompts.append(("agent", "Here is a source file:\n```python\n" + code + "\n```\nRewrite the first function that "
                    "handles HTTP requests in this file with clearer structure. Output the full rewritten function.", 768))
    for tag, p, n in prompts:
        body = {"model": "x", "messages": [{"role": "user", "content": p}], "max_tokens": n,
                "temperature": 0, "stream": False}
        req = urllib.request.Request(f"http://127.0.0.1:{PORT}/v1/chat/completions",
                                     json.dumps(body).encode(), {"Content-Type": "application/json"})
        t = time.time()
        urllib.request.urlopen(req, timeout=900).read()
        print(f"  {tag} done {time.time()-t:.1f}s", flush=True)
finally:
    os.killpg(srv.pid, signal.SIGTERM)
    try:
        srv.wait(60)
    except Exception:
        os.killpg(srv.pid, signal.SIGKILL)

log = open(cfg["log"], errors="ignore").read()
m = re.search(r"(\d+) of (\d+) routed experts in VRAM", log)
print(f"[{name}] experts in VRAM: {m.group(1) if m else '?'}")
reqs = re.findall(r"prompt (\d+) tokens.*?(\d+) generated in (\d+) ms \(([\d.]+) tok/s\)(?:, drafts accepted (\d+) of (\d+))?", log)
G = T = A = D = 0
for p, g, ms, tps, a, d in reqs:
    g, ms = int(g), int(ms)
    if g < 50:
        continue
    acc = f"{100*int(a)/int(d):.0f}%" if d else "-"
    print(f"  ctx={p:>6} gen={g:4d} {tps:>6} tok/s accept={acc}")
    G += g; T += ms
    if d: A += int(a); D += int(d)
if T:
    print(f"[{name}] TOTAL decode {G*1000/T:.1f} tok/s, accept {100*A/max(D,1):.0f}%")
