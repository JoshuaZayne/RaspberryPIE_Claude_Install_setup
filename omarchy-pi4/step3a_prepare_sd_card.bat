@echo off
rem ==========================================================================
rem  step3a_prepare_sd_card.bat
rem
rem  Step 3, SD card ONLY. Double click to prepare just the 238 GB SD card:
rem  it is ERASED, then given the Raspberry Pi 4 UEFI firmware in a small
rem  partition, the rest left empty for Omarchy. The USB stick is not looked
rem  up or touched (it does not even need to be plugged in).
rem
rem  Use this to redo only the card, for example after a failed Omarchy
rem  install, or when the stick already has a good installer on it.
rem
rem  Asks Windows for Administrator rights itself, then runs
rem  step3_prepare_drives.ps1 -Part Card from this same folder.
rem ==========================================================================

rem "net session" only succeeds when already elevated.
net session >nul 2>&1
if %errorlevel% neq 0 (
    rem Not elevated yet: relaunch this same .bat elevated, then exit.
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

rem Elevated: run the worker script from this folder.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0step3_prepare_drives.ps1" -Part Card
