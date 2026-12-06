@echo off
rem ==========================================================================
rem  step3_prepare_drives.bat
rem
rem  Double click this file to prepare both drives for Omarchy on the Pi 4:
rem    1. The 238 GB SD card: ERASED, then given the Raspberry Pi 4 UEFI
rem       firmware in a small partition, rest left empty for Omarchy.
rem    2. The 16 GB PNY USB stick: ERASED, then given the Omarchy installer.
rem
rem  Raw disk writes need Administrator rights. This file asks Windows for
rem  them itself (the yes/no "User Account Control" box), then runs
rem  step3_prepare_drives.ps1 from this same folder. A request started from a
rem  Claude session tends to hide behind other windows, which is why this is
rem  a file you start yourself.
rem ==========================================================================

rem "net session" only succeeds when already elevated.
net session >nul 2>&1
if %errorlevel% neq 0 (
    rem Not elevated yet: relaunch this same .bat elevated, then exit.
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

rem Elevated: run the worker script from this folder.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0step3_prepare_drives.ps1"
