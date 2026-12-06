@echo off
rem ==========================================================================
rem  step1_download_and_verify.bat
rem
rem  Double click to find the NEWEST stable Omarchy release and the newest
rem  stable Raspberry Pi 4 UEFI firmware, download them, verify them (SHA-256
rem  and Omarchy's GPG signature), and write downloads\manifest.json, which
rem  step 3 uses. Nothing is erased and no Administrator rights are needed.
rem
rem  Logs go to the logs folder beside this file.
rem ==========================================================================

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0step1_download_and_verify.ps1"
