#!/bin/bash
# =============================================================================
# step6_pi_setup.sh
#
# Run this ONCE on the Raspberry Pi 4, after Omarchy is installed and you are
# logged in to the desktop. It installs:
#
#   1. Ollama, the program that runs AI models locally, using Omarchy's own
#      package (the same thing Install > AI > CLI > Ollama in the Omarchy menu
#      does). If that package is not available for ARM, it falls back to
#      Ollama's official installer, which supports 64 bit ARM Linux.
#   2. One small model, Llama 3.2 1B (about 1.3 GB download). One billion
#      parameters is about the largest that answers at a usable speed on a
#      Pi 4's processor, which is all Ollama can use on a Pi (no GPU support).
#   3. VS Code, using Omarchy's own installer (Install > Editor > VSCode).
#
# How to start it (from a terminal on the Pi, Super + Enter opens one):
#
#   sudo mount /dev/mmcblk0p1 /mnt
#   bash /mnt/step6_pi_setup.sh
#
# /dev/mmcblk0p1 is the small firmware partition on the SD card, where this
# file was copied. Every step has a time limit, so nothing can hang forever,
# and a log with the date and time in its name is written to its own folder,
# ~/omarchy-pi4-logs.
# =============================================================================

set -u

# The model to download. Swap for gemma3:1b or qwen2.5:0.5b to try others.
MODEL_NAME="llama3.2:1b"

# Every log goes in its own folder, created if missing.
LOG_FOLDER="$HOME/omarchy-pi4-logs"
mkdir -p "$LOG_FOLDER"
LOG_FILE="$LOG_FOLDER/omarchy_pi_setup_$(date +%Y-%m-%d_%H%M%S).log"
# Send everything printed below to both the screen and the log file.
exec > >(tee -a "$LOG_FILE") 2>&1

# log_step: prints a clearly marked heading so the log is easy to scan.
log_step() {
  echo
  echo "=== $(date +%H:%M:%S)  $*"
}

# Ask for the sudo password once up front, so later steps do not stop
# halfway through to ask again.
log_step "Checking sudo access (enter your password if asked)"
sudo -v || { echo "sudo failed; stopping."; exit 1; }

# -----------------------------------------------------------------------------
# 1. Ollama
# -----------------------------------------------------------------------------
log_step "Installing Ollama"
if command -v ollama >/dev/null 2>&1; then
  echo "Ollama is already installed: $(ollama --version 2>/dev/null)"
else
  # The Pi has no NVIDIA or AMD graphics card, so the plain CPU package is
  # the right one (the Omarchy menu makes the same choice).
  if ! timeout 30m omarchy-pkg-add ollama; then
    echo "Omarchy's ollama package did not install; trying Ollama's official installer."
    # Download the installer to a file first instead of piping it straight
    # into a shell, so a cut off download can never run half a script.
    installer_file="$(mktemp)"
    if timeout 5m curl -fsSL https://ollama.com/install.sh -o "$installer_file"; then
      timeout 30m sh "$installer_file" || echo "Ollama's installer failed."
    else
      echo "Could not download Ollama's installer (no internet?)."
    fi
    rm -f "$installer_file"
  fi
fi

if command -v ollama >/dev/null 2>&1; then
  # Run Ollama as a background service that also starts at every boot.
  sudo systemctl enable --now ollama.service 2>/dev/null || true

  # Wait for the service to answer, at most 60 seconds.
  log_step "Waiting for the Ollama service to start"
  for attempt in $(seq 1 30); do
    if ollama list >/dev/null 2>&1; then echo "Ollama is running."; break; fi
    sleep 2
  done

  # ---------------------------------------------------------------------------
  # 2. The 1B model
  # ---------------------------------------------------------------------------
  log_step "Downloading the model $MODEL_NAME (about 1.3 GB)"
  if timeout 60m ollama pull "$MODEL_NAME"; then
    log_step "Quick test of the model (a Pi 4 takes a while on the first answer)"
    timeout 5m ollama run "$MODEL_NAME" "Reply with one short sentence: hello from a Raspberry Pi." \
      || echo "The test answer timed out or failed; the model is still installed."
  else
    echo "The model download failed or took over an hour. Run later:  ollama pull $MODEL_NAME"
  fi
else
  echo "Ollama is not installed, so the model step was skipped."
fi

# -----------------------------------------------------------------------------
# 3. VS Code
# -----------------------------------------------------------------------------
log_step "Installing VS Code"
if command -v code >/dev/null 2>&1; then
  echo "VS Code is already installed."
elif timeout 30m omarchy-install-editor-vscode; then
  echo "VS Code installed."
else
  echo "Omarchy's VS Code installer failed on this machine."
  echo "Microsoft's ARM64 Linux build is at https://code.visualstudio.com/download (choose .tar.gz, Arm64)."
fi

# -----------------------------------------------------------------------------
# Summary
# -----------------------------------------------------------------------------
log_step "Summary"
command -v ollama >/dev/null 2>&1 && echo "Ollama: installed" || echo "Ollama: NOT installed"
ollama list 2>/dev/null | grep -q "${MODEL_NAME%%:*}" && echo "Model $MODEL_NAME: downloaded" || echo "Model $MODEL_NAME: NOT downloaded"
command -v code >/dev/null 2>&1 && echo "VS Code: installed" || echo "VS Code: NOT installed"
echo
echo "To chat with the model:  ollama run $MODEL_NAME"
echo "Log saved to: $LOG_FILE"
