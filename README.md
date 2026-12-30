# ryzen32gb

Local models and agent harnesses for Ryzen 7/9 machines with 32 GB RAM and a Radeon 780M.

The GPU runtime is [shifter-780m](https://github.com/busterwood/shifter-780m). It serves Qwen4 over an OpenAI-compatible API. Open WebUI, Pi, and Hermes all talk to that API.

## Stack

```
Radeon 780M + Mesa RADV / Vulkan
        |
   shifter-780m
   Qwen4 inference server
   OpenAI-compatible API
        |
   +----+------------------+
   |                       |
Open WebUI              Agent harnesses
browser chat            Pi and Hermes
```

| Layer | Role |
| --- | --- |
| Mesa RADV / Vulkan | GPU driver path for the 780M. No ROCm. |
| shifter-780m | Fast local inference engine for Qwen4 on this GPU. |
| Qwen4 | The model. SHI4 weights need about 23 GiB resident, plus the engram table on NVMe. |
| Open WebUI | Browser chat and a simple API front end for people. |
| Pi | Terminal coding harness. Small prompt, file and shell tools. |
| Hermes | Personal agent harness. Memory, skills, schedules, chat apps. |

## How Pi and Hermes fit

Pi and Hermes are the harnesses named in this repo's purpose. They do not replace shifter-780m. They consume it.

Start the Qwen4 server first. Then point a harness at the same local `/v1` endpoint that Open WebUI uses.

**Pi** is the coding client. It is a small terminal agent for editing a repo, running commands, and iterating on code. Its default prompt and tool list stay short, which leaves more of a 32 GB machine for the model and the working context. Use Pi when the job is code on the machine in front of you.

**Hermes** is the always-on client. It uses the same Qwen4 server as a custom OpenAI-compatible provider, then adds memory across sessions, skills, scheduled jobs, and chat gateways. Hermes can also expose its own OpenAI-compatible API, so Open WebUI can talk to the agent instead of the raw model. Hermes wants at least 64k tokens of context for tool use, so the Shifter server needs a large enough window and spare RAM after Qwen4 is loaded.

A practical split on this hardware:

1. Open WebUI for ordinary chat with Qwen4.
2. Pi for local coding against the same server.
3. Hermes when you want a persistent assistant, and when 64k context still fits beside the model.

Hermes can also hand coding work to Pi. In that setup Hermes stays the front door, and Pi does the repo edits.

## Full computer

Native Arch Linux install.

1. Arch Linux
2. Mesa RADV / Vulkan
3. Radeon 780M acceleration
4. shifter-780m
5. Qwen4 inference server
6. Clients on the same machine:
   - Open WebUI in the browser
   - Pi for coding
   - Hermes for the personal agent

Build tools, Python, and the harnesses install on the host.

## Lenovo Legion Go

SteamOS host. SteamOS is Arch-based and keeps the system image read-only, so compiler work lives in Distrobox.

1. SteamOS, Mesa RADV, Radeon 780M
2. Arch Distrobox with compiler, CMake, Vulkan development tools, Python, and uv
3. shifter-780m built in the Distrobox
4. Qwen4 inference server
5. Clients:
   - Open WebUI in the browser
   - Pi and Hermes, also from the Distrobox or a user install under the home directory

The inference server still uses the host GPU through RADV. Distrobox is the place for packages that SteamOS updates would otherwise wipe.
