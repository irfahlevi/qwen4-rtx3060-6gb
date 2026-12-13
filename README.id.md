# Qwen4-35B-A3B di RTX 3060 Laptop (VRAM 6 GB) — dari 0 sampai jalan

Menjalankan model 35 miliar parameter secara lokal dengan **decode ~75 tok/s** di laptop gaming yang VRAM-nya cuma 6 GB,
dengan konteks 128K, tombol on/off di top bar Ubuntu, dan bisa dipakai di dalam Claude Code.

[English](README.md) — versi Inggris berisi detail yang sama; file konfigurasi dan skrip ada di folder repo ini.

| | |
|---|---|
| Laptop | Lenovo Legion, RTX 3060 Laptop **6 GB** (80 W), Ryzen 7 5800H (8 core/16 thread), RAM terpakai 27 GB |
| OS | Ubuntu 26.04, kernel 7.0, driver NVIDIA 580, GNOME 50 |
| Engine | [PolyStrata](https://github.com/simplexai-labs/PolyStrata) `strata-poly` (CUDA), rilis 0.1.66 |
| Model | `Qwen4-35B-A3B-Uncensored-AD-IQ2_XS` GGUF (2 file, total 24,2 GB) dari [AtomicChat](https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF) |
| Hasil | 70 tok/s bawaan, **~77 tok/s setelah tuning**, 78 tok/s bahkan di konteks 60K token |

## Kenapa bisa jalan di 6 GB

Qwen4-35B-A3B adalah model *Mixture-of-Experts*: total 35B parameter, tapi per token hanya ~3B yang dipakai.
Modelnya terbagi jadi 10.496 "expert" kecil. PolyStrata menaruh expert yang paling sering dipakai di VRAM
(di kartu ini: **3.127 dari 10.496, sekitar 30%**) dan sisanya dihitung CPU dari RAM.
Ada blok "draft" bawaan yang menebak beberapa token ke depan, lalu model besar mengecek tebakan itu sekaligus.

Dua akibatnya, dan ini menjelaskan hampir semua angka kecepatan yang akan kamu lihat:

1. **CPU berpengaruh.** ~70% expert jalan di CPU, jadi clock CPU (boost) dan jumlah thread mengubah kecepatan decode.
2. **Kecepatan tergantung apa yang kamu tanyakan.** Kalau tebakan drafter lebih sering benar, decode lebih cepat.
   Sesi agent/kode yang panjang (banyak mengulang isi konteks) bisa 80–90 tok/s;
   jawaban chat pendek sekitar 60–70. Setting sama, beban kerja beda. Ini bukan penurunan performa.

| Token draft yang diterima | Rata-rata decode (326 request asli) |
|---|---|
| 60–70% | 52 tok/s |
| 70–80% | 60 tok/s |
| 80–90% | 72 tok/s |
| 90%+ | 79 tok/s |

---

## Langkah 0 — Yang dibutuhkan

- GPU NVIDIA **6 GB ke atas** (RTX 20xx atau lebih baru) dan driver terbaru (`nvidia-smi` harus jalan).
- **RAM minimal 24 GB, disarankan 32 GB.** Expert yang tidak muat di VRAM (~7,8 GiB di sini) disimpan di RAM.
- **Disk kosong ~25 GB** untuk model, sebaiknya SSD NVMe.
- Linux (panduan ini pakai Ubuntu). PolyStrata juga jalan di Windows; saran tuning-nya sama.

Cek:

```bash
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv
free -g
```

## Langkah 1 — Install PolyStrata

```bash
cd ~
git clone https://github.com/simplexai-labs/PolyStrata.git
cd PolyStrata
./setup.sh --help        # lihat opsinya dulu
```

`setup.sh` mengunduh engine CUDA siap pakai, membuat venv Python di `terminal/.venv`, dan menulis file konfigurasi
per model di `terminal/` (`strata-<model>.json`). File model disimpan di `~/PolyStrata-data`.

## Langkah 2 — Unduh model

Modelnya dua file GGUF (shard 1: model utama + drafter MTP bawaan; shard 2: tabel PLE n-gram).
Taruh di disk yang cepat. Di sini disimpan di partisi terpisah yang di-mount di `/run/media/$USER/Shared`.

```bash
cd /run/media/$USER/Shared     # atau folder mana saja yang punya 25 GB kosong
BASE=https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF/resolve/main
for i in 1 2; do
  curl -L -C - --retry 5 --retry-delay 10 \
    -o Qwen4-35B-A3B-Uncensored-AD-IQ2_XS-0000$i-of-00002.gguf \
    "$BASE/Qwen4-35B-A3B-Uncensored-AD-IQ2_XS-0000$i-of-00002.gguf"
done
```

`-C -` melanjutkan unduhan yang terputus, jadi tinggal jalankan lagi kalau berhenti.

> Mau bobot resmi (yang tidak uncensored)? `./setup.sh --family qwen4 --model UD-IQ2_XS` mengunduh
> `UD-IQ2_XS` dari Unsloth lengkap dengan checksum, dan semua langkah di bawah tetap sama.

## Langkah 3 — Biarkan setup membuat konfigurasi

```bash
cd ~/PolyStrata
./setup.sh --family qwen4 \
  --custom-gguf /run/media/$USER/Shared/Qwen4-35B-A3B-Uncensored-AD-IQ2_XS-00001-of-00002.gguf \
  --context 131072
```

Jawab pertanyaannya (Enter = pilihan yang disarankan). Setelah selesai kamu punya:

- `terminal/strata-qwen4-qwen4-35b-a3b-uncensored-ad-iq2_xs.json` — konfigurasi (flag engine, sampling, port)
- `terminal/run-qwen4-qwen4-35b-a3b-uncensored-ad-iq2_xs.sh` — menjalankan server di `http://127.0.0.1:8080`

Jalankan sekali untuk mengecek:

```bash
terminal/run-qwen4-qwen4-35b-a3b-uncensored-ad-iq2_xs.sh
# di terminal lain:
curl -s http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"x","messages":[{"role":"user","content":"Say hi"}],"max_tokens":32}'
```

Lihat awal log (`terminal/strata-*.log`). Baris yang penting:

```
loaded in 9.7 s; 3127 of 10496 routed experts in VRAM (2.8 GiB), 11 CPU threads
```

## Langkah 4 — Tuning konfigurasi untuk kartu 6 GB

Buka file `.json` dan ubah daftar `"args"` jadi seperti ini
(contoh lengkap: [`config/strata-qwen4-qwen4-35b-a3b-uncensored-ad-iq2_xs.json`](config/strata-qwen4-qwen4-35b-a3b-uncensored-ad-iq2_xs.json);
ganti `/home/YOU` dan `/run/media/YOU` dengan path kamu):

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

Fungsi tiap flag:

| Flag | Kenapa |
|---|---|
| `--kv q8_0` | Cache atensi 8-bit: separuh VRAM dibanding fp16, jadi lebih banyak expert yang muat. |
| `--lock-experts` | Expert yang tidak di VRAM dikunci di RAM, jadi tidak pernah dibaca ulang dari disk. |
| `--expert-profile` | Daftar expert yang paling sering dipakai; dibuat oleh setup. Menentukan apa yang masuk VRAM. |
| `--vram-reserve-mib 256` | Sisa VRAM minimum (256 adalah batas bawah). Makin kecil cadangan = makin banyak expert. Kalau chat panjang crash dengan `cudaGraphInstantiate: out of memory`, naikkan ke 512. |
| `--tail-skip 4` | Melewati expert CPU yang peringkatnya rendah. Lebih cepat, tapi **jawaban sedikit berubah**. Hapus kalau butuh output persis/bisa diulang. |
| `--defer-rank 4` | Expert CPU peringkat rendah dikerjakan bersamaan dengan layer berikutnya. Bisa memengaruhi format JSON/tool yang ketat di VRAM kecil. |
| `--threads 8` | Satu thread per core fisik. Bawaannya (70% CPU logis = 11 di sini) lebih lambat. |

Restart server setelah mengedit.

## Langkah 5 — Nyalakan boost CPU

Karena ~70% expert jalan di CPU, boost CPU adalah peningkatan terbesar setelah setup
(**~70 → ~77 tok/s** di tes bawah).

- **Cara gampang:** saat dicolok listrik, pilih **Performance** di menu power Ubuntu (kanan atas) selama memakai model.
- **Cara di laptop ini:** skrip khusus ([`power/power-profile-freq-cap.sh`](power/power-profile-freq-cap.sh))
  membatasi CPU per profil power demi baterai, dan diubah supaya **AC + Balanced tetap boost**
  (profil baterai tetap dibatasi). Skrip ini khusus Ryzen + `amd-pstate-epp` + `power-profiles-daemon`; baca dulu sebelum dipakai.

Cek apakah boost menyala:

```bash
cat /sys/devices/system/cpu/cpufreq/boost                      # 1 = nyala
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq      # mis. 4465261 = 4,46 GHz
```

## Langkah 6 — Jalankan sebagai service dengan tombol on/off (opsional)

1. **Service systemd user** — salin [`systemd/qwen4.service`](systemd/qwen4.service) ke `~/.config/systemd/user/`,
   sesuaikan path, lalu `systemctl --user daemon-reload`. Hanya mendengarkan di **127.0.0.1**.
2. **Skrip toggle** — salin [`bin/qwen4-toggle`](bin/qwen4-toggle) ke `~/.local/bin/`, isi `MODEL` dan `DISK`
   di bagian atas. Skrip ini juga me-mount partisi model kalau belum ter-mount setelah reboot.
3. **Tombol di top bar GNOME** — salin [`gnome-extension/qwen4@local`](gnome-extension/qwen4@local) ke
   `~/.local/share/gnome-shell/extensions/`, logout lalu login, lalu
   `gnome-extensions enable qwen4@local`. Muncul tombol "Q4 ON/OFF" di sebelah jam dan toggle di Quick Settings.
   (Dibuat untuk GNOME Shell 50; ubah `shell-version` di `metadata.json` untuk versi lain.)

## Langkah 7 — Pakai di Claude Code (opsional)

PolyStrata mendukung API Anthropic (`/v1/messages`), jadi Claude Code bisa langsung memakainya.

1. Tambahkan `"anthropic_thinking": "on_request"` ke file `.json` model.
2. Salin [`bin/claude-local`](bin/claude-local) ke `~/.local/bin/`.
3. Jalankan `claude-local`, bukan `claude`. Skrip ini menyalakan server kalau perlu dan mengarahkan semua model ke situ.
   `claude` biasa tetap memakai akun normal kamu.

Jawaban pertama tiap sesi butuh ~20 detik (Claude Code mengirim system prompt ~23K token), setelah itu cepat.
Model 35B 2-bit jauh lebih lemah dari Claude untuk tugas tool bertahap yang panjang; cocok untuk edit sederhana dan tanya-jawab.

## Langkah 8 — Ukur di mesin kamu sendiri

[`bench/bench.py`](bench/bench.py) menyalakan server sementara di port 8199 dengan salinan konfigurasi kamu,
mengirim prompt yang sama dengan temperature 0, lalu menampilkan kecepatan decode dan persentase draft yang diterima.
Konfigurasi asli tidak diubah.

```bash
python3 bench/bench.py A_current ""                         # baseline
python3 bench/bench.py B_threads8 "--threads 8"             # tambah flag
python3 bench/bench.py C_basinkv "--basinkv" "--kv"         # ganti --kv q8_0 dengan --basinkv
CODE_CHARS=240000 SHORT=0 python3 bench/bench.py L_long ""  # konteks ~60K token
```

Matikan server normal dulu (`qwen4-toggle`) supaya tidak berebut VRAM.
Jalankan tiap setup dua kali: selisih ±2 tok/s itu noise.

---

## Hasil (laptop ini, 13-12-2026, temperature 0)

3 chat pendek + 1 prompt agent coding dengan konteks ~14K token:

| Setup | Decode | Draft diterima |
|---|---|---|
| Bawaan setup + `--kv q8_0 --lock-experts --tail-skip 4 --defer-rank 4 --vram-reserve-mib 256` (2 kali) | 69,7 / 70,4 | 78–82% |
| + `--basinkv` `--threads 8` `--vram-pool` | 69,6 | 82% |
| + `--vram-pool` | 70,0 | 80% |
| + `--threads 6` | 72,1 | 83% |
| + `--threads 8` (2 kali) | 73,2 / 71,1 | 79–80% |
| **+ `--threads 8` + boost CPU** | **76,8** | 82% |

Konteks panjang (~59K token), threads 8 + boost:

| Setup | Decode | Draft diterima |
|---|---|---|
| `--kv q8_0` (disarankan) | **78,0** | 80% |
| `--basinkv` | 76,5 | 83% |

### Sudah dicoba, tidak membantu di sini

- **`--basinkv`** — tidak ada peningkatan di 14K maupun 60K. Model ini hanya punya cache atensi di 11 layer, jadi dengan
  `q8_0` sudah kecil; BasinKV malah memakan VRAM setara ~50 expert. (Dokumentasi PolyStrata menunjukkan peningkatan besar
  dengan KV fp16 di 64K–128K.)
- **`--vram-pool`** — tidak ada beda yang terukur.
- **Drafter eksternal DFlash2** (`--draft-model`) — memakan 542 MiB VRAM (~400 expert lebih sedikit) dan menurunkan
  draft yang diterima dari ~80% ke 56%. Drafter MTP bawaan lebih baik di kartu yang expert-nya tumpah ke CPU.
- **Mode power GPU** — Legion Quiet dan Performance sama-sama memberi GPU 80 W penuh dan kecepatan sama;
  peningkatan dari "Performance" datang dari boost CPU, bukan dari GPU.

## Troubleshooting

| Masalah | Solusi |
|---|---|
| Server tidak mau jalan setelah reboot | Partisi model belum ter-mount. `udisksctl mount -b /dev/<partisi>` (`lsblk` menunjukkan yang mana). `qwen4-toggle` melakukannya otomatis. |
| Lebih lambat dari kemarin | Bandingkan jenis prompt yang sama. Cek `drafts accepted X of Y` di log: penerimaan lebih rendah = lebih lambat. Cek boost CPU (Langkah 5) dan laptop dicolok listrik. |
| `cudaGraphInstantiate: out of memory` di chat panjang | `--vram-reserve-mib 512`. |
| Monitor dicolok ke GPU NVIDIA | Memakan VRAM yang seharusnya untuk expert. Pakai layar laptop / output iGPU kalau bisa. |
| Jawaban pertama sangat lambat | Normal: prompt pertama dibaca dari nol (prefill ~1.000 tok/s). Giliran berikutnya memakai cache. |

## Kredit

- [PolyStrata](https://github.com/simplexai-labs/PolyStrata) — engine yang membuat model MoE praktis di VRAM kecil.
  Semua flag di sini berasal dari folder `docs/`-nya (terutama `docs/models/qwen4.md`, `BACKENDS.md`, `BASINKV.md`).
- Bobot model: [AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF](https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF),
  berbasis Qwen4-35B-A3B.
