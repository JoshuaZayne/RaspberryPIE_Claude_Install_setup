# Raspberry Pi - Claude Code Installer

One-command setup to get **Claude Code**, **Docker**, **Node.js**, and the **Anthropic Python SDK** running on a Raspberry Pi.

```bash
sudo python3 run.py setup
```

That's it. The script checks your Pi, installs everything, and sets up your workspace.

---

## What Gets Installed

| Tool | Purpose |
|------|---------|
| **Docker** | Run Claude in an isolated container |
| **Docker Compose** | Manage the Claude container with one command |
| **Node.js 20 + npm** | Required by Claude Code CLI |
| **Claude Code CLI** | Anthropic's official CLI for Claude |
| **Anthropic Python SDK** | Use Claude from Python scripts |

## Requirements

- Raspberry Pi 4 or 5 (4GB+ RAM recommended)
- Raspberry Pi OS (64-bit recommended)
- Internet connection
- An [Anthropic API key](https://console.anthropic.com)

## Quick Start

### 1. Clone this repo on your Pi

```bash
git clone https://github.com/JoshuaZayne/RaspberryPIE_Claude_Install_setup.git
cd RaspberryPIE_Claude_Install_setup
```

### 2. Run the installer

```bash
sudo python3 run.py setup
```

The script will:
- Check your Pi (model, architecture, RAM, disk, internet)
- Install Docker, Docker Compose, Node.js, npm
- Install Claude Code CLI and the Python SDK
- Create a workspace at `~/claude-workspace/`
- Prompt you for your API key

### 3. Launch Claude

**Native (direct CLI):**
```bash
claude
```

**Interactive launcher (pick native or Docker):**
```bash
cd ~/claude-workspace
./start-claude.sh
```

**Docker:**
```bash
cd ~/claude-workspace
docker compose up
```

## Project Structure

```
raspie/
├── run.py                    # Full auto-installer (sudo python3 run.py setup)
├── docker-compose.yml        # Runs Claude in a Docker container
├── .env.example              # Template — copy to .env and add your key
├── .env                      # Your API key (git-ignored, never pushed)
├── .gitignore                # Keeps .env and other secrets out of git
├── bootstrap.sh              # Bash alternative to run.py
├── setup_raspberry_pi.py     # Standalone Python installer
├── cli-commands.txt          # Full CLI command reference
├── claude-setup-guide.txt    # Step-by-step manual setup guide
└── workspace/                # Mounted into the Docker container
```

## Running Claude in Docker

The included `docker-compose.yml` runs Claude Code inside a container with persistent config.

```bash
# Create your .env from the template and add your API key
cp .env.example .env
nano .env

# Start (foreground)
docker compose up

# Start (background)
docker compose up -d

# Attach to a running session
docker attach claude-code

# Detach without stopping: Ctrl+P then Ctrl+Q

# Stop
docker compose down
```

## Common Commands

| Action | Command |
|--------|---------|
| Full install | `sudo python3 run.py setup` |
| Launch Claude | `claude` |
| Launch in Docker | `docker compose up` |
| Update Claude CLI | `sudo npm update -g @anthropic-ai/claude-code` |
| Set API key | `cp .env.example .env && nano .env` |
| Check Docker | `docker ps` |
| View logs | `docker logs claude-code` |
| Pi temperature | `vcgencmd measure_temp` |

See [`cli-commands.txt`](cli-commands.txt) for the full command reference.

## Updating

```bash
# Update system
sudo apt update && sudo apt upgrade -y

# Update Claude Code CLI
sudo npm update -g @anthropic-ai/claude-code

# Update Python SDK
pip3 install --user --upgrade anthropic

# Update Docker image
cd ~/claude-workspace && docker compose pull && docker compose up -d
```

## Uninstalling

```bash
# Remove Claude CLI
sudo npm uninstall -g @anthropic-ai/claude-code

# Remove Python SDK
pip3 uninstall anthropic

# Remove container and volumes
cd ~/claude-workspace && docker compose down -v

# Remove Docker
sudo apt remove docker-ce docker-ce-cli containerd.io

# Delete workspace
rm -rf ~/claude-workspace
```

## Troubleshooting

- **Permission denied on Docker** — Log out and back in (or reboot) after setup so the docker group takes effect, or run `newgrp docker`.
- **npm install fails** — Try with `sudo`: `sudo npm install -g @anthropic-ai/claude-code`
- **GLIBC errors** — You're likely on 32-bit Pi OS. Switch to 64-bit.
- **Low memory** — Pi models with <2GB RAM may struggle. Use the Python SDK or curl approach instead of the full CLI.
- **No .env file** — The `.env` file is git-ignored for security. Copy the template: `cp .env.example .env` and add your key.
- **API key not working** — Verify at [console.anthropic.com](https://console.anthropic.com) that your key is active and has credits.

## License

MIT

---

## Omarchy on a Raspberry Pi 4

An alternative to Raspberry Pi OS: [Omarchy](https://omarchy.org) (Arch Linux with the
Hyprland desktop) on a Pi 4 Model B, booting straight from the SD card, with Ollama
running a 1B local model and VS Code added after the install.

A Pi 4 cannot boot Omarchy's ARM installer directly, so the SD card gets the Pi 4 UEFI
firmware and the installer goes on a USB stick. A Windows script prepares both.

| Step | Where | How | What |
|------|-------|-----|------|
| 1 | Windows | Double click `omarchy-pi4/step1_download_and_verify.bat` | Finds, downloads and verifies (SHA-256 and GPG) the newest stable Omarchy ARM ISO and pftf/RPi4 firmware |
| 2 | Windows | One command | Back up the USB stick (`omarchy-pi4/step2_verify_backup.py` checks every file) |
| 3 | Windows | Double click `step3_prepare_drives.bat` (both), `step3a_prepare_sd_card.bat` (card only) or `step3b_prepare_usb_installer.bat` (stick only) | Card gets the firmware, stick gets the installer |
| 4 | Pi | By hand | Both drives in the Pi at once; firmware menu: Devicetree mode, RAM limit off, boot the stick |
| 5 | Pi | By hand | Omarchy installer: **Free space install** onto the SD card, then remove the stick |
| 6 | Pi | Typed in a Pi terminal | `sudo mount /dev/mmcblk0p1 /mnt && bash /mnt/step6_pi_setup.sh` (Ollama, `llama3.2:1b`, VS Code) |

Steps 4 and 5 have no script: they happen in the Pi's firmware menu and in Omarchy's own
installer, before Linux runs on the Pi. Step 6 runs on the Pi, not on Windows.

Full walkthrough (what goes in which port, what each screen looks like, troubleshooting),
app compatibility table and sources: [`omarchy-pi4/GUIDE.md`](omarchy-pi4/GUIDE.md).

```
omarchy-pi4/
├── GUIDE.md                          # Step by step guide and what runs on a Pi 4
├── shared_functions.ps1              # Logging, code snapshots, time limited programs, hashing (steps 1 and 3)
├── step1_download_and_verify.bat     # Step 1: double click, no Administrator needed
├── step1_download_and_verify.ps1     # Step 1: newest stable Omarchy + firmware, verified, downloads/manifest.json
├── step2_verify_backup.py            # Step 2: hash checks a backup before a drive is erased
├── step3_prepare_drives.bat          # Step 3: double click, both drives
├── step3a_prepare_sd_card.bat        # Step 3a: SD card only
├── step3b_prepare_usb_installer.bat  # Step 3b: USB stick only
├── step3_prepare_drives.ps1          # Step 3 worker (-Part Card|Stick|Both)
├── step6_pi_setup.sh                 # Step 6: run once on the Pi, Ollama, a 1B model, VS Code
├── downloads/                        # Step 1 output: images, firmware, manifest.json (git ignored)
└── logs/                             # Per run of steps 1 and 3: .log, .terminal.log, .code/ snapshot (git ignored)
```
