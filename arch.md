# Arch Linux install plan

Native install of the stack in [README.md](README.md) on this machine.

This file is the install plan. Run the steps in order. Commands that change the system need `sudo`.

## This machine

Checked 2026-12-31.

| Item | Current state |
| --- | --- |
| Host | `r7`, Arch Linux, kernel `7.3.11-arch1-2` |
| CPU | AMD Ryzen 7 PRO 8845HS, 8 cores / 16 threads |
| GPU | Radeon 780M (`HawkPoint1`, `gfx1103`) |
| RAM | 29 GiB visible, no swap |
| Disk | 466 GB NVMe, ext4 on `/`, about 431 GB free |
| Firmware | `linux-firmware`, `linux-firmware-amdgpu`, `amd-ucode` |
| Boot | systemd-boot, `/boot/loader/entries/arch.conf` |
| GPU memory | BIOS UMA 2 GiB, GTT about 14.6 GiB (`ttm.pages_limit=3820731`) |
| User | `bmidgley` in `wheel`, not in `video` or `render` |
| Locale | `LANG=en_US.UTF-8`, locale not generated |
| Present | `base`, `git`, `openssh`, `sudo` |
| Missing | Mesa, Vulkan, compilers, Python, uv, Node, a browser |

Qwen4 SHI4 needs about 23 GiB resident. Default GTT is half of RAM, so the GPU cannot map the model until GTT is raised.

## Layout

All clones, compiles, Python environments, and model files live in this repo under `build/`. That directory is gitignored.

```
ryzen32gb/
  README.md
  arch.md
  .gitignore
  systemd/                        # boot units for Qwen4 and Open WebUI
    qwen4.service
    open-webui.service
    wait-for-qwen4.sh
    install-boot-services.sh
  build/                          # gitignored
    shifter-780m/                 # clone, make, uv venv, models
    open-webui/                   # Python 3.12 venv
```

Pi and Hermes install as user tools (`npm` global prefix under the home directory, and `~/.hermes`). Their runtime state stays in the home directory.

Create the build directory:

```sh
mkdir -p /home/bmidgley/ryzen32gb/build
```

## Order

1. Host prep: locale, groups, packages, GTT, zram
2. Mesa RADV / Vulkan on the 780M
3. Build shifter-780m in `build/shifter-780m`
4. Download Qwen4 SHI4 weights and the engram table
5. Start the OpenAI-compatible server on `127.0.0.1:8000`
6. Open WebUI against that `/v1` endpoint
7. Pi against that `/v1` endpoint
8. Hermes against that `/v1` endpoint
9. Install systemd units so Qwen4 and Open WebUI start on boot
10. Daily start
11. Optional: publish Open WebUI through the existing Cloudflare Tunnel

Keep ROCm, HIP, CUDA, and AMDVLK off this machine. The GPU path is Mesa RADV.

## 1. Host prep

### Locale

`/etc/locale.gen` still has `en_US.UTF-8` commented out.

```sh
sudo sed -i 's/^#en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
sudo locale-gen
echo 'LANG=en_US.UTF-8' | sudo tee /etc/locale.conf
```

Log out and back in after this.

### Groups

```sh
sudo usermod -aG video,render bmidgley
```

Log out and back in so Vulkan can open `/dev/dri/renderD128`.

### Packages

Sync the system, then install the host toolchain and GPU stack. Mesa 26.2 or newer is required for the fast RADV attention path. The current Arch package is Mesa 26.3.3. `libdrm` 2.4.132 or newer is required; Arch currently ships 2.4.134. Vulkan headers 1.4.363 or newer are required for `GL_EXT_integer_dot_product`; Arch currently ships 1.4.370.

```sh
sudo pacman -Syu
sudo pacman -S --needed \
  base-devel gcc make cmake pkgconf \
  mesa vulkan-radeon vulkan-icd-loader vulkan-tools vulkan-headers \
  shaderc libdrm \
  python uv \
  nodejs npm \
  ffmpeg \
  libatomic \
  ripgrep fd tmux \
  zram-generator \
  firefox
```

`shaderc` provides `glslc`. `uv` manages Python for shifter-780m and Open WebUI. Open WebUI needs Python 3.11 or 3.12; Arch `python` is 3.14, so the Open WebUI venv asks `uv` for 3.12.

Confirm the compiler and shader tools:

```sh
g++ --version
glslc --version
python --version
uv --version
node --version
```

### Raise GTT

Qwen4 SHI4 is about 22.9 GiB resident. This machine currently exposes about 14.6 GiB of GTT. Raise GTT to 24 GiB and leave the rest of RAM for the OS, the server process, and the clients.

24 GiB in 4 KiB pages is `24 * 262144 = 6291456`.

Edit `/boot/loader/entries/arch.conf` so the `options` line is:

```
options root=PARTUUID=761ab4ea-5248-43a2-ac91-c84c2c94c82d rw ttm.pages_limit=6291456
```

Keep BIOS UMA at the current 2 GiB. GTT is the pool that has to grow.

Also set the same limit for the `ttm` module, then rebuild the initramfs and reboot:

```sh
echo 'options ttm pages_limit=6291456' | sudo tee /etc/modprobe.d/ttm-gtt.conf
sudo mkinitcpio -P
sudo reboot
```

After reboot:

```sh
cat /sys/module/ttm/parameters/pages_limit
cat /sys/class/drm/card1/device/mem_info_gtt_total
cat /sys/class/drm/card1/device/mem_info_vram_total
```

Expect `pages_limit` `6291456` and GTT total near 24 GiB. VRAM total stays at the BIOS UMA size.

GTT pages are pinned. Leave several GiB of RAM for the OS. If the machine freezes under load, lower the page count rather than raising it.

### zram

This install currently has no swap. Add compressed RAM swap for the leftover OS pages:

```sh
printf '%s\n' '[zram0]' 'zram-size = ram / 2' 'compression-algorithm = zstd' | sudo tee /etc/systemd/zram-generator.conf
sudo systemctl daemon-reload
sudo systemctl start systemd-zram-setup@zram0.service
swapon --show
```

## 2. Mesa RADV / Vulkan and 780M acceleration

Force the RADV ICD. AMDVLK is slower on this engine and can shadow `libdrm`.

```sh
ls /usr/share/vulkan/icd.d/
vulkaninfo --summary
```

Expect `radeon_icd.json` and a device named for the 780M / RADV. `driverName` should be `radv`. `apiVersion` should be 1.4 or newer.

If more than one ICD is present:

```sh
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/radeon_icd.json
```

Put that export in the shell profile used to start the server.

Confirm the render node:

```sh
ls -l /dev/dri
id
```

`bmidgley` should list `video` and `render`.

Mesa version:

```sh
pacman -Q mesa vulkan-radeon libdrm vulkan-headers
```

## 3. Build shifter-780m

Clone into the repo build directory and compile there.

```sh
cd /home/bmidgley/ryzen32gb/build
git clone https://github.com/busterwood/shifter-780m.git
cd shifter-780m
make -j"$(nproc)"
uv sync
```

`make` writes `build/engine` and SPIR-V shaders inside the clone. `uv sync` creates `.venv` and installs `huggingface-hub`, which provides the `hf` downloader.

Smoke-check the binary and the GPU:

```sh
ls -l build/engine
.venv/bin/python -c 'import huggingface_hub, tokenizers, jinja2, numpy; print("venv ok")'
```

Optional device test from the clone:

```sh
make test-device
```

## 4. Download Qwen4

Stay in `/home/bmidgley/ryzen32gb/build/shifter-780m`. The SHI4 checkpoint is the model named in this repo. The engram table lives on NVMe and is read with small random I/O, so keep it on this local ext4 filesystem.

Need about 43 GB free: 20.1 GiB SHI4, 21.8 GB engram, optional 899 MB vision projector.

```sh
cd /home/bmidgley/ryzen32gb/build/shifter-780m

.venv/bin/hf download chrisjaustin/Qwen4-35B-A3B-SHI4-GGUF \
  Qwen4-35B-A3B-SHI4.gguf --local-dir models/qwen4

.venv/bin/hf download unsloth/Qwen4-35B-A3B-GGUF \
  engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file --local-dir models/qwen4
mv models/qwen4/engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file models/qwen4/
```

Vision is optional. It adds about 889 MB resident. Skip it on the first bring-up:

```sh
# optional, after text chat works
.venv/bin/hf download unsloth/Qwen4-35B-A3B-GGUF \
  mmproj-F16.gguf --local-dir models/qwen4
```

Confirm files:

```sh
ls -lh models/qwen4/
```

Expect `Qwen4-35B-A3B-SHI4.gguf` and `Qwen4-35B-A3B-engram-Q8_0.gguf_file`.

## 5. Qwen4 inference server

Start the server from the clone. Bind loopback only. Cap context at 65536 so Hermes has its 64k minimum without advertising the 200k default. Use Q8 KV to keep the cache inside the leftover GTT. Pass `--mmproj none` until vision is downloaded and memory is proven.

```sh
cd /home/bmidgley/ryzen32gb/build/shifter-780m
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/radeon_icd.json
export ENGINE_KV_Q8=1
./scripts/serve-qwen4.sh --capacity 65536 --kv-budget 65536 --mmproj none
```

The launcher serves `http://127.0.0.1:8000/v1`. Cold load from NVMe takes about 40 seconds.

In a second terminal:

```sh
curl -s http://127.0.0.1:8000/v1/models
curl -s http://127.0.0.1:8000/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "messages": [{"role": "user", "content": "Reply with the single word ready."}],
    "enable_thinking": false,
    "max_tokens": 16,
    "temperature": 0
  }'
```

The model id for clients is `qwen4-35b-a3b-shi4`.

Leave this server running for the first bring-up. Open WebUI, Pi, and Hermes all use the same `/v1` URL. After the clients work, install the boot services in step 9 so this process is no longer started by hand.

If the machine is tight on RAM after the model loads, stop extra clients and keep `--capacity 65536`. Do not raise context until `free -h` still shows spare memory after a long chat.

## 6. Open WebUI

Open WebUI is the browser client. Put its venv in the repo build directory. Keep chat data in the home directory so a rebuild does not wipe history.

```sh
mkdir -p /home/bmidgley/ryzen32gb/build/open-webui
cd /home/bmidgley/ryzen32gb/build/open-webui
uv venv --python 3.12
uv pip install open-webui
```

`uv` downloads CPython 3.12 if it is not already present.

Start it:

```sh
cd /home/bmidgley/ryzen32gb/build/open-webui
DATA_DIR="$HOME/.local/share/open-webui" \
  .venv/bin/open-webui serve --host 127.0.0.1 --port 8080
```

Open `http://127.0.0.1:8080`, create the local admin account, then:

1. Settings, Connections, add an OpenAI-compatible connection
2. URL `http://127.0.0.1:8000/v1`
3. API key empty, or any placeholder if the form requires one
4. Save and select `qwen4-35b-a3b-shi4`

The Qwen4 server must already be listening on port 8000. After the first chat works, install the boot services in step 9.

## 7. Pi

Pi is the terminal coding harness. Install the official npm package. The AUR package named `pi` collides with `/usr/bin/pi` from `cln`.

```sh
mkdir -p "$HOME/.local"
npm install -g --ignore-scripts --prefix "$HOME/.local" @earendil-works/pi-coding-agent
```

Add `$HOME/.local/bin` to `PATH` if it is not already there.

Point Pi at the local server. Create `~/.pi/agent/models.json`:

```json
{
  "$schema": "https://pi.dev/schemas/models.schema.json",
  "providers": {
    "shifter": {
      "baseUrl": "http://127.0.0.1:8000/v1",
      "api": "openai-completions",
      "apiKey": "local",
      "models": [
        {
          "id": "qwen4-35b-a3b-shi4",
          "name": "Qwen4 35B A3B SHI4",
          "reasoning": true,
          "input": ["text"],
          "contextWindow": 65536,
          "maxTokens": 8192
        }
      ]
    }
  }
}
```

Then:

```sh
cd /home/bmidgley/ryzen32gb
pi
```

Inside Pi, run `/model` and select `qwen4-35b-a3b-shi4`. Use Pi for repo edits on this machine.

Optional packages already listed above: `ripgrep`, `fd`, and `tmux`.

## 8. Hermes

Hermes is the personal agent: memory, skills, schedules, and chat gateways. Install the CLI, then point it at the same Qwen4 server.

```sh
curl -fsSL https://hermesagent.com/install.sh | bash
source ~/.bashrc
```

Configure the custom endpoint:

```sh
hermes model
```

Choose **Custom endpoint (self-hosted / VLLM / etc.)**:

| Field | Value |
| --- | --- |
| Base URL | `http://127.0.0.1:8000/v1` |
| API key | leave empty, or `local` |
| Model name | `qwen4-35b-a3b-shi4` |

Or write `~/.hermes/config.yaml`:

```yaml
model:
  default: qwen4-35b-a3b-shi4
  provider: custom
  base_url: http://127.0.0.1:8000/v1
  context_length: 65536
```

Hermes rejects windows smaller than 64k. The server in step 5 is started with `--capacity 65536` for that reason.

First chat:

```sh
hermes
```

Gateway, cron, and chat apps come after a normal CLI conversation works:

```sh
hermes gateway setup
```

Hermes can later hand coding work to Pi. Get both clients talking to Qwen4 first.

## 9. Boot services

Qwen4 and Open WebUI run as system services. They start at boot, before login, and restart if the process exits on failure. Pi and Hermes stay interactive clients.

These are system units under `/etc/systemd/system`, owned by user `bmidgley`. User lingering is not required.

The unit files live in this repo:

- `systemd/qwen4.service` starts `scripts/serve-qwen4.sh` with RADV, Q8 KV, `--capacity 65536`, `--kv-budget 65536`, and `--mmproj none`
- `systemd/open-webui.service` waits until `http://127.0.0.1:8000/v1/models` answers, then starts Open WebUI on `127.0.0.1:8080` with `ENABLE_PERSISTENT_CONFIG=true` and `ENABLE_SIGNUP=false`
- `systemd/wait-for-qwen4.sh` is that wait loop
- `systemd/install-boot-services.sh` copies the units into `/etc/systemd/system` and enables them

Stop any manual Qwen4 or Open WebUI process first so ports 8000 and 8080 are free. Then install:

```sh
sudo /home/bmidgley/ryzen32gb/systemd/install-boot-services.sh
sudo systemctl start qwen4.service open-webui.service
```

Cold load of Qwen4 still takes about 40 seconds. Open WebUI waits for that.

Check status:

```sh
systemctl status qwen4.service open-webui.service
curl -s http://127.0.0.1:8000/v1/models
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080
```

Useful controls:

```sh
sudo systemctl restart qwen4.service
sudo systemctl restart open-webui.service
sudo systemctl stop open-webui.service qwen4.service
journalctl -u qwen4.service -u open-webui.service -f
```

If a unit file in this repo changes, copy it again and reload:

```sh
sudo /home/bmidgley/ryzen32gb/systemd/install-boot-services.sh
sudo systemctl restart qwen4.service open-webui.service
```

## 10. Daily start

1. Confirm GTT is still about 24 GiB.
2. Confirm the boot services are up:

```sh
systemctl is-active qwen4.service open-webui.service
curl -s http://127.0.0.1:8000/v1/models
```

3. Open `http://127.0.0.1:8080` for browser chat. If the optional Cloudflare route is in place, `https://plan9.dangernaut.com` also works.
4. Use `pi` in a project directory, or `hermes` for the personal agent.

If a service is down:

```sh
sudo systemctl start qwen4.service open-webui.service
```

One Qwen4 server is enough. The three clients share it.

## 11. Optional: external routing

This section is optional. Local chat still uses `http://127.0.0.1:8080`. Cursor Remote can also forward that port. Use the Cloudflare Tunnel when you want a normal HTTPS URL from any browser.

This machine already runs `cloudflared.service`. The tunnel is remotely managed. The original route is SSH only:

```text
r7.dangernaut.com -> ssh://localhost:22
```

Keep Open WebUI on loopback. Do not bind it to `0.0.0.0` and do not open port 8080 on the LAN. `cloudflared` reaches `http://localhost:8080` on the same host.

Signup stays off. Admins can still add users from Admin Panel, Users, Add User.

### Add the public hostname

In the Cloudflare dashboard, open the existing tunnel, then add a published application route. Leave the SSH route in place.

| Field | Value on this machine |
| --- | --- |
| Subdomain | `plan9` |
| Domain | `dangernaut.com` |
| Service URL | `http://localhost:8080` |

Save the route. `cloudflared` picks up the new ingress without a local config file. After the update, the tunnel should list:

```text
r7.dangernaut.com -> ssh://localhost:22
plan9.dangernaut.com -> http://localhost:8080
```

Confirm the service received it:

```sh
journalctl -u cloudflared.service -b --no-pager | grep 'Updated to new configuration'
```

### Set the Open WebUI public URL

With persistent config on, save the public URL in Open WebUI. In Admin Panel, Settings, General, set the WebUI URL to `https://plan9.dangernaut.com`. Or write the same value into the database:

```sh
python - <<'PY'
import json, sqlite3, time
con = sqlite3.connect('/home/bmidgley/.local/share/open-webui/webui.db')
con.execute(
    "INSERT INTO config(key, value, updated_at) VALUES (?, ?, ?) "
    "ON CONFLICT(key) DO UPDATE SET value=excluded.value, updated_at=excluded.updated_at",
    ('webui.url', json.dumps('https://plan9.dangernaut.com'), int(time.time())),
)
con.commit()
PY
```

### Check the public route

```sh
curl -sS -o /dev/null -w '%{http_code}\n' https://plan9.dangernaut.com
curl -sS https://plan9.dangernaut.com/api/config
```

Expect HTTP 200, Open WebUI HTML, and `"enable_signup": false`. The browser should show the sign-in page.

Cloudflare Access can sit in front of the hostname if the login page should not be public. Free and Pro plans also cap request bodies at 100 MB, and a non-streaming request that does not start a response within 100 seconds can fail with 524. Streamed chat replies are fine.

## Disk and memory budget

| Piece | Size |
| --- | --- |
| SHI4 weights | about 20.1 GiB on disk, about 22.9 GiB resident |
| Engram table | 21.76 GB on NVMe |
| Vision projector | 899 MB, optional |
| Context | start at 65536 tokens with `ENGINE_KV_Q8=1` |
| GTT | 24 GiB after the reboot in step 1 |
| OS and clients | the RAM left after GTT |

Downloads need about 43 GB plus the shifter clone and Open WebUI venv. The NVMe has room.

## Done when

- `vulkaninfo --summary` shows RADV on the 780M
- GTT total is about 24 GiB
- `build/shifter-780m/build/engine` exists
- `curl http://127.0.0.1:8000/v1/models` lists `qwen4-35b-a3b-shi4`
- Open WebUI at `http://127.0.0.1:8080` completes a chat
- Pi `/model` can select the same model and edit a file in this repo
- Hermes completes a CLI chat against `http://127.0.0.1:8000/v1`
- `qwen4.service` and `open-webui.service` are enabled and survive reboot
