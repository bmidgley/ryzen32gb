# SteamOS install plan

SteamOS install of the stack in [README.md](README.md) on this machine.

This file is the install plan. Run the steps in order. Commands that change the system need `sudo`. Keep the SteamOS image read-only. An ext4 SD card is required for the build. Compiler work, Distrobox image layers, and compile output live on that card. Qwen4 weights, the engram table, and the running servers live on NVMe.

## This machine

Checked 2027-01-01.

| Item | Current state |
| --- | --- |
| Host | `steamdeck`, Lenovo Legion Go (`83N6`), SteamOS `3.9.10` (`holo`, stable), kernel `7.2.15-valve-stable3.9-3-1-neptune-72` |
| CPU | AMD Ryzen Z1 Extreme, 8 cores / 16 threads |
| GPU | Radeon 780M (`Phoenix1`, PCI `1002:15BF`) |
| RAM | 30 GiB visible |
| Swap | zram 15.3 GiB plus `/home/swapfile` 1 GiB |
| Disk | 954 GB NVMe. `/` is 5.0 GB btrfs with about 836 MB free. `/home` is 941 GB ext4 with about 859 GB free |
| SD card | Required. 29.1 GiB ext4, label `00000`, UUID `67206c76-e272-4da0-bcfa-f72bd690a894`, mounted at `/run/media/deck/00000`, about 29 GiB free |
| Firmware | `linux-firmware-neptune`, `amd-ucode-neptune` |
| Boot | GRUB on the EFI partition. Kernel cmdline currently has `ttm.pages_min=2097152` and no `ttm.pages_limit` |
| GPU memory | BIOS UMA 512 MiB, GTT about 15.32 GiB (`ttm.pages_limit=4014742`) |
| User | `deck` in `wheel`, password set, not in `video` or `render` |
| Locale | `LANG=en_US.UTF-8` |
| Session | Desktop Mode is available. Plasma, Konsole, Discover, Flatpak, and Flathub are present |
| GPU stack | Host RADV already works. `vulkaninfo --summary` reports `AMD Ryzen Z1 Extreme (RADV PHOENIX)`, `driverName` `radv`, Mesa `26.2.0-devel`, Vulkan `1.4.350` |
| Present | `git`, `python` 3.14.6, `distrobox` 1.8.2.5, `podman` 6.0.2, `vulkan-tools`, `shaderc`/`glslc`, `ffmpeg`, `ripgrep`, `fd`, `tmux`, `sshd` |
| Missing | Host compiler, CMake, Vulkan headers, uv, Node, a browser. No Distrobox container yet. No Flatpak apps yet. SD card is present and is required for the build |
| Image | `steamos-readonly` is enabled. `/usr` is replaced on SteamOS updates |

Qwen4 SHI4 needs about 23 GiB resident. Default GTT is about half of RAM, so the GPU cannot map the model until GTT is raised.

SteamOS extra currently offers `vulkan-headers` 1.4.350. shifter-780m needs Vulkan headers 1.4.363 or newer so `glslc` accepts `GL_EXT_integer_dot_product`. Build inside rolling Arch Distrobox, where those headers are current. The 5 GB root filesystem also has no room for a host toolchain.

## Layout

The SD card is required. Use it for the slow, rebuildable work: Distrobox image layers, the compiler toolchain, `make` output, and the Python environments created during install. Keep Qwen4 weights, the engram table, Open WebUI chat data, and the runtime copies of the engine and venvs on NVMe `/home`. The 29 GiB card cannot hold the 43 GB model set, and the engram table needs NVMe random I/O while the server runs.

SteamOS automounts the card by volume label at `/run/media/deck/00000`. Use that path. Confirm the card by UUID `67206c76-e272-4da0-bcfa-f72bd690a894` before writing to it.

```
/run/media/deck/00000/                 # required SD card, build only
  containers/                     # Podman graphroot for the build Distrobox
  build/
    shifter-780m/                 # clone, make, uv venv used for the download
ryzen32gb/
  README.md
  arch.md
  steam.md
  .gitignore
  systemd/                        # Arch host units; SteamOS uses the user units in this file
  build/                          # gitignored, NVMe runtime copies
    shifter-780m/                 # engine, shaders, venv, models
    open-webui/                   # Python 3.12 venv
```

After a successful build, copy the engine and shaders from the SD card to `ryzen32gb/build/` on NVMe, then recreate the venvs on NVMe. Daily start uses those NVMe copies. The SD card can come out after that copy. Rebuilds need the card again.

Pi and Hermes install under the home directory (`~/.local` and `~/.hermes`). Their runtime state stays in the home directory.

`/home` survives SteamOS updates. `/usr` does not. `/etc/systemd/system/*.service` is on the atomic-update keep list. User units under `~/.config/systemd/user` also survive.

## Requirements

- SteamOS on this Legion Go
- The 29 GiB ext4 SD card mounted and writable
- About 43 GB free on `/home` for Qwen4 SHI4 and the engram table
- Desktop Mode for the first bring-up

## Order

1. Host prep: groups, PATH, Flatpak Firefox, SD card, GTT, linger
2. Confirm Mesa RADV / Vulkan on the 780M
3. Create the build Arch Distrobox on the SD card and install the compiler, CMake, Vulkan development tools, Python, and uv
4. Build shifter-780m on the SD card from the Distrobox
5. Download Qwen4 SHI4 weights and the engram table onto NVMe
6. Copy the runtime engine to NVMe, recreate the venvs there, and create the runtime Distrobox
7. Start the OpenAI-compatible server on `127.0.0.1:8000` from the runtime Distrobox
8. Open WebUI against that `/v1` endpoint
9. Pi against that `/v1` endpoint
10. Hermes against that `/v1` endpoint
11. Install user services so Qwen4 and Open WebUI start on boot
12. Daily start
13. After a SteamOS update

Keep ROCm, HIP, CUDA, and AMDVLK off this machine. The GPU path is Mesa RADV. Leave `steamos-readonly` enabled. Host `pacman -S` installs are wiped by the next SteamOS update and will fill the 5 GB root.

Use Desktop Mode for the first bring-up. Close Steam while Qwen4 is loaded. Gaming Mode, Steam, and a 23 GiB model do not share 30 GiB comfortably.

## 1. Host prep

### Groups

`deck` already has an ACL on `/dev/dri/card0` from the graphical session. `/dev/dri/renderD128` is currently world-readable. Add the usual GPU groups so Distrobox and SSH sessions can open the same nodes:

```sh
sudo usermod -aG video,render deck
```

Log out and back in.

### PATH

Pi and exported Distrobox commands land in `~/.local/bin`. Add that directory to the shell profile:

```sh
grep -q '.local/bin' "$HOME/.bashrc" || echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.bashrc"
source "$HOME/.bashrc"
```

### Browser

Open WebUI needs a browser. Install Firefox from Flathub. Flatpak apps live under the home directory and survive SteamOS updates:

```sh
flatpak install -y flathub org.mozilla.firefox
```

### SD card

The SD card is required for the build. This card is already ext4. SteamOS mounts it by volume label. Confirm the label and UUID, then use the automount path:

```sh
lsblk -o NAME,SIZE,FSTYPE,LABEL,UUID,MOUNTPOINT /dev/mmcblk0
findmnt /run/media/deck/00000
df -h /run/media/deck/00000
touch /run/media/deck/00000/.write-test && rm /run/media/deck/00000/.write-test
mkdir -p /run/media/deck/00000/containers /run/media/deck/00000/build
```

Expect label `00000`, ext4, UUID `67206c76-e272-4da0-bcfa-f72bd690a894`, and about 29 GiB free. Steam may already have written `steamapps` and `libraryfolder.vdf` on the card. Leave those files. The build directories sit beside them.

The automount uses `nosuid,nodev`. Compile work is fine with those options. If Podman later refuses overlay storage on the card, remount it for the build:

```sh
sudo mount -o remount,exec,suid,dev /run/media/deck/00000
```

Point rootless Podman at the card for the build Distrobox:

```sh
mkdir -p "$HOME/.config/containers"
cat > "$HOME/.config/containers/storage.conf" <<'EOF'
[storage]
driver = "overlay"
graphroot = "/run/media/deck/00000/containers/storage"
EOF
podman info --format '{{.Store.GraphRoot}}'
```

Expect `/run/media/deck/00000/containers/storage`. After the runtime copy in step 6, this file is removed so daily Podman storage returns to NVMe.

Keep the card inserted for every build and rebuild. After the runtime copy, daily start uses NVMe.

### Raise GTT

Qwen4 SHI4 is about 22.9 GiB resident. This machine currently exposes about 15.32 GiB of GTT. Raise the GTT ceiling to 24 GiB and leave the rest of RAM for the OS, the server process, and the clients.

24 GiB in 4 KiB pages is `24 * 262144 = 6291456`.

Keep BIOS UMA at the current 512 MiB. GTT is the pool that has to grow.

`amdgpu` reads `ttm.pages_limit` when the driver loads and then publishes GTT size. On this boot the log says `15682M of GTT memory ready`. A later write to `/sys/module/ttm/parameters/pages_limit` can change that sysfs file without changing the GTT size already published. Put the new limit on the kernel command line so it is present when `ttm` and `amdgpu` load.

24 GiB is a ceiling. It does not reserve 24 GiB at boot. Idle SteamOS, the Steam UI, and Gaming Mode keep using a few hundred MiB of GTT. Leave the 24 GiB ceiling in place for daily use. Stop Qwen4 before gaming so the model and a game do not share the same RAM.

SteamOS `grub-mkconfig` sources `/etc/default/grub`, then `/etc/default/grub.d/*.cfg`, then `/etc/default/grub-steamos`. Valve already sets `ttm.pages_min=2097152` in `grub-steamos`. Leave that file alone. Add a drop-in for the page limit. Keep the drop-in across atomic updates. `update-grub` writes `/efi/EFI/steamos/grub.cfg`.

```sh
sudo mkdir -p /etc/default/grub.d /etc/atomic-update.conf.d
sudo tee /etc/default/grub.d/gtt.cfg >/dev/null <<'EOF'
# Raise TTM GTT ceiling to 24 GiB for Qwen4.
GRUB_CMDLINE_LINUX="${GRUB_CMDLINE_LINUX} ttm.pages_limit=6291456"
EOF
printf '%s\n' '/etc/default/grub.d/gtt.cfg' | sudo tee /etc/atomic-update.conf.d/gtt.conf >/dev/null
sudo update-grub
sudo grep -n pages_limit /efi/EFI/steamos/grub.cfg
```

Expect `ttm.pages_limit=6291456` on the linux lines. Then reboot:

```sh
sudo reboot
```

After reboot:

```sh
tr ' ' '\n' < /proc/cmdline | grep '^ttm\.'
cat /sys/module/ttm/parameters/pages_limit
journalctl -k -b | grep 'GTT memory ready'
cat /sys/class/drm/card0/device/mem_info_gtt_total
cat /sys/class/drm/card0/device/mem_info_vram_total
```

Expect `ttm.pages_min=2097152`, `ttm.pages_limit=6291456`, `pages_limit` `6291456`, a GTT ready line near 24 GiB, and GTT total near 24 GiB. VRAM total stays at the BIOS UMA size of 512 MiB. This machine uses `card0`.

Leave several GiB of RAM for the OS. If the machine freezes under load, lower the page count.

zram is already enabled at half of RAM. Leave it.

### Linger

Qwen4 and Open WebUI will run as user services that enter Distrobox. Enable linger so those services start at boot before login:

```sh
sudo loginctl enable-linger deck
loginctl show-user deck | grep Linger
```

Expect `Linger=yes`.

## 2. Mesa RADV / Vulkan and 780M acceleration

The host already ships RADV. Confirm it before creating the Distrobox.

```sh
ls /usr/share/vulkan/icd.d/
vulkaninfo --summary
```

Expect `radeon_icd.x86_64.json` and a device named `AMD Ryzen Z1 Extreme (RADV PHOENIX)`. `driverName` should be `radv`. `driverID` should be `DRIVER_ID_MESA_RADV`.

If more than one ICD is present:

```sh
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/radeon_icd.x86_64.json
```

Put that export in the Distrobox environment used to start the server.

Confirm the render node:

```sh
ls -l /dev/dri
id
```

`deck` should list `video` and `render` after the re-login in step 1.

Host package versions:

```sh
pacman -Q mesa vulkan-radeon libdrm vulkan-icd-loader vulkan-tools shaderc
```

Host `vulkan-radeon` is Mesa 26.2.0-devel, which is new enough for the RADV attention path. Host `libdrm` is 2.4.134. The Distrobox will install its own Mesa, `libdrm`, and Vulkan headers and will talk to the same host kernel through `/dev/dri`.

## 3. Build Arch Distrobox on the SD card

SteamOS already ships Distrobox and rootless Podman. Confirm the SD card is mounted at `/run/media/deck/00000` and that Podman graphroot is `/run/media/deck/00000/containers/storage`. The build container image and layers live on the card.

Distrobox shares the home directory. The SD card lives outside home, so pass the automount path through as a volume:

```sh
findmnt /run/media/deck/00000
podman info --format '{{.Store.GraphRoot}}'
distrobox create --name arch-build --image docker.io/library/archlinux:latest \
  --volume /run/media/deck/00000:/run/media/deck/00000:rw
distrobox enter arch-build
```

The first enter finishes user setup inside the container. Inside the box, `/run/media/deck/00000` is the same card and `/home/deck/ryzen32gb` is the same repo tree.

Inside the Distrobox, sync Arch and install the toolchain named in the README:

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
  git \
  ripgrep fd tmux
```

Mesa 26.2 or newer is required for the fast RADV attention path. `libdrm` 2.4.132 or newer is required. Vulkan headers 1.4.363 or newer are required for `GL_EXT_integer_dot_product`. Current Arch packages meet those floors. `shaderc` provides `glslc`. `uv` manages Python for shifter-780m and Open WebUI. Open WebUI needs Python 3.11 or 3.12; Arch `python` is 3.14, so the Open WebUI venv asks `uv` for 3.12.

Confirm the compiler, shader tools, and GPU from inside the Distrobox:

```sh
g++ --version
glslc --version
python --version
uv --version
node --version
pacman -Q mesa vulkan-radeon libdrm vulkan-headers
ls /usr/share/vulkan/icd.d/
vulkaninfo --summary
ls -l /dev/dri
```

Expect RADV on the 780M from inside the container as well. Distrobox passes `/dev/dri` through for AMD GPUs. The container Mesa can be newer than the host Mesa. The kernel driver stays the host `amdgpu` driver.

Leave the Distrobox with `exit` when a later step says to run a command on the host.

If a SteamOS update ever breaks the image copy of Distrobox, install Distrobox under `~/.local` and keep `~/.local/bin` first on `PATH`. Rebuilds still need the SD card and the `arch-build` container.

## 4. Build shifter-780m on the SD card

Clone onto the SD card, then compile inside the build Distrobox. The card is slower than NVMe. That is acceptable for this step.

On the host:

```sh
findmnt /run/media/deck/00000
cd /run/media/deck/00000/build
git clone https://github.com/busterwood/shifter-780m.git
```

Enter the build Distrobox and compile:

```sh
distrobox enter arch-build
cd /run/media/deck/00000/build/shifter-780m
make -j"$(nproc)"
uv sync
```

`make` writes `build/engine` and SPIR-V shaders inside the clone. `uv sync` creates `.venv` and installs `huggingface-hub`, which provides the `hf` downloader.

Smoke-check the binary and the GPU from the Distrobox:

```sh
ls -l build/engine
.venv/bin/python -c 'import huggingface_hub, tokenizers, jinja2, numpy; print("venv ok")'
```

Optional device test from the clone, still inside the Distrobox:

```sh
make test-device
```

## 5. Download Qwen4 onto NVMe

Download the weights onto NVMe. The 29 GiB card cannot hold SHI4 plus the engram table. The engram table is read with small random I/O, so keep it on this local ext4 `/home` filesystem.

Need about 43 GB free: 20.1 GiB SHI4, 21.8 GB engram, optional 899 MB vision projector. `/home` has room.

The build venv on the SD card can run the downloader. Write the files to the NVMe runtime directory:

```sh
mkdir -p /home/deck/ryzen32gb/build/shifter-780m/models/qwen4
cd /run/media/deck/00000/build/shifter-780m

.venv/bin/hf download chrisjaustin/Qwen4-35B-A3B-SHI4-GGUF \
  Qwen4-35B-A3B-SHI4.gguf --local-dir /home/deck/ryzen32gb/build/shifter-780m/models/qwen4

.venv/bin/hf download unsloth/Qwen4-35B-A3B-GGUF \
  engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file --local-dir /home/deck/ryzen32gb/build/shifter-780m/models/qwen4
mv /home/deck/ryzen32gb/build/shifter-780m/models/qwen4/engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file \
  /home/deck/ryzen32gb/build/shifter-780m/models/qwen4/
```

Vision is optional. It adds about 889 MB resident. Skip it on the first bring-up:

```sh
# optional, after text chat works
.venv/bin/hf download unsloth/Qwen4-35B-A3B-GGUF \
  mmproj-F16.gguf --local-dir /home/deck/ryzen32gb/build/shifter-780m/models/qwen4
```

Confirm files:

```sh
ls -lh /home/deck/ryzen32gb/build/shifter-780m/models/qwen4/
```

Expect `Qwen4-35B-A3B-SHI4.gguf` and `Qwen4-35B-A3B-engram-Q8_0.gguf_file`.

## 6. Copy runtime files to NVMe

The SD card is for the build. Daily start uses NVMe copies of the engine, shaders, scripts, and venvs.

On the host, copy the built tree to NVMe. Keep the model files already downloaded there:

```sh
mkdir -p /home/deck/ryzen32gb/build/shifter-780m /home/deck/ryzen32gb/build/open-webui
rsync -a --exclude models --exclude .venv \
  /run/media/deck/00000/build/shifter-780m/ \
  /home/deck/ryzen32gb/build/shifter-780m/
```

Copied virtualenvs keep absolute paths from the card, so recreate them on NVMe after the runtime Distrobox exists.

Return Podman to NVMe storage and create the runtime Distrobox. The runtime container needs Mesa, Vulkan, and Python. It does not need the compiler set.

```sh
rm -f "$HOME/.config/containers/storage.conf"
podman info --format '{{.Store.GraphRoot}}'
distrobox create --name arch --image docker.io/library/archlinux:latest
distrobox enter arch
```

Expect graphroot `/home/deck/.local/share/containers/storage`. Inside the runtime Distrobox:

```sh
sudo pacman -Syu
sudo pacman -S --needed \
  mesa vulkan-radeon vulkan-icd-loader vulkan-tools \
  libdrm python uv nodejs npm ffmpeg libatomic
vulkaninfo --summary
cd /home/deck/ryzen32gb/build/shifter-780m
uv sync
mkdir -p /home/deck/ryzen32gb/build/open-webui
cd /home/deck/ryzen32gb/build/open-webui
uv venv --python 3.12
uv pip install open-webui
```

`uv sync` recreates the shifter venv on NVMe. `uv` downloads CPython 3.12 for Open WebUI if it is not already present.

Confirm the NVMe runtime files from the runtime Distrobox:

```sh
ls -l /home/deck/ryzen32gb/build/shifter-780m/build/engine
/home/deck/ryzen32gb/build/shifter-780m/.venv/bin/python -c 'import huggingface_hub, tokenizers, jinja2, numpy; print("venv ok")'
ls /home/deck/ryzen32gb/build/open-webui/.venv/bin/open-webui
ls -lh /home/deck/ryzen32gb/build/shifter-780m/models/qwen4/
```

The SD card can stay inserted. Daily start uses the NVMe copies and the `arch` container. Rebuilds remount the card, restore the Podman graphroot on the card, and enter `arch-build`.

## 7. Qwen4 inference server

Start the server from the Distrobox. Distrobox shares the host network, so a bind to `127.0.0.1:8000` is reachable from the host. Cap context at 65536 so Hermes has its 64k minimum without advertising the 200k default. Use Q8 KV to keep the cache inside the leftover GTT. Pass `--mmproj none` until vision is downloaded and memory is proven.

Keep the handheld plugged in. Sleep suspends the server.

```sh
distrobox enter arch
cd /home/deck/ryzen32gb/build/shifter-780m
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/radeon_icd.x86_64.json
export ENGINE_KV_Q8=1
./scripts/serve-qwen4.sh --capacity 65536 --kv-budget 65536 --mmproj none
```

The launcher serves `http://127.0.0.1:8000/v1`. Cold load from NVMe takes about 40 seconds.

In a second terminal, on the host or in the Distrobox:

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

Leave this server running for the first bring-up. Open WebUI, Pi, and Hermes all use the same `/v1` URL. After the clients work, install the boot services in step 11 so this process is no longer started by hand.

If the machine is tight on RAM after the model loads, stop extra clients and keep `--capacity 65536`. Raise context only after `free -h` still shows spare memory after a long chat.

## 8. Open WebUI

Open WebUI is the browser client. Step 6 already created its venv on NVMe. Keep chat data in the home directory so a rebuild does not wipe history. Run it from the runtime Distrobox.

```sh
distrobox enter arch
cd /home/deck/ryzen32gb/build/open-webui
DATA_DIR="$HOME/.local/share/open-webui" \
  .venv/bin/open-webui serve --host 127.0.0.1 --port 8080
```

On the host, open Firefox at `http://127.0.0.1:8080`, create the local admin account, then:

1. Settings, Connections, add an OpenAI-compatible connection
2. URL `http://127.0.0.1:8000/v1`
3. API key empty, or any placeholder if the form requires one
4. Save and select `qwen4-35b-a3b-shi4`

The Qwen4 server must already be listening on port 8000. After the first chat works, install the boot services in step 11.

Keep Open WebUI on loopback. This machine already has `sshd` enabled, so Cursor or another SSH client can forward port 8080 when the browser is remote.

## 9. Pi

Pi is the terminal coding harness. Install the official npm package from the Distrobox into the home directory so the files survive SteamOS updates.

```sh
distrobox enter arch
mkdir -p "$HOME/.local"
npm install -g --ignore-scripts --prefix "$HOME/.local" @earendil-works/pi-coding-agent
```

`~/.local/bin` must be on `PATH` from step 1. The `pi` launcher needs Node. Export Node and Pi from the Distrobox so a host Konsole can run them:

```sh
distrobox enter arch
distrobox-export --bin /usr/bin/node
distrobox-export --bin /usr/bin/npm
distrobox-export --bin "$HOME/.local/bin/pi"
```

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

Then, from a host terminal or from the Distrobox:

```sh
cd /home/deck/ryzen32gb
pi
```

Inside Pi, run `/model` and select `qwen4-35b-a3b-shi4`. Use Pi for repo edits on this machine.

Optional packages already listed above: `ripgrep`, `fd`, and `tmux`. The host already has those three.

## 10. Hermes

Hermes is the personal agent: memory, skills, schedules, and chat gateways. Install the CLI, then point it at the same Qwen4 server. The installer writes under the home directory.

From the Distrobox, or from the host if `curl` and a shell are enough:

```sh
curl -fsSL https://hermesagent.com/install.sh | bash
source ~/.bashrc
```

If `hermes` needs tools that exist only in the Distrobox, run it with `distrobox enter arch -- hermes`.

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

Hermes rejects windows smaller than 64k. The server in step 7 is started with `--capacity 65536` for that reason.

First chat:

```sh
hermes
```

Gateway, cron, and chat apps come after a normal CLI conversation works:

```sh
hermes gateway setup
```

Hermes can later hand coding work to Pi. Get both clients talking to Qwen4 first.

## 11. Boot services

Qwen4 and Open WebUI run as user services. They enter the Arch Distrobox, start at boot because linger is on, and restart if the process exits on failure. Pi and Hermes stay interactive clients.

User units live under `~/.config/systemd/user` and survive SteamOS updates. The Arch system units in `systemd/` assume a native host install with user `bmidgley`. This machine uses the user units below.

`wait-for-qwen4.sh` in `systemd/` is reusable. It waits until `http://127.0.0.1:8000/v1/models` answers.

Write `~/.config/systemd/user/qwen4.service`:

```ini
[Unit]
Description=Qwen4 inference server (shifter-780m in Distrobox)
After=network.target
Wants=network.target

[Service]
Type=simple
WorkingDirectory=/home/deck/ryzen32gb/build/shifter-780m
Environment=HOME=/home/deck
Environment=VK_DRIVER_FILES=/usr/share/vulkan/icd.d/radeon_icd.x86_64.json
Environment=ENGINE_KV_Q8=1
ExecStart=/usr/bin/distrobox enter arch -- /home/deck/ryzen32gb/build/shifter-780m/scripts/serve-qwen4.sh --capacity 65536 --kv-budget 65536 --mmproj none
Restart=on-failure
RestartSec=10
TimeoutStartSec=180
KillMode=control-group

[Install]
WantedBy=default.target
```

Write `~/.config/systemd/user/open-webui.service`:

```ini
[Unit]
Description=Open WebUI (Distrobox)
After=qwen4.service
Wants=qwen4.service

[Service]
Type=simple
WorkingDirectory=/home/deck/ryzen32gb/build/open-webui
Environment=HOME=/home/deck
Environment=DATA_DIR=/home/deck/.local/share/open-webui
Environment=ENABLE_PERSISTENT_CONFIG=true
Environment=ENABLE_SIGNUP=false
Environment=ENABLE_OLLAMA_API=false
Environment=ENABLE_OPENAI_API=true
Environment=OPENAI_API_BASE_URL=http://127.0.0.1:8000/v1
Environment=OPENAI_API_KEY=local
ExecStartPre=/home/deck/ryzen32gb/systemd/wait-for-qwen4.sh
ExecStart=/usr/bin/distrobox enter arch -- /home/deck/ryzen32gb/build/open-webui/.venv/bin/open-webui serve --host 127.0.0.1 --port 8080
Restart=on-failure
RestartSec=5
TimeoutStartSec=240
KillMode=control-group

[Install]
WantedBy=default.target
```

Stop any manual Qwen4 or Open WebUI process first so ports 8000 and 8080 are free. Then install:

```sh
chmod +x /home/deck/ryzen32gb/systemd/wait-for-qwen4.sh
mkdir -p "$HOME/.config/systemd/user"
# write the two unit files above into that directory
systemctl --user daemon-reload
systemctl --user enable --now qwen4.service open-webui.service
```

Cold load of Qwen4 still takes about 40 seconds. Open WebUI waits for that.

Check status:

```sh
systemctl --user status qwen4.service open-webui.service
curl -s http://127.0.0.1:8000/v1/models
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080
```

Useful controls:

```sh
systemctl --user restart qwen4.service
systemctl --user restart open-webui.service
systemctl --user stop open-webui.service qwen4.service
journalctl --user -u qwen4.service -u open-webui.service -f
```

If a unit file changes, reload and restart:

```sh
systemctl --user daemon-reload
systemctl --user restart qwen4.service open-webui.service
```

## 12. Daily start

1. Confirm GTT is still about 24 GiB.
2. Confirm the boot services are up:

```sh
tr ' ' '\n' < /proc/cmdline | grep '^ttm.pages_limit='
cat /sys/class/drm/card0/device/mem_info_gtt_total
systemctl --user is-active qwen4.service open-webui.service
curl -s http://127.0.0.1:8000/v1/models
```

Stop Qwen4 before gaming:

```sh
systemctl --user stop open-webui.service qwen4.service
```

3. Open Firefox at `http://127.0.0.1:8080` for browser chat.
4. Use `pi` in a project directory, or `hermes` for the personal agent.

If a service is down:

```sh
systemctl --user start qwen4.service open-webui.service
```

One Qwen4 server is enough. The three clients share it.

Daily start uses the NVMe runtime copies. Insert the SD card again only for a rebuild.

Keep the machine awake and on AC power while the model is loaded. Suspend drops the server.

## 13. After a SteamOS update

A SteamOS update replaces `/usr` and regenerates boot files. Recheck the pieces this plan depends on:

```sh
steamos-readonly status
vulkaninfo --summary
tr ' ' '\n' < /proc/cmdline | grep '^ttm.pages_limit='
cat /sys/class/drm/card0/device/mem_info_gtt_total
cat /etc/default/grub.d/gtt.cfg
systemctl --user is-enabled qwen4.service open-webui.service
distrobox list
id
```

Expect read-only enabled, RADV on the 780M, `ttm.pages_limit=6291456` on the kernel command line, GTT total near 24 GiB, the user units enabled, the `arch` container still listed, and `deck` still in `video` and `render`.

`/home`, the runtime Distrobox, NVMe `build/`, Flatpak Firefox, `~/.local`, `~/.pi`, `~/.hermes`, and Open WebUI data stay in place. If the GTT drop-in is missing, write `/etc/default/grub.d/gtt.cfg` and `/etc/atomic-update.conf.d/gtt.conf` again from step 1, run `sudo update-grub`, and reboot. If Distrobox is missing from the new image, install Distrobox under `~/.local` and enter the existing `arch` container. A rebuild still needs the SD card mounted at `/run/media/deck/00000`.

## Disk and memory budget

| Piece | Size |
| --- | --- |
| SHI4 weights | about 20.1 GiB on disk, about 22.9 GiB resident |
| Engram table | 21.76 GB on NVMe |
| Vision projector | 899 MB, optional |
| Context | start at 65536 tokens with `ENGINE_KV_Q8=1` |
| GTT | 24 GiB after the reboot in step 1 |
| SD card | required, 29 GiB, build Distrobox and compile output |
| Runtime Distrobox | a few GiB under `/home` |
| OS and clients | the RAM left after GTT |

Downloads need about 43 GB on NVMe for SHI4 and the engram table. The shifter clone, build Distrobox, and compile output stay on the SD card. Runtime copies of the engine and venvs live on `/home`. The 5 GB root filesystem has no room for a host toolchain.

## Done when

- The SD card was mounted by volume label at `/run/media/deck/00000` for the build
- `vulkaninfo --summary` shows RADV on the 780M, both on the host and inside the `arch` Distrobox
- GTT total is about 24 GiB
- `/run/media/deck/00000/build/shifter-780m/build/engine` exists from the SD card build
- `/home/deck/ryzen32gb/build/shifter-780m/build/engine` exists on NVMe
- `curl http://127.0.0.1:8000/v1/models` lists `qwen4-35b-a3b-shi4`
- Open WebUI at `http://127.0.0.1:8080` completes a chat
- Pi `/model` can select the same model and edit a file in this repo
- Hermes completes a CLI chat against `http://127.0.0.1:8000/v1`
- `/proc/cmdline` contains `ttm.pages_limit=6291456`, and user `qwen4.service` plus `open-webui.service` survive reboot

## Starting and stopping the model

Daily start uses the NVMe runtime copies and the `arch` Distrobox. Leave GTT at 24 GiB. Stop the model before gaming so the 22.5 GiB resident set and a game do not share the same RAM. Keep the handheld awake and on AC power while the model is loaded. Suspend drops the server.

Confirm GTT before a start:

```sh
tr ' ' '\n' < /proc/cmdline | grep '^ttm.pages_limit='
cat /sys/class/drm/card0/device/mem_info_gtt_total
```

Expect `ttm.pages_limit=6291456` and GTT total `25769803776` (24 GiB).

### Start by hand

Use this path when the user services are stopped, or during the first bring-up. Inside the Arch Distrobox the RADV ICD is `radeon_icd.json`.

```sh
distrobox enter arch
cd /home/deck/ryzen32gb/build/shifter-780m
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/radeon_icd.json
export ENGINE_KV_Q8=1
./scripts/serve-qwen4.sh --capacity 65536 --kv-budget 65536 --mmproj none
```

Cold load from NVMe took about 18 seconds on this machine. The log line to wait for is:

```
serving qwen4-35b-a3b-shi4 on http://127.0.0.1:8000/v1 (port 8000)
```

From a second terminal:

```sh
curl -s http://127.0.0.1:8000/v1/models
```

Expect model id `qwen4-35b-a3b-shi4` and `max_model_len` 65536. Leave that server running. Open WebUI, Pi, and Hermes share it.

Start Open WebUI the same way if it is not already up:

```sh
distrobox enter arch
cd /home/deck/ryzen32gb/build/open-webui
DATA_DIR="$HOME/.local/share/open-webui" \
  .venv/bin/open-webui serve --host 127.0.0.1 --port 8080
```

Then open Firefox at `http://127.0.0.1:8080`.

### Stop a hand-started server

Stop Open WebUI first if it is running, then stop Qwen4. In the serve terminals, Ctrl-C is enough. From another terminal:

```sh
pkill -f '/home/deck/ryzen32gb/build/open-webui/.venv/bin/open-webui serve'
pkill -f '/home/deck/ryzen32gb/build/shifter-780m/scripts/serve-qwen4.sh'
```

Confirm the ports are free and GTT use dropped:

```sh
ss -ltnp | grep -E ':8000|:8080' || true
cat /sys/class/drm/card0/device/mem_info_gtt_used
free -h
```

Idle GTT use returns to a few hundred MiB. The 24 GiB ceiling stays in place.

### Start and stop with the user services

After step 11, linger keeps the user services running across boot. Prefer these commands for daily start and stop:

```sh
systemctl --user start qwen4.service open-webui.service
systemctl --user is-active qwen4.service open-webui.service
curl -s http://127.0.0.1:8000/v1/models
```

Stop before gaming:

```sh
systemctl --user stop open-webui.service qwen4.service
```

Restart after a unit-file change:

```sh
systemctl --user daemon-reload
systemctl --user restart qwen4.service open-webui.service
```

Follow the logs with:

```sh
journalctl --user -u qwen4.service -u open-webui.service -f
```

Stop a hand-started server before `systemctl --user start`, so ports 8000 and 8080 are free. One Qwen4 process is enough.
