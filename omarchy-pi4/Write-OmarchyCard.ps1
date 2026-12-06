<#
.SYNOPSIS
    Prepares the two drives a Raspberry Pi 4 needs to install Omarchy:

      A. The 238 GB SD card (in the USB card reader): erased, given one small
         FAT32 partition holding the Raspberry Pi 4 UEFI firmware (pftf/RPi4
         v1.53) and the first boot setup script, and the rest left EMPTY for
         Omarchy's "free space" install to fill.

      B. The 16 GB PNY USB stick: erased and given the Omarchy 4.6.0 ARM
         installer image, byte for byte, then read back to verify.

.DESCRIPTION
    Why two drives: a Pi 4 cannot boot Omarchy's installer image directly.
    Its built in boot loader only knows the Pi's own boot files, so the card
    carries a UEFI firmware that the Pi starts first; that firmware can then
    boot the Omarchy installer from the USB stick, and later boot Omarchy
    itself from the card.

    Must run as Administrator (raw disk writes need it). Start it with
    Write-OmarchyCard.bat, which asks for elevation by itself.

    Safety rules this script follows:
      1. Each drive is found by its exact Windows device ID AND exact size in
         bytes. Disk numbers change between plug ins, so a number alone is
         never trusted. No match means nothing is touched.
      2. A boot or system disk is never touched.
      3. The PNY stick is only erased if the hash verified backup of it on C:
         reported zero problems. That backup holds the family photos and the
         ultrasound folder that were on the stick.
      4. The installer image is checked against Omarchy's published SHA-256,
         and the firmware zip against its GitHub published SHA-256, before
         anything is written.
      5. Everything written is read back and compared.
      6. Every step is time limited and the run never asks a question;
         double clicking the .bat file is the go ahead.
#>

<#
    Drive identity parameters. The defaults are the drives used on 2026-12-06
    (the 238 GB SD card in the desktop's card reader, and the 16 GB PNY
    stick). For other drives, read each one's UniqueId and exact Size with:
        Get-Disk | Format-List Number,FriendlyName,UniqueId,Size
    and pass a distinctive piece of the UniqueId plus the exact Size.
#>
param(
    # A piece of the SD card's Windows UniqueId (here: the reader's "&1" slot).
    [string]$CardUniqueIdFragment = '000000001532&1',
    # The SD card's exact size in bytes.
    [long]$CardSizeBytes = 256003538944,
    # A piece of the installer stick's Windows UniqueId.
    [string]$StickUniqueIdFragment = '07038A0CB63A9934',
    # The installer stick's exact size in bytes.
    [long]$StickSizeBytes = 15510536192,
    # The verify_backup.py report for the stick's backup; must say "problems 0".
    [string]$StickBackupReportPath = 'C:\Users\ohjos\Archive\PNY_16GB_USB_backup_2026-12-06_023004.verify_report.txt',
    # Only for a stick that holds nothing worth keeping: skip the backup gate.
    [switch]$SkipStickBackupCheck
)

$ErrorActionPreference = 'Stop'


function Find-ExistingPath {
    <#
    .SYNOPSIS
        Returns the first candidate path that exists, or the first candidate
        if none do (so the later "Missing file" message names a real place).

    .DESCRIPTION
        The same script runs from the desktop, the laptop or the repo copy on
        a USB drive, and the downloads may sit in a different folder on each.
        Looping over candidates keeps every known location instead of
        replacing one hardcoded path with another.
    #>
    param([string[]]$Candidates)
    foreach ($candidate in $Candidates) { if ($candidate -and (Test-Path $candidate)) { return $candidate } }
    return $Candidates[0]
}

# ---------------------------------------------------------------------------
# Fixed facts about this job, written out in full on purpose: changing any of
# these changes what gets written.
# ---------------------------------------------------------------------------

# The Omarchy installer image, from https://iso.omarchy.org/ (GPG signature
# and SHA-256 both checked on 2026-12-06).
# Original desktop path: C:\Users\ohjos\Downloads\omarchy-4.6.0-aarch64\omarchy-4.6.0-aarch64.iso
$IsoPath = Find-ExistingPath @(
    'C:\Users\ohjos\Downloads\omarchy-4.6.0-aarch64\omarchy-4.6.0-aarch64.iso',
    (Join-Path $env:USERPROFILE 'Downloads\omarchy-4.6.0-aarch64\omarchy-4.6.0-aarch64.iso'),
    (Join-Path $PSScriptRoot 'downloads\omarchy-4.6.0-aarch64.iso')
)
$ExpectedIsoSha256 = 'C0A0414DC6F56CD7C2E05F7FAC3EAB8D60CFDB3282F2E184374417527E999272'

# The Pi 4 UEFI firmware, from https://github.com/pftf/RPi4/releases/tag/v1.53
# Original desktop path: C:\Users\ohjos\Downloads\RPi4_UEFI_Firmware_v1.53\RPi4_UEFI_Firmware_v1.53.zip
$FirmwareZipPath = Find-ExistingPath @(
    'C:\Users\ohjos\Downloads\RPi4_UEFI_Firmware_v1.53\RPi4_UEFI_Firmware_v1.53.zip',
    (Join-Path $env:USERPROFILE 'Downloads\RPi4_UEFI_Firmware_v1.53\RPi4_UEFI_Firmware_v1.53.zip'),
    (Join-Path $PSScriptRoot 'downloads\RPi4_UEFI_Firmware_v1.53.zip')
)
$ExpectedFirmwareZipSha256 = 'CA9973E2A7A546B3DF871CFB7382E656829114B6DFA424F40DC67CC90A217D88'

# The first boot setup script (Ollama, a 1B model, VS Code), copied onto the
# card's firmware partition so the Pi can reach it after Omarchy installs.
$SetupScriptPath = Join-Path $PSScriptRoot 'omarchy_pi_setup.sh'

# Firmware partition size. The firmware is about 6 MB; 512 MB leaves room
# and matches what Raspberry Pi OS uses for its own boot partition.
$FirmwarePartitionSizeBytes = 512MB

$ChunkSizeBytes = 4MB
$WholeRunTimeLimit = [TimeSpan]::FromMinutes(60)

$Timestamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
$LogPath = Join-Path $PSScriptRoot "omarchy_pi_prepare_$Timestamp.log"
$RunClock = [Diagnostics.Stopwatch]::StartNew()


function Write-LogLine {
    <#
    .SYNOPSIS
        Prints one line to the window and appends it to the log file, so the
        run can be checked afterward even if the window was closed.
    #>
    param([string]$Message)
    $line = '{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $Message
    Write-Host $line
    Add-Content -Path $LogPath -Value $line
}


function Assert-WithinTimeLimit {
    <#
    .SYNOPSIS
        Throws once the whole run passes its time limit, so a stuck card
        reader ends the script instead of leaving it waiting forever.
    #>
    if ($RunClock.Elapsed -gt $WholeRunTimeLimit) {
        throw "Stopped: the run passed its $($WholeRunTimeLimit.TotalMinutes) minute limit."
    }
}


function Get-StreamSha256 {
    <#
    .SYNOPSIS
        Hashes exactly LengthBytes bytes from the start of an open stream.

    .DESCRIPTION
        Reading a fixed length matters when hashing a disk after writing an
        image to it: the disk is larger than the image, and only the written
        span should match.
    #>
    param([IO.Stream]$Stream, [long]$LengthBytes)
    $hasher = [Security.Cryptography.SHA256]::Create()
    $buffer = New-Object byte[] $ChunkSizeBytes
    $remaining = $LengthBytes
    while ($remaining -gt 0) {
        Assert-WithinTimeLimit
        $want = [int][Math]::Min([long]$buffer.Length, $remaining)
        $got = $Stream.Read($buffer, 0, $want)
        if ($got -le 0) { throw 'Stream ended before the expected length was read.' }
        [void]$hasher.TransformBlock($buffer, 0, $got, $null, 0)
        $remaining -= $got
    }
    [void]$hasher.TransformFinalBlock($buffer, 0, 0)
    return ([BitConverter]::ToString($hasher.Hash) -replace '-', '')
}


function Find-TargetDisk {
    <#
    .SYNOPSIS
        Returns the one disk whose device ID contains IdFragment and whose
        size is exactly SizeBytes, or throws. Refuses boot and system disks.
    #>
    param([string]$Label, [string]$IdFragment, [long]$SizeBytes)
    $matchingDisks = @(Get-Disk | Where-Object {
        $_.UniqueId -like "*$IdFragment*" -and $_.Size -eq $SizeBytes -and $_.BusType -eq 'USB'
    })
    if ($matchingDisks.Count -ne 1) {
        throw "$Label`: expected exactly one matching disk, found $($matchingDisks.Count). Is it plugged in?"
    }
    $disk = $matchingDisks[0]
    if ($disk.IsBoot -or $disk.IsSystem) { throw "$Label`: the matched disk is a boot or system disk. Refusing." }
    Write-LogLine ("{0}: disk {1}, {2}, {3:N2} GB" -f $Label, $disk.Number, $disk.FriendlyName, ($disk.Size / 1GB))
    return $disk
}


function Invoke-DiskpartScript {
    <#
    .SYNOPSIS
        Runs diskpart with the given commands, with a two minute limit.

    .DESCRIPTION
        Used for the one thing PowerShell's storage commands cannot do: set
        an MBR partition's type byte to 0xEF (EFI), which the Pi 4 UEFI
        firmware's instructions require for booting.
    #>
    param([string[]]$Commands)
    $scriptFile = Join-Path $env:TEMP "omarchy_diskpart_$Timestamp.txt"
    Set-Content -Path $scriptFile -Value $Commands -Encoding ASCII
    $process = Start-Process -FilePath diskpart.exe -ArgumentList "/s `"$scriptFile`"" -NoNewWindow -PassThru -RedirectStandardOutput "$scriptFile.out"
    if (-not $process.WaitForExit(120000)) { $process.Kill(); throw 'diskpart took over two minutes and was stopped.' }
    Get-Content "$scriptFile.out" | Where-Object { $_.Trim() } | ForEach-Object { Write-LogLine "  diskpart: $_" }
    if ($process.ExitCode -ne 0) { throw "diskpart failed with exit code $($process.ExitCode)." }
}


function Initialize-FirmwareCard {
    <#
    .SYNOPSIS
        Part A: erases the SD card and makes the Pi 4 UEFI firmware partition,
        leaving the rest of the card unallocated for Omarchy.
    #>
    param($Disk)
    $diskNumber = $Disk.Number

    # Erase. Windows refuses Clear-Disk on a disk that has no partition table.
    Write-LogLine 'Card: erasing (Raspberry Pi OS is removed here)...'
    if ($Disk.PartitionStyle -ne 'RAW') { Clear-Disk -Number $diskNumber -RemoveData -RemoveOEM -Confirm:$false }
    Set-Disk -Number $diskNumber -IsReadOnly $false

    # MBR, as the firmware's instructions require. Omarchy's free space
    # install accepts an MBR disk that has two free partition slots.
    Initialize-Disk -Number $diskNumber -PartitionStyle MBR
    $partition = New-Partition -DiskNumber $diskNumber -Size $FirmwarePartitionSizeBytes -MbrType FAT32 -IsActive -AssignDriveLetter
    Start-Sleep -Seconds 3
    $partition = Get-Partition -DiskNumber $diskNumber -PartitionNumber $partition.PartitionNumber
    Format-Volume -Partition $partition -FileSystem FAT32 -NewFileSystemLabel 'RPI4UEFI' -Confirm:$false -Force | Out-Null
    $driveRoot = "$($partition.DriveLetter):\"
    Write-LogLine "Card: firmware partition formatted FAT32 at $driveRoot"

    # Unpack the firmware straight onto the partition, keeping its file and
    # folder names exactly as shipped (the firmware requires that).
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($FirmwareZipPath)
    try {
        foreach ($entry in $zip.Entries) {
            Assert-WithinTimeLimit
            $destination = Join-Path $driveRoot $entry.FullName
            if ($entry.FullName.EndsWith('/')) { New-Item -ItemType Directory -Force $destination | Out-Null; continue }
            New-Item -ItemType Directory -Force (Split-Path $destination) | Out-Null
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destination, $true)
        }
    } finally { $zip.Dispose() }
    Copy-Item -Path $SetupScriptPath -Destination (Join-Path $driveRoot 'omarchy_pi_setup.sh') -Force

    # Verify every unpacked file against the zip, by hash.
    $zip = [IO.Compression.ZipFile]::OpenRead($FirmwareZipPath)
    $fileCount = 0
    try {
        foreach ($entry in ($zip.Entries | Where-Object { -not $_.FullName.EndsWith('/') })) {
            $entryStream = $entry.Open()
            try { $zipHash = Get-StreamSha256 -Stream $entryStream -LengthBytes $entry.Length } finally { $entryStream.Dispose() }
            $cardHash = (Get-FileHash -Algorithm SHA256 (Join-Path $driveRoot $entry.FullName)).Hash
            if ($zipHash -ne $cardHash) { throw "Card: firmware file $($entry.FullName) did not copy correctly." }
            $fileCount++
        }
    } finally { $zip.Dispose() }
    if ((Get-FileHash $SetupScriptPath).Hash -ne (Get-FileHash (Join-Path $driveRoot 'omarchy_pi_setup.sh')).Hash) {
        throw 'Card: setup script did not copy correctly.'
    }
    Write-LogLine "Card: $fileCount firmware files plus the setup script copied and verified."

    # Mark the partition type 0xEF (EFI), as the firmware's instructions say.
    # Windows may drop its drive letter afterward; that is expected.
    Write-LogLine 'Card: setting the partition type to EFI (0xEF)...'
    Invoke-DiskpartScript -Commands @("select disk $diskNumber", 'select partition 1', 'set id=ef override')
    $unallocatedGigabytes = ($Disk.Size - $FirmwarePartitionSizeBytes) / 1GB
    Write-LogLine ("Card: DONE. Firmware partition 512 MB, {0:N1} GB left empty for Omarchy." -f $unallocatedGigabytes)
}


function Write-InstallerStick {
    <#
    .SYNOPSIS
        Part B: copies the Omarchy installer image byte for byte onto the USB
        stick, then reads it back and compares hashes.
    #>
    param($Disk, [long]$IsoLength, [string]$IsoHash)
    $diskNumber = $Disk.Number
    if ($IsoLength -ge $Disk.Size) { throw 'Stick: the image is larger than the stick.' }

    # Erase the partition table and take the disk offline, so Windows lets
    # go of H: and cannot remount anything in the middle of the write.
    Write-LogLine 'Stick: erasing...'
    if ($Disk.PartitionStyle -ne 'RAW') { Clear-Disk -Number $diskNumber -RemoveData -RemoveOEM -Confirm:$false }
    Set-Disk -Number $diskNumber -IsOffline $true
    Set-Disk -Number $diskNumber -IsReadOnly $false

    try {
        $physicalPath = "\\.\PhysicalDrive$diskNumber"
        Write-LogLine "Stick: writing the installer image to $physicalPath ..."
        $isoStream = [IO.File]::OpenRead($IsoPath)
        $diskStream = New-Object IO.FileStream($physicalPath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::ReadWrite, $ChunkSizeBytes, [IO.FileOptions]::WriteThrough)
        try {
            $buffer = New-Object byte[] $ChunkSizeBytes
            $written = [long]0
            $lastReportPercent = -10
            while ($written -lt $IsoLength) {
                Assert-WithinTimeLimit
                $got = $isoStream.Read($buffer, 0, $buffer.Length)
                if ($got -le 0) { throw 'The image ended early while writing.' }
                $diskStream.Write($buffer, 0, $got)
                $written += $got
                $percent = [int](100 * $written / $IsoLength)
                if ($percent -ge $lastReportPercent + 10) {
                    Write-LogLine ("  written {0}% ({1:N2} GB)" -f $percent, ($written / 1GB))
                    $lastReportPercent = $percent
                }
            }
            $diskStream.Flush()
        } finally { $diskStream.Dispose(); $isoStream.Dispose() }

        Write-LogLine 'Stick: reading back to verify...'
        $diskStream = New-Object IO.FileStream($physicalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite, $ChunkSizeBytes)
        try { $stickHash = Get-StreamSha256 -Stream $diskStream -LengthBytes $IsoLength } finally { $diskStream.Dispose() }
        if ($stickHash -ne $IsoHash) { throw "Stick: VERIFY FAILED ($stickHash vs $IsoHash). Run the .bat again." }
        Write-LogLine 'Stick: DONE. Contents verified identical to the installer image.'
    }
    finally {
        try { Set-Disk -Number $diskNumber -IsOffline $false } catch { Write-LogLine "Stick: note, could not bring the disk back online: $($_.Exception.Message)" }
    }
}


$exitCode = 1
try {
    Write-LogLine "Log file: $LogPath"
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Not running as Administrator. Start Write-OmarchyCard.bat instead of this file.'
    }

    # Every check below happens before ANY disk is changed.
    $cardDisk = Find-TargetDisk -Label 'Card' -IdFragment $CardUniqueIdFragment -SizeBytes $CardSizeBytes
    $stickDisk = Find-TargetDisk -Label 'Stick' -IdFragment $StickUniqueIdFragment -SizeBytes $StickSizeBytes

    if ($SkipStickBackupCheck) {
        Write-LogLine 'Stick backup check skipped on request (-SkipStickBackupCheck).'
    }
    elseif (-not (Test-Path $StickBackupReportPath) -or -not (Select-String -Path $StickBackupReportPath -Pattern '^problems 0$' -Quiet)) {
        throw "The stick's backup report is missing or shows problems ($StickBackupReportPath). The stick will not be erased."
    }
    else {
        Write-LogLine 'Stick backup verified with zero problems.'
    }

    foreach ($required in @($IsoPath, $FirmwareZipPath, $SetupScriptPath)) {
        if (-not (Test-Path $required)) { throw "Missing file: $required" }
    }
    if ((Get-FileHash -Algorithm SHA256 $FirmwareZipPath).Hash -ne $ExpectedFirmwareZipSha256) { throw 'Firmware zip hash does not match the published value.' }
    Write-LogLine 'Firmware zip hash matches the published SHA-256.'

    $isoLength = (Get-Item $IsoPath).Length
    Write-LogLine ("Hashing the installer image ({0:N2} GB)..." -f ($isoLength / 1GB))
    $isoStream = [IO.File]::OpenRead($IsoPath)
    try { $isoHash = Get-StreamSha256 -Stream $isoStream -LengthBytes $isoLength } finally { $isoStream.Dispose() }
    if ($isoHash -ne $ExpectedIsoSha256) { throw 'Installer image hash does not match the published value.' }
    Write-LogLine 'Installer image hash matches the published SHA-256.'

    Initialize-FirmwareCard -Disk $cardDisk
    Write-InstallerStick -Disk $stickDisk -IsoLength $isoLength -IsoHash $isoHash

    Write-LogLine ("ALL DONE in {0:N1} minutes. Both drives are ready for the Raspberry Pi 4." -f $RunClock.Elapsed.TotalMinutes)
    $exitCode = 0
}
catch {
    Write-LogLine "ERROR: $($_.Exception.Message)"
}

# Keep the window up long enough to read the result, without waiting on a key.
Start-Sleep -Seconds 60
exit $exitCode
