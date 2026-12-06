@echo off
rem ==========================================================================
rem  step3b_prepare_usb_installer.bat
rem
rem  Step 3, USB stick ONLY. Double click to prepare just the 16 GB PNY
rem  stick: it is ERASED, then given the Omarchy installer image byte for
rem  byte and read back to verify. The SD card is not looked up or touched.
rem
rem  Use this to refresh the installer, for example after step 1 found a
rem  newer Omarchy release.
rem
rem  Asks Windows for Administrator rights itself, then runs
rem  step3_prepare_drives.ps1 -Part Stick from this same folder.
rem ==========================================================================

rem "net session" only succeeds when already elevated.
net session >nul 2>&1
if %errorlevel% neq 0 (
    rem Not elevated yet: relaunch this same .bat elevated, then exit.
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

rem Elevated: run the worker script from this folder.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0step3_prepare_drives.ps1" -Part Stick
