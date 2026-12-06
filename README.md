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

| Step | Where | What |
|------|-------|------|
| 1 | Windows | Download and verify the Omarchy 4.6.0 ARM ISO and the pftf/RPi4 v1.53 firmware |
| 2 | Windows | Back up the USB stick (`omarchy-pi4/step2_verify_backup.py` checks every file) |
| 3 | Windows | Double click `omarchy-pi4/step3_prepare_drives.bat` (prepares card and stick) |
| 4 | Pi | Firmware menu: Devicetree mode, RAM limit off, boot the stick |
| 5 | Pi | Omarchy installer: **Free space install** onto the SD card |
| 6 | Pi | `sudo mount /dev/mmcblk0p1 /mnt && bash /mnt/step6_pi_setup.sh` (Ollama, `llama3.2:1b`, VS Code) |

Full walkthrough, app compatibility table and sources: [`omarchy-pi4/GUIDE.md`](omarchy-pi4/GUIDE.md).

```
omarchy-pi4/
├── GUIDE.md                  # Step by step guide and what runs on a Pi 4
├── step2_verify_backup.py    # Step 2: hash checks a backup before a drive is erased
├── step3_prepare_drives.bat  # Step 3: double click, asks for Administrator, runs the .ps1
├── step3_prepare_drives.ps1  # Step 3: prepares the SD card (firmware) and USB stick (installer)
├── step6_pi_setup.sh         # Step 6: run once on the Pi, Ollama, a 1B model, VS Code
└── logs/                     # Per step 3 run: .log, .terminal.log, .code/ snapshot (git ignored)
```
