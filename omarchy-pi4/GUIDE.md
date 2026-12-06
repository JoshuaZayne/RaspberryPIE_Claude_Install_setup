# Omarchy on a Raspberry Pi 4

How to put [Omarchy](https://omarchy.org) (Arch Linux with the Hyprland desktop) on a
Raspberry Pi 4 Model B so the SD card boots it by itself, then add Ollama with a small
local AI model and VS Code.

Status: written 2026-12-06 from Omarchy 4.6.0 and the Pi 4 UEFI firmware v1.53. The
Windows side (steps 1 to 3) is scripted and was run successfully on 2026-12-06 (both
drives READY at 03:42). The Pi side (steps 4 to 6) has not been run end to end yet; fix
this guide with whatever the first real run shows.

## The six steps at a glance

| Step | Where it runs | How | File |
| --- | --- | --- | --- |
| 1 | Windows PC | Script, double click | `step1_download_and_verify.bat` |
| 2 | Windows PC | Script, one command | `step2_verify_backup.py` |
| 3 | Windows PC | Script, double click | `step3_prepare_drives.bat` (both), `step3a_prepare_sd_card.bat` (card only), `step3b_prepare_usb_installer.bat` (stick only) |
| 4 | The Pi | **By hand**, Pi keyboard and screen | none: this guide |
| 5 | The Pi | **By hand**, Pi keyboard and screen | none: this guide |
| 6 | The Pi | Script, typed in a Pi terminal | `step6_pi_setup.sh` (step 3 already put it on the SD card) |

Why steps 4 and 5 have no file: they happen inside the Pi's firmware menu and inside
Omarchy's own installer, before any Linux is running on the Pi. Nothing on the Windows PC
can reach them; you press the keys on the Pi. Step 6 is a Linux script and runs **on the
Pi**, not on the Windows PC.

## Why this needs two drives

1. Omarchy's site lists the Raspberry Pi 4 Model B as supported by its ARM ISO
   (`omarchy-<version>-aarch64.iso`). The Pi 5 is not listed.
2. That ISO is a plain UEFI image. It holds no Raspberry Pi boot files (`start4.elf`,
   `config.txt`), so a Pi 4 cannot start it directly.
3. Omarchy's own Pi 4 setup code (`install/hardware/raspberrypi/raspberry-pi-4.sh` in
   the omarchy repo) shows the Pi 4 boots it through UEFI firmware with the firmware's
   device tree. The usual firmware is the open source
   [pftf/RPi4](https://github.com/pftf/RPi4) build.
4. So the SD card carries the UEFI firmware, and the installer goes on a USB stick. The
   installer then installs Omarchy into the empty space on the SD card.
5. During the install, the Pi needs **both drives plugged in at the same time**: the card
   starts the Pi (firmware), the stick supplies the installer, and the card receives
   Omarchy. After the install only the card is needed.

## What you need

1. A Raspberry Pi 4 Model B.
2. Its power supply: USB-C, 5 V, 3 A (the official Pi 4 supply). A weak phone charger
   causes random crashes and a lightning bolt icon on screen.
3. A micro HDMI to HDMI cable and a monitor.
4. A wired USB keyboard (or a 2.4 GHz wireless one with a USB dongle) and a mouse.
   Omarchy always encrypts the disk, and a Bluetooth keyboard cannot type the unlock
   password at boot.
5. A network cable to your router (simplest for the install and for step 6).
6. A microSD card, 32 GB or more (the one used here is 256 GB).
7. A USB stick, 8 GB or more, for the installer. It gets erased.
8. A Windows PC with an SD card reader and an internet connection.

## Step 1: download and verify the newest releases (Windows)

Double click `step1_download_and_verify.bat`. No Administrator prompt; nothing is erased.

It:

1. Finds the newest **stable** Omarchy release: reads
   `https://nightly.omarchy.org/stable/latest.json` (updated by Omarchy's release
   pipeline), cross checks the ARM download link on <https://omarchy.org/>, and takes the
   highest version whose ARM image really exists at
   `https://iso.omarchy.org/omarchy-<version>-aarch64.iso`.
2. Finds the newest stable Pi 4 UEFI firmware on
   <https://github.com/pftf/RPi4/releases> (skips pre-releases and `-rc` test builds).
3. Downloads the Omarchy `.sha256` and `.sig` files, then the image itself into
   `omarchy-pi4/downloads/`. A copy already on the PC with the same size and SHA-256
   (in `downloads/` or the Windows `Downloads` folder) is reused instead.
4. Verifies the image two ways: its SHA-256 must equal the published `.sha256`, and its
   GPG signature must be valid and made by Omarchy's signing key with the exact
   fingerprint `40DFB630FF42BCFFB047046CF0134EE680CAC571` ("Omarchy
   <pkgs@omarchy.org>"). It uses the `gpg` that comes with Git for Windows and a keyring
   of its own in `downloads/gnupg`.
5. Downloads the firmware zip and checks its SHA-256 against the digest GitHub publishes.
6. Writes `downloads/manifest.json` with each version, file path and SHA-256. Step 3
   reads it, so step 3 always writes what step 1 verified. The log says loudly when a
   newer version than last time was found.

Run it again any time to check for a newer Omarchy; if it finds one, rerun step 3 (or
just `step3b` to refresh the stick).

Verified on 2026-12-06: Omarchy 4.6.0 (SHA-256
`c0a0414dc6f56cd7c2e05f7fac3eab8d60cfdb3282f2e184374417527e999272`) and firmware v1.53
(SHA-256 `ca9973e2a7a546b3df871cfb7382e656829114b6dfa424f40dc67cc90a217d88`). Without a
manifest, step 3 falls back to those two.

## Step 2: back up anything on the stick (Windows)

The stick is erased. If it holds anything, copy it off and check the copy:

```powershell
robocopy H:\ C:\Users\<you>\Archive\stick_backup_<date> /E /COPY:DAT /DCOPY:DAT /R:2 /W:2
python -I omarchy-pi4\step2_verify_backup.py H:\ C:\Users\<you>\Archive\stick_backup_<date> C:\Users\<you>\Archive\stick_backup_<date>.verify_report.txt
```

`step2_verify_backup.py` hashes every file on both sides and exits 0 only if every file
matches. Step 3 refuses to erase the stick unless that report says `problems 0` (or you
pass `-SkipStickBackupCheck` for a stick with nothing on it).

## Step 3: prepare the card and the stick (Windows)

Plug the SD card (in its reader) and the USB stick into the PC, then double click one of:

| Launcher | Prepares | When to use it |
| --- | --- | --- |
| `step3_prepare_drives.bat` | SD card **and** USB stick | First time |
| `step3a_prepare_sd_card.bat` | SD card only | Redo the card, for example after a failed Omarchy install; the stick need not be plugged in |
| `step3b_prepare_usb_installer.bat` | USB stick only | Refresh the installer after step 1 found a newer Omarchy; the card need not be plugged in |

Accept the Administrator prompt. Each one runs `step3_prepare_drives.ps1 -Part
Both|Card|Stick`.

Other drives: find each drive's ID and exact size with
`Get-Disk | Format-List Number,FriendlyName,UniqueId,Size`, then run the `.ps1` from an
Administrator PowerShell with `-CardUniqueIdFragment`, `-CardSizeBytes`,
`-StickUniqueIdFragment`, `-StickSizeBytes` and `-StickBackupReportPath`.

What it does (steps 1 to 9 in its log; steps for a drive it is not preparing are
logged as skipped):

1. Finds each drive by device ID and exact size; refuses boot or system disks.
2. Checks the files it will write against the SHA-256 values from step 1's manifest.
3. SD card: erases it, makes an MBR table with one 512 MB FAT32 partition (type
   0xEF, as the firmware's Readme requires), unpacks the firmware onto it, copies
   `step6_pi_setup.sh` there, verifies every file by hash, and leaves the rest of
   the card EMPTY for Omarchy.
4. USB stick: erases it and writes the installer image byte for byte, then reads it
   back and compares hashes.
5. Prints a SUMMARY. You want `Result: ALL DONE` with `SD card: READY` and/or
   `USB stick: READY`.

Then, in Windows, eject both (right click each in File Explorer, Eject) before pulling
them out. Windows may say the stick "needs to be formatted": click **Cancel**. Windows
cannot read Linux drives; that message is normal and formatting would erase the
installer.

### Logs (steps 1 and 3)

Every run writes three things into `omarchy-pi4/logs/`, named
`<step>_<date>_<time>` (for example `step1_download_and_verify_...`,
`step3_prepare_both_...`, `step3_prepare_card_...`):

1. `.log`: numbered steps with timings, every command before it runs, disk layouts
   before and after each change, file hashes, download and write speeds, full error
   details, and a summary.
2. `.terminal.log`: a word for word copy of everything the window showed.
3. `.code/`: an exact copy of every step script as it was for that run. The `.log`
   lists each script's SHA-256, any uncommitted git changes, and a line by line diff of
   what changed in the code since the previous run of that step.

## Step 4: plug everything into the Pi and set the firmware (Pi, by hand)

### 4.1 What goes where (Pi switched OFF, power cable out)

Both drives go in **at the same time**:

| Item | Where on the Pi 4 |
| --- | --- |
| SD card | The slot on the **underside** of the board, at the end opposite the USB ports. Gold contacts face the board. Push until it stops; it does not click. |
| USB stick | A **blue** USB 3 port (faster install). |
| Keyboard and mouse | The black USB 2 ports. |
| Monitor | The micro HDMI port **closest to the USB-C power port** (HDMI 0). The other one may show nothing during boot. |
| Network cable | The Ethernet port. |
| Power | USB-C, plugged in **last**. The Pi has no power button; plugging in turns it on. |

### 4.2 First power on

1. Plug in the power. The red light stays on; the green light flickers as it reads the
   card.
2. The screen shows a rainbow square briefly, then the Raspberry Pi logo with a line
   like `Press Esc for Setup`. Press **Esc** right away (tap it repeatedly if needed).
3. You are in the firmware menu (blue and grey text screen, keyboard only). The main
   screen usually shows the board and its memory size: **write the memory size down**
   (1, 2, 4 or 8 GB). On a 1 GB board Omarchy and the AI model will be very tight.
4. If you missed Esc and the Pi starts the Omarchy installer by itself, that is fine:
   pull the power, wait 5 seconds, and plug it back in to get the menu.

### 4.3 Firmware settings

Use the arrow keys, Enter to open, Esc to go back.

1. **Device Manager**, then **Raspberry Pi Configuration**, then **Advanced
   Configuration**:
   1. **System Table Selection**: change to **Devicetree** (the default is ACPI;
      Omarchy's Pi 4 support matches the board by its device tree, so with ACPI parts of
      the board may not work).
   2. **Limit RAM to 3 GB**: change to **Disabled** (only matters on 4 GB and 8 GB
      boards; on smaller boards leave it).
2. Press **F10** and confirm with **Y** to save. Esc back to the main screen.
3. Choose **Reset**. The Pi restarts; press **Esc** again at the logo.
4. Choose **Boot Manager**. Pick the USB stick (its name is something like `UEFI PNY USB
   3.0 FD`). Press Enter.

The settings are saved onto the SD card's firmware partition, so you set them once.

### 4.4 If something goes wrong here

| What you see | What to do |
| --- | --- |
| Rainbow square forever | The Pi's boot EEPROM is too old for the UEFI firmware. On the PC, use Raspberry Pi Imager: Misc utility images, Bootloader, SD card boot, write it to a **spare** card, boot the Pi from it once (green light blinks steadily when done), then put the Omarchy card back. |
| No picture at all | Move the HDMI cable to the other micro HDMI port; check the card is fully in. |
| Keyboard does nothing in the menu | Try another USB port; some keyboards with built in hubs are not seen by the firmware. |
| Stick not listed in Boot Manager | Re-seat the stick, choose Reset, try again; try the other blue port. If still missing, rerun `step3b` on the PC. |

## Step 5: install Omarchy onto the SD card (Pi, by hand)

Keep **both** drives in for the whole install.

1. The installer starts from the stick (text screens, keyboard only). Answer its
   questions: keyboard layout, user name, passwords, time zone, network. **Write down
   every password**; the disk encryption password is needed at every boot and cannot be
   recovered.
2. Disk: pick the **SD card** (about 238 GB here; the stick is the roughly 15 GB one).
3. Install type: choose **Free space install (alongside existing data)**. Do NOT pick
   **Full disk install**: that erases the firmware partition, and then the Pi cannot boot
   at all (you would have to rerun `step3a` on the PC). The free space install adds its
   own EFI partition and an encrypted system partition after the firmware partition.
4. Let it run. A Pi 4 writing to an SD card is slow, so this can take a long time. Do not
   pull the power while the green light is busy.
5. When it says the install is complete and reboots, **pull out the USB stick** (as soon
   as the screen goes dark, or pull the power, remove the stick, and plug the power back
   in).
6. The Pi now starts from the card alone: rainbow, Pi logo, then Omarchy's boot menu,
   then the **disk password** prompt. Type the encryption password, then log in.

If the Pi stops in the firmware menu or says no boot device after the stick is removed:
press Esc, **Boot Manager**, and pick the new Omarchy entry or the SD card. To make it
permanent: **Boot Maintenance Manager**, **Boot Options**, **Change Boot Order**, move it
to the top, F10 to save.

From now on only the SD card stays in the Pi. Keep the stick as a rescue installer, or
reuse it for something else.

## Step 6: Ollama, a 1B model and VS Code (on the Pi)

This runs **on the Pi, after Omarchy is installed**, not on the Windows PC. Step 3
already copied the script onto the SD card's firmware partition, so nothing needs to be
downloaded or copied by hand. The network cable must be plugged in.

1. Open a terminal on the Pi: **Super + Enter** (Super is the Windows key).
2. Type:

   ```bash
   sudo mount /dev/mmcblk0p1 /mnt
   bash /mnt/step6_pi_setup.sh
   ```

   The first line makes the card's firmware partition readable at `/mnt` (it asks for
   your password). Do not put `sudo` in front of the second line; the script asks for
   the password itself when it needs it.

What it does, in order (every step is time limited, and everything is logged to
`~/omarchy-pi4-logs/omarchy_pi_setup_<date>_<time>.log`):

1. Asks for your password once, so later steps do not stop to ask.
2. Installs **Ollama**, the program that runs AI models on the Pi itself, with Omarchy's
   own package (the same as Install, AI, CLI, Ollama in the Omarchy menu). If that
   fails, it downloads Ollama's official installer and runs it.
3. Turns on the Ollama background service so it starts with every boot.
4. Downloads the **`llama3.2:1b`** model (about 1.3 GB), a small 1 billion parameter
   model sized for a Pi 4.
5. Asks the model one test question and logs its answer, proving it works.
6. Installs **VS Code** with Omarchy's `omarchy-install-editor-vscode`.

Afterward: chat with the model with `ollama run llama3.2:1b` (type `/bye` to leave), and
start VS Code from the Omarchy app launcher (**Super + Space**). Expect the model to
answer a few words per second; the Pi 4 has no AI accelerator.

## Starting over

1. Omarchy install failed or you want a clean start: rerun `step3a_prepare_sd_card.bat`
   on the PC (card only), then steps 4 and 5. The firmware settings must be set again,
   since they live on the card.
2. Newer Omarchy came out: rerun step 1, then `step3b_prepare_usb_installer.bat` for a
   new installer. An existing install updates itself through the Omarchy menu instead.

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
   MBR disk with two free partition slots; stable release pointer
   `https://nightly.omarchy.org/stable/latest.json`).
3. Pi 4 UEFI firmware Readme (MBR, type 0xEF, ACPI and 3 GB defaults):
   <https://github.com/pftf/RPi4>.
4. Raspberry Pi 4 board layout, power and EEPROM recovery:
   <https://www.raspberrypi.com/documentation/computers/raspberry-pi.html>.
