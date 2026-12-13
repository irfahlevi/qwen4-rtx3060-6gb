# Qwen4-35B-A3B on an RTX 3060 Laptop (6 GB VRAM) — 0 to 1

Run a 35-billion-parameter model locally at **~75 tok/s decode** on a gaming laptop with only 6 GB of VRAM,
with a 128K context, an on/off button in the Ubuntu top bar, and the option to use it inside Claude Code.

[Bahasa Indonesia](README.id.md)

| | |
|---|---|
| Laptop | Lenovo Legion, RTX 3060 Laptop **6 GB** (80 W), Ryzen 7 5800H (8c/16t), 27 GB usable RAM |
| OS | Ubuntu 26.04, kernel 7.0, NVIDIA driver 580, GNOME 50 |
| Engine | [PolyStrata](https://github.com/simplexai-labs/PolyStrata) `strata-poly` (CUDA), release 0.1.66 |
| Model | `Qwen4-35B-A3B-Uncensored-AD-IQ2_XS` GGUF (2 files, 24.2 GB total) from [AtomicChat](https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF) |
| Result | 70 tok/s out of the box, **~77 tok/s tuned**, 78 tok/s even at 60K tokens of context |

## Why this works on 6 GB

Qwen4-35B-A3B is a *Mixture-of-Experts* model: 35B parameters in total, but only ~3B are used per token.
The model is split into 10,496 small "experts". PolyStrata keeps the most-used experts in VRAM
(on this card: **3,127 of 10,496, about 30%**) and computes the rest on the CPU from RAM.
A small built-in "draft" block guesses several tokens ahead, and the big model checks them in one pass.

Two things follow from that, and they explain almost every speed number you will see:

1. **The CPU matters.** ~70% of the experts run on the CPU, so CPU clock (boost) and thread count change decode speed.
2. **Speed depends on what you ask.** When the drafter guesses right more often, decode is faster.
   Long agent/code sessions (which repeat a lot of the context) reach 80–90 tok/s;
   short chat answers sit around 60–70. Same settings, different workload. This is not a regression.

| Draft tokens accepted | Average decode (326 real requests) |
|---|---|
| 60–70% | 52 tok/s |
| 70–80% | 60 tok/s |
| 80–90% | 72 tok/s |
| 90%+ | 79 tok/s |

---

## Step 0 — What you need

- NVIDIA GPU with **6 GB or more** (RTX 20xx or newer) and a recent driver (`nvidia-smi` must work).
- **24 GB RAM minimum, 32 GB recommended.** The experts that do not fit in VRAM (~7.8 GiB here) are kept in RAM.
- **~25 GB free disk** for the model, preferably on an NVMe SSD.
- Linux (this guide uses Ubuntu). PolyStrata also runs on Windows; the tuning advice is the same.

Check:

```bash
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv
free -g
```

## Step 1 — Install PolyStrata

```bash
cd ~
git clone https://github.com/simplexai-labs/PolyStrata.git
cd PolyStrata
./setup.sh --help        # look at the options first
```

`setup.sh` downloads the prebuilt CUDA engine, creates a Python venv in `terminal/.venv`, and writes a config
file per model in `terminal/` (`strata-<model>.json`). Model files are stored in `~/PolyStrata-data`.

## Step 2 — Download the model

The model is two GGUF files (shard 1: trunk + built-in MTP drafter; shard 2: the PLE n-gram table).
Put them on a fast disk. Here they live on a separate partition mounted at `/run/media/$USER/Shared`.

```bash
cd /run/media/$USER/Shared     # or any folder with 25 GB free
BASE=https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF/resolve/main
for i in 1 2; do
  curl -L -C - --retry 5 --retry-delay 10 \
    -o Qwen4-35B-A3B-Uncensored-AD-IQ2_XS-0000$i-of-00002.gguf \
    "$BASE/Qwen4-35B-A3B-Uncensored-AD-IQ2_XS-0000$i-of-00002.gguf"
done
```

`-C -` resumes an interrupted download, so just run it again if it stops.

> Prefer the official (censored) weights? `./setup.sh --family qwen4 --model UD-IQ2_XS` downloads
> Unsloth's `UD-IQ2_XS` with checksums, and everything below applies the same way.

## Step 3 — Let setup build the config

```bash
cd ~/PolyStrata
./setup.sh --family qwen4 \
  --custom-gguf /run/media/$USER/Shared/Qwen4-35B-A3B-Uncensored-AD-IQ2_XS-00001-of-00002.gguf \
  --context 131072
```

Answer the questions (Enter = recommended). When it is done you have:

- `terminal/strata-qwen4-qwen4-35b-a3b-uncensored-ad-iq2_xs.json` — the config (engine flags, sampling, port)
- `terminal/run-qwen4-qwen4-35b-a3b-uncensored-ad-iq2_xs.sh` — starts the server on `http://127.0.0.1:8080`

Start it once to check it works:

```bash
terminal/run-qwen4-qwen4-35b-a3b-uncensored-ad-iq2_xs.sh
# in another terminal:
curl -s http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"x","messages":[{"role":"user","content":"Say hi"}],"max_tokens":32}'
```

Look at the start of the log (`terminal/strata-*.log`). The important line is:

```
loaded in 9.7 s; 3127 of 10496 routed experts in VRAM (2.8 GiB), 11 CPU threads
```

## Step 4 — Tune the config for a 6 GB card

Open the `.json` config and make the `"args"` list look like this
(full example: [`config/strata-qwen4-qwen4-35b-a3b-uncensored-ad-iq2_xs.json`](config/strata-qwen4-qwen4-35b-a3b-uncensored-ad-iq2_xs.json);
replace `/home/YOU` and `/run/media/YOU` with your paths):

```json
"args": [
  "--model", "/run/media/YOU/Shared/Qwen4-35B-A3B-Uncensored-AD-IQ2_XS-00001-of-00002.gguf",
  "--max-context", "131072",
  "--expert-profile", "/home/YOU/PolyStrata-data/packs/qwen4-qwen4-35b-a3b-uncensored-ad-iq2_xs/expert-profile.txt",
  "--conversation-cache-mib", "auto",
  "--kv", "q8_0",
  "--lock-experts",
  "--tail-skip", "4",
  "--defer-rank", "4",
  "--vram-reserve-mib", "256",
  "--threads", "8"
]
```

What each flag does:

| Flag | Why |
|---|---|
| `--kv q8_0` | Attention cache at 8 bits: half the VRAM of fp16, so more experts fit. |
| `--lock-experts` | Keeps the experts that are not in VRAM in locked RAM, so they are never re-read from disk. |
| `--expert-profile` | Which experts are used most; setup creates it. Decides what goes into VRAM. |
| `--vram-reserve-mib 256` | Minimum free VRAM margin (256 is the floor). Every MiB less reserve = more experts. If long chats crash with `cudaGraphInstantiate: out of memory`, raise it to 512. |
| `--tail-skip 4` | Skips low-ranked CPU experts. Faster, but **changes answers slightly**. Remove it if you need exact/reproducible output. |
| `--defer-rank 4` | Lets low-ranked CPU experts overlap with the next layer. Can affect strict JSON/tool formatting on low VRAM. |
| `--threads 8` | One thread per physical core. The default (70% of logical CPUs = 11 here) was slower. |

Restart the server after editing.

## Step 5 — Let the CPU boost

Because ~70% of the experts run on the CPU, CPU boost is the single biggest gain after setup
(**~70 → ~77 tok/s** in the tests below).

- **Simple way:** on AC power, pick **Performance** in the Ubuntu power menu (top right) while you use the model.
- **This laptop's way:** a custom script ([`power/power-profile-freq-cap.sh`](power/power-profile-freq-cap.sh))
  caps the CPU per power profile for battery life, and was changed so that **AC + Balanced keeps boost on**
  (battery profiles stay capped). It is specific to Ryzen + `amd-pstate-epp` + `power-profiles-daemon`; read it before using it.

Check whether boost is on:

```bash
cat /sys/devices/system/cpu/cpufreq/boost                      # 1 = on
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq      # e.g. 4465261 = 4.46 GHz
```

## Step 6 — Run it as a service with an on/off button (optional)

1. **systemd user service** — copy [`systemd/qwen4.service`](systemd/qwen4.service) to `~/.config/systemd/user/`,
   fix the paths, then `systemctl --user daemon-reload`. It listens on **127.0.0.1 only**.
2. **Toggle script** — copy [`bin/qwen4-toggle`](bin/qwen4-toggle) to `~/.local/bin/`, set `MODEL` and `DISK`
   at the top. It also mounts the model partition if it is not mounted after a reboot.
3. **GNOME top-bar button** — copy [`gnome-extension/qwen4@local`](gnome-extension/qwen4@local) to
   `~/.local/share/gnome-shell/extensions/`, log out and in, then
   `gnome-extensions enable qwen4@local`. You get a "Q4 ON/OFF" button next to the clock and a Quick Settings toggle.
   (Written for GNOME Shell 50; change `shell-version` in `metadata.json` for other versions.)

## Step 7 — Use it in Claude Code (optional)

PolyStrata speaks the Anthropic API (`/v1/messages`), so Claude Code can use it directly.

1. Add `"anthropic_thinking": "on_request"` to the model's `.json` config.
2. Copy [`bin/claude-local`](bin/claude-local) to `~/.local/bin/`.
3. Run `claude-local` instead of `claude`. It starts the server if needed and routes every model tier to it.
   Plain `claude` stays on your normal account.

Expect ~20 s before the first answer of a session (Claude Code sends a ~23K-token system prompt), then quick turns.
A 2-bit 35B model is far weaker than Claude at long multi-step tool use; it is good for simple edits and questions.

## Step 8 — Measure on your own machine

[`bench/bench.py`](bench/bench.py) starts a throwaway server on port 8199 with a copy of your config,
sends the same prompts at temperature 0, and prints decode speed and draft acceptance. Your config is not modified.

```bash
python3 bench/bench.py A_current ""                         # baseline
python3 bench/bench.py B_threads8 "--threads 8"             # add a flag
python3 bench/bench.py C_basinkv "--basinkv" "--kv"         # swap --kv q8_0 for --basinkv
CODE_CHARS=240000 SHORT=0 python3 bench/bench.py L_long ""  # ~60K-token context
```

Stop your normal server first (`qwen4-toggle`) so both do not fight for VRAM.
Run each setup twice: ±2 tok/s is noise.

---

## Results (this laptop, 2026-12-13, temperature 0)

3 short chats + 1 coding-agent prompt with ~14K tokens of context:

| Setup | Decode | Drafts accepted |
|---|---|---|
| Setup defaults + `--kv q8_0 --lock-experts --tail-skip 4 --defer-rank 4 --vram-reserve-mib 256` (2 runs) | 69.7 / 70.4 | 78–82% |
| + `--basinkv` `--threads 8` `--vram-pool` | 69.6 | 82% |
| + `--vram-pool` | 70.0 | 80% |
| + `--threads 6` | 72.1 | 83% |
| + `--threads 8` (2 runs) | 73.2 / 71.1 | 79–80% |
| **+ `--threads 8` + CPU boost** | **76.8** | 82% |

Long context (~59K tokens), threads 8 + boost:

| Setup | Decode | Drafts accepted |
|---|---|---|
| `--kv q8_0` (recommended) | **78.0** | 80% |
| `--basinkv` | 76.5 | 83% |

### Tried, did not help here

- **`--basinkv`** — no gain at 14K or 60K. This model keeps an attention cache in only 11 layers, so with
  `q8_0` it is already small; BasinKV just used ~50 experts' worth of VRAM. (The PolyStrata docs show big gains for it
  with fp16 KV at 64K–128K.)
- **`--vram-pool`** — no measurable difference.
- **DFlash2 external drafter** (`--draft-model`) — costs 542 MiB VRAM (~400 fewer experts) and dropped draft acceptance
  from ~80% to 56%. The built-in MTP drafter is better on cards where experts spill to the CPU.
- **GPU power mode** — Legion Quiet and Performance both gave the GPU its full 80 W and the same speed;
  the gain from "Performance" comes from CPU boost, not from the GPU.

## Troubleshooting

| Problem | Fix |
|---|---|
| Server does not start after a reboot | The model partition is not mounted. `udisksctl mount -b /dev/<partition>` (`lsblk` shows which). `qwen4-toggle` does this for you. |
| Slower than yesterday | Compare the same kind of prompt. Check `drafts accepted X of Y` in the log: lower acceptance = lower speed. Check CPU boost (Step 5) and that the laptop is on AC. |
| `cudaGraphInstantiate: out of memory` in long chats | `--vram-reserve-mib 512`. |
| A monitor is plugged into the NVIDIA GPU | It takes VRAM away from the experts. Use the laptop screen / iGPU output if you can. |
| Very slow first answer | Normal: the first prompt is read from scratch (~1,000 tok/s prefill). Later turns reuse the cache. |

## Files in this repo

```
config/strata-qwen4-...-iq2_xs.json   full working config (paths as /home/YOU)
systemd/qwen4.service                 systemd --user unit, 127.0.0.1 only
bin/qwen4-toggle                      start/stop + auto-mount the model disk
bin/claude-local                      Claude Code against the local server
gnome-extension/qwen4@local/          top-bar ON/OFF button (GNOME 50)
power/power-profile-freq-cap.sh       per-profile CPU caps, boost on AC+Balanced (Ryzen, optional)
bench/bench.py                        A/B decode benchmark
```

## Credits

- [PolyStrata](https://github.com/simplexai-labs/PolyStrata) — the engine that makes MoE on small VRAM practical.
  Its `docs/` folder (especially `docs/models/qwen4.md`, `BACKENDS.md`, `BASINKV.md`) is where every flag here comes from.
- Model weights: [AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF](https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF),
  based on Qwen4-35B-A3B.
