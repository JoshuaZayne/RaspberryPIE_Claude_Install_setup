# Omarchy on a Raspberry Pi 4

How to put [Omarchy](https://omarchy.org) (Arch Linux with the Hyprland desktop) on a
Raspberry Pi 4 Model B so the SD card boots it by itself, then add Ollama with a small
local AI model and VS Code.

Status: written 2026-12-06 from Omarchy 4.6.0 and the Pi 4 UEFI firmware v1.53. The
Windows side (preparing the card and stick) is scripted. The Pi side has not been run
end to end yet; fix this guide with whatever the first real run shows.

## Why this needs two drives

1. Omarchy's site lists the Raspberry Pi 4 Model B as supported by its ARM ISO
   (`omarchy-4.6.0-aarch64.iso`). The Pi 5 is not listed.
2. That ISO is a plain UEFI image. It holds no Raspberry Pi boot files (`start4.elf`,
   `config.txt`), so a Pi 4 cannot start it directly.
3. Omarchy's own Pi 4 setup code (`install/hardware/raspberrypi/raspberry-pi-4.sh` in
   the omarchy repo) shows the Pi 4 boots it through UEFI firmware with the firmware's
   device tree. The usual firmware is the open source
   [pftf/RPi4](https://github.com/pftf/RPi4) build.
4. So the SD card carries the UEFI firmware, and the installer goes on a USB stick. The
   installer then installs Omarchy into the empty space on the SD card.

## What you need

1. A Raspberry Pi 4 Model B with a wired keyboard (or a 2.4 GHz wireless one). Omarchy
   always encrypts the disk, and a Bluetooth keyboard cannot type the unlock password
   at boot.
2. A microSD card, 32 GB or more (the one used here is 256 GB).
3. A USB stick, 8 GB or more, for the installer. It gets erased.
4. A Windows PC to prepare both, plus an internet connection for the Pi.

## Step 1: download and verify (Windows)

1. Installer: <https://iso.omarchy.org/omarchy-4.6.0-aarch64.iso> plus its `.sig` and
   `.sha256` next to it. Verify:
   ```bash
   gpg --keyserver hkps://keys.openpgp.org --recv-keys 40DFB630FF42BCFFB047046CF0134EE680CAC571
   gpg --verify omarchy-4.6.0-aarch64.iso.sig omarchy-4.6.0-aarch64.iso
   sha256sum -c omarchy-4.6.0-aarch64.iso.sha256
   ```
   Expect `Good signature from "Omarchy <pkgs@omarchy.org>"`. SHA-256 of 4.6.0:
   `c0a0414dc6f56cd7c2e05f7fac3eab8d60cfdb3282f2e184374417527e999272`.
2. Firmware: `RPi4_UEFI_Firmware_v1.53.zip` from
   <https://github.com/pftf/RPi4/releases/tag/v1.53>. SHA-256 (as GitHub publishes it):
   `ca9973e2a7a546b3df871cfb7382e656829114b6dfa424f40dc67cc90a217d88`.
3. Put both in `Downloads` (the script also looks in `omarchy-pi4/downloads/`).

## Step 2: back up anything on the stick (Windows)

The stick is erased. If it holds anything, copy it off and check the copy:

```powershell
robocopy H:\ C:\Users\<you>\Archive\stick_backup_<date> /E /COPY:DAT /DCOPY:DAT /R:2 /W:2
python -I omarchy-pi4\step2_verify_backup.py H:\ C:\Users\<you>\Archive\stick_backup_<date> C:\Users\<you>\Archive\stick_backup_<date>.verify_report.txt
```

`step2_verify_backup.py` hashes every file on both sides and exits 0 only if every file
matches. The prepare script refuses to erase the stick unless that report says
`problems 0` (or you pass `-SkipStickBackupCheck` for a stick with nothing on it).

## Step 3: prepare the card and the stick (Windows)

1. Find each drive's ID and exact size: `Get-Disk | Format-List Number,FriendlyName,UniqueId,Size`.
2. The defaults in `step3_prepare_drives.ps1` are the 2026-12-06 drives. For others, run
   it from an Administrator PowerShell with
   `-CardUniqueIdFragment`, `-CardSizeBytes`, `-StickUniqueIdFragment`,
   `-StickSizeBytes` and `-StickBackupReportPath`.
3. With the defaults, double click `step3_prepare_drives.bat` and accept the
   Administrator prompt.

What it does:

1. Finds each drive by device ID and exact size; refuses boot or system disks.
2. Checks both downloads against their published SHA-256 values.
3. SD card: erases it, makes an MBR table with one 512 MB FAT32 partition (type
   0xEF, as the firmware's Readme requires), unpacks the firmware onto it, copies
   `step6_pi_setup.sh` there, verifies every file by hash, and leaves the rest of
   the card EMPTY.
4. USB stick: erases it and writes the installer image byte for byte, then reads it
   back and compares hashes.
5. Writes three things per run into `omarchy-pi4/logs/`, all named
   `omarchy_pi_prepare_<date>_<time>`:
   1. `.log`: numbered steps with timings, disk layouts before and after each
      change, every command, each firmware file's hash, speeds, full error details,
      and a summary of the state each drive was left in.
   2. `.terminal.log`: a word for word copy of everything the window showed.
   3. `.code/`: an exact copy of every step script as it was for that run. The
      `.log` lists each script's SHA-256, any uncommitted git changes, and a line by
      line diff of what changed in the code since the previous run.

## Step 4: first boot and firmware settings (Pi)

1. SD card in the Pi, stick in a USB port (a blue USB 3 port is fastest), keyboard,
   monitor and network cable connected. Power on.
2. A rainbow screen, then the Raspberry Pi logo. Press Esc for the firmware menu.
   (If the screen stays on the rainbow, the Pi's boot EEPROM is too old; update it with
   Raspberry Pi Imager: Misc utility images, Bootloader, SD card boot.)
3. Device Manager, Raspberry Pi Configuration, Advanced Configuration:
   1. System Table Selection: **Devicetree** (the default is ACPI; Omarchy's Pi 4
      support matches the board by its device tree).
   2. Limit RAM to 3 GB: **Disabled** (only matters on 4 GB and 8 GB boards).
4. Save (F10), go back, choose Reset.
5. Esc again, Boot Manager, pick the USB stick.

## Step 5: install Omarchy (Pi)

1. Answer the installer's questions (user, password, keyboard, time zone).
2. Disk: pick the SD card, and choose **Free space install (alongside existing data)**. Do NOT
   pick **Full disk install**: that would erase the firmware partition the Pi boots from.
   The free space install adds its own EFI partition and an encrypted system partition
   after the firmware partition.
3. When it finishes and reboots, unplug the stick.
4. From now on the SD card boots by itself: firmware, then Omarchy, then the disk
   password prompt. Omarchy's Passwordless Login (see its security manual) can skip
   that prompt.

## Step 6: Ollama, a 1B model and VS Code (Pi)

Open a terminal (Super + Enter) and run:

```bash
sudo mount /dev/mmcblk0p1 /mnt
bash /mnt/step6_pi_setup.sh
```

It installs Ollama with Omarchy's own package (the same as Install, AI, CLI, Ollama in
the Omarchy menu), falling back to Ollama's official installer, pulls `llama3.2:1b`
(about 1.3 GB), runs a one line test, and installs VS Code with Omarchy's
`omarchy-install-editor-vscode`. Every step is time limited and logged to
`~/omarchy-pi4-logs/omarchy_pi_setup_<date>_<time>.log`. Chat with the model: `ollama run llama3.2:1b`.

## What will and will not run on a Pi 4

| App | On a Pi 4 with Omarchy |
| --- | --- |
| Ollama + 1B model | Yes, CPU only. Expect a few words per second. 3B models get slow. |
| VS Code | Yes, Microsoft ships an ARM64 Linux build. |
| Visual Studio (full IDE) | No, Windows only. |
| IB Gateway | Not officially for ARM Linux. See the separate `IBKR_Install_raspie_IGversion` repo. |
| thinkorswim | Not officially for ARM Linux; Java based, heavy on memory. Untested. |
| Steam | Not realistic: x86 only, would need emulation far too slow for games on a Pi 4. |

## Sources

1. Omarchy install page and manual: <https://omarchy.org/#install>,
   <https://omarchy.org/manual/omarchy-on/>, <https://omarchy.org/manual/unattended-installs/>.
2. Omarchy source: <https://github.com/omacom/omarchy> (Pi 4 hardware script, Ollama
   menu entry in `default/omarchy/omarchy-menu.jsonc`) and
   <https://github.com/omacom/omarchy-iso> (free space installer in
   `configs/airootfs/usr/share/omarchy-iso/orchestrator/free_space.py`, which accepts an
   MBR disk with two free partition slots).
3. Pi 4 UEFI firmware Readme (MBR, type 0xEF, ACPI and 3 GB defaults):
   <https://github.com/pftf/RPi4>.
