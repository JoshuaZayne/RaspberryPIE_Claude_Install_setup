<#
.SYNOPSIS
    Step 3: prepares the drives a Raspberry Pi 4 needs to install Omarchy.
    Choose what to prepare with -Part:

      Card   (step3a_prepare_sd_card.bat)       the SD card only
      Stick  (step3b_prepare_usb_installer.bat) the USB stick only
      Both   (step3_prepare_drives.bat)         both, the default

      A. The SD card (in a USB card reader): erased, given one small FAT32
         partition holding the Raspberry Pi 4 UEFI firmware (pftf/RPi4) and
         the step 6 setup script, and the rest left EMPTY for Omarchy's
         "free space" install to fill.

      B. The USB stick: erased and given the Omarchy ARM installer image,
         byte for byte, then read back to verify.

.DESCRIPTION
    Why two drives: a Pi 4 cannot boot Omarchy's installer image directly.
    Its built in boot loader only knows the Pi's own boot files, so the card
    carries a UEFI firmware that the Pi starts first; that firmware can then
    boot the Omarchy installer from the USB stick, and later boot Omarchy
    itself from the card.

    Which versions: the ones step 1 downloaded and verified, read from
    downloads\manifest.json. Without a manifest, the built in Omarchy 4.6.0
    and firmware v1.53 values (verified on 2026-12-06) are used.

    Must run as Administrator (raw disk writes need it). Start it with one
    of the three .bat files, which ask for elevation by themselves.

    Safety rules this script follows:
      1. Each drive is found by its exact Windows device ID AND exact size in
         bytes. Disk numbers change between plug ins, so a number alone is
         never trusted. No match means nothing is touched.
      2. A boot or system disk is never touched.
      3. The stick is only erased if the hash verified backup of it reported
         zero problems (unless -SkipStickBackupCheck is given).
      4. The installer image and the firmware zip are checked against their
         verified SHA-256 values before anything is written.
      5. Everything written is read back and compared.
      6. Every step is time limited and the run never asks a question;
         double clicking the .bat file is the go ahead.
      7. A drive this run does not prepare is never looked up or touched.

    Logging (shared_functions.ps1): every run writes, in the logs folder
    beside this script, step3_prepare_<part>_<date>_<time>.log with numbered
    steps (always 1 to 9; steps for the other drive are logged as skipped)
    and their timings, the full disk layout before and after each change,
    every command before it runs, each firmware file with its size and hash,
    write and read speeds with time remaining, full error details, and a
    closing summary of the exact state each drive was left in; plus a
    .terminal.log word for word copy of the window and a .code snapshot of
    every step script with a diff against the previous step 3 run.

    History:
      2026-12-06 03:06: Clear-Disk kept the card's MBR table and the old
      code then failed "The disk has already been initialized". Fixed by
      Clear-DiskToEmptyMbr, which re-reads the disk and handles RAW, MBR and
      GPT. The stick write writes the image's first 4 MiB LAST, so Windows
      has no partition table to mount until every other byte is in place.
      2026-12-06 03:19: creating the drive root G:\ as a folder failed;
      parent folders are now only created when missing.
      2026-12-06 03:32: diskpart's exit code came back empty; diskpart now
      runs through Invoke-ProgramWithTimeLimit.
      2026-12-06 03:36: first fully successful run (card and stick).
#>

<#
    Drive identity parameters. The defaults are the drives used on 2026-12-06
    (the 238 GB SD card in the desktop's card reader, and the 16 GB PNY
    stick). For other drives, read each one's UniqueId and exact Size with:
        Get-Disk | Format-List Number,FriendlyName,UniqueId,Size
    and pass a distinctive piece of the UniqueId plus the exact Size.
#>
param(
    # What to prepare: Card, Stick or Both.
    [ValidateSet('Card', 'Stick', 'Both')]
    [string]$Part = 'Both',
    # A piece of the SD card's Windows UniqueId (here: the reader's "&1" slot).
    [string]$CardUniqueIdFragment = '000000001532&1',
    # The SD card's exact size in bytes.
    [long]$CardSizeBytes = 256003538944,
    # A piece of the installer stick's Windows UniqueId.
    [string]$StickUniqueIdFragment = '07038A0CB63A9934',
    # The installer stick's exact size in bytes.
    [long]$StickSizeBytes = 15510536192,
    # The step2_verify_backup.py report for the stick's backup; must say "problems 0".
    [string]$StickBackupReportPath = 'C:\Users\ohjos\Archive\PNY_16GB_USB_backup_2026-12-06_023004.verify_report.txt',
    # Only for a stick that holds nothing worth keeping: skip the backup gate.
    [switch]$SkipStickBackupCheck
)

$ErrorActionPreference = 'Stop'
$RunName = "step3_prepare_$($Part.ToLower())"
$ScriptPathForLog = $PSCommandPath
$TotalSteps = 9
$WholeRunTimeLimit = [TimeSpan]::FromMinutes(60)
. (Join-Path $PSScriptRoot 'shared_functions.ps1')

$DoCard = $Part -in @('Card', 'Both')
$DoStick = $Part -in @('Stick', 'Both')

# ---------------------------------------------------------------------------
# Which files to write: from step 1's manifest when there is one, otherwise
# the built in values verified on 2026-12-06.
# ---------------------------------------------------------------------------
$ManifestPath = Join-Path $PSScriptRoot 'downloads\manifest.json'
if (Test-Path -LiteralPath $ManifestPath) {
    $manifest = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
    $VersionSource = "step 1 manifest ($ManifestPath, made $($manifest.created))"
    $OmarchyVersion = $manifest.omarchy.version
    $IsoPath = $manifest.omarchy.iso_path
    $ExpectedIsoSha256 = "$($manifest.omarchy.iso_sha256)".ToUpper()
    $FirmwareVersion = $manifest.firmware.version
    $FirmwareZipPath = $manifest.firmware.zip_path
    $ExpectedFirmwareZipSha256 = "$($manifest.firmware.zip_sha256)".ToUpper()
} else {
    $VersionSource = 'built in values (no step 1 manifest yet; run step1_download_and_verify.bat to get the newest)'
    $OmarchyVersion = '4.6.0'
    # Original desktop path: C:\Users\ohjos\Downloads\omarchy-4.6.0-aarch64\omarchy-4.6.0-aarch64.iso
    $IsoPath = Find-ExistingPath @(
        'C:\Users\ohjos\Downloads\omarchy-4.6.0-aarch64\omarchy-4.6.0-aarch64.iso',
        (Join-Path $env:USERPROFILE 'Downloads\omarchy-4.6.0-aarch64\omarchy-4.6.0-aarch64.iso'),
        (Join-Path $PSScriptRoot 'downloads\omarchy-4.6.0-aarch64\omarchy-4.6.0-aarch64.iso'))
    $ExpectedIsoSha256 = 'C0A0414DC6F56CD7C2E05F7FAC3EAB8D60CFDB3282F2E184374417527E999272'
    $FirmwareVersion = 'v1.53'
    # Original desktop path: C:\Users\ohjos\Downloads\RPi4_UEFI_Firmware_v1.53\RPi4_UEFI_Firmware_v1.53.zip
    $FirmwareZipPath = Find-ExistingPath @(
        'C:\Users\ohjos\Downloads\RPi4_UEFI_Firmware_v1.53\RPi4_UEFI_Firmware_v1.53.zip',
        (Join-Path $env:USERPROFILE 'Downloads\RPi4_UEFI_Firmware_v1.53\RPi4_UEFI_Firmware_v1.53.zip'),
        (Join-Path $PSScriptRoot 'downloads\RPi4_UEFI_Firmware_v1.53\RPi4_UEFI_Firmware_v1.53.zip'))
    $ExpectedFirmwareZipSha256 = 'CA9973E2A7A546B3DF871CFB7382E656829114B6DFA424F40DC67CC90A217D88'
}

# The first boot setup script (Ollama, a 1B model, VS Code), copied onto the
# card's firmware partition so the Pi can reach it after Omarchy installs.
$SetupScriptPath = Join-Path $PSScriptRoot 'step6_pi_setup.sh'

# Firmware partition size. The firmware is about 7 MB; 512 MB leaves room
# and matches what Raspberry Pi OS uses for its own boot partition.
$FirmwarePartitionSizeBytes = 512MB
$ChunkSizeBytes = 4MB

# What each drive looks like right now, in plain words. Updated as the run
# goes, and printed in the closing summary whether the run worked or not.
$script:CardState = if ($DoCard) { 'not touched' } else { 'not part of this run (not touched)' }
$script:StickState = if ($DoStick) { 'not touched' } else { 'not part of this run (not touched)' }


function Write-RunHeader {
    <#
    .SYNOPSIS
        Logs the run's environment, what this run prepares, where the
        versions come from, every input file with its size and date, the
        parameters, and the code snapshot with its diff.
    #>
    Write-RunEnvironment -Title "Omarchy Pi 4 step 3: prepare drives (part: $Part)"
    Write-LogLine "  Prepares: $(if ($DoCard) { 'SD card' })$(if ($DoCard -and $DoStick) { ' and ' })$(if ($DoStick) { 'USB stick' })"
    Write-LogLine "  Versions from: $VersionSource"
    Write-LogLine "  Omarchy $OmarchyVersion, firmware $FirmwareVersion"
    Write-LogLine '  Inputs:'
    foreach ($inputPath in @($IsoPath, $FirmwareZipPath, $SetupScriptPath, $StickBackupReportPath)) {
        if ($inputPath -and (Test-Path -LiteralPath $inputPath)) {
            $item = Get-Item -LiteralPath $inputPath
            Write-LogBlock @(("{0}  ({1:N0} bytes, modified {2:yyyy-MM-dd HH:mm:ss})" -f $item.FullName, $item.Length, $item.LastWriteTime))
        } else {
            Write-LogBlock @("$inputPath  (NOT FOUND)")
        }
    }
    Write-LogLine ("  Parameters: part {0}; card id '{1}' size {2:N0}; stick id '{3}' size {4:N0}; skip backup check {5}" -f `
        $Part, $CardUniqueIdFragment, $CardSizeBytes, $StickUniqueIdFragment, $StickSizeBytes, [bool]$SkipStickBackupCheck)
    Save-CodeSnapshot -PreviousRunPatterns @('step3_prepare_*.code', 'omarchy_pi_prepare_*.code')
}


function Write-DiskSnapshot {
    <#
    .SYNOPSIS
        Logs a disk's full current layout: identity, partition style, status,
        and every partition and volume on it.

    .DESCRIPTION
        Written before and after every change to a disk, so the log shows
        exactly what each command did, and where things stood if a step
        failed halfway. A partition without a drive letter is shown as
        "none" (Windows reports its letter as a NUL character).
    #>
    param([int]$DiskNumber, [string]$Moment)
    try {
        $disk = Get-Disk -Number $DiskNumber
        Write-LogLine ("  Disk {0} {1}: {2}, style {3}, {4}, offline {5}, read only {6}, {7:N2} GB, allocated {8:N2} GB" -f `
            $DiskNumber, $Moment, $disk.FriendlyName, $disk.PartitionStyle, $disk.OperationalStatus, `
            $disk.IsOffline, $disk.IsReadOnly, ($disk.Size / 1GB), ($disk.AllocatedSize / 1GB))
        $partitions = @(Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue)
        if ($partitions.Count -eq 0) { Write-LogBlock @('(no partitions)'); return }
        foreach ($partition in $partitions) {
            $typeText = if ($disk.PartitionStyle -eq 'GPT') { "GPT type $($partition.GptType)" } else { 'MBR type 0x{0:X2}' -f [int]$partition.MbrType }
            $letterText = if ($partition.DriveLetter -and [int][char]$partition.DriveLetter -ne 0) { "$($partition.DriveLetter):" } else { 'none' }
            $volumeText = ''
            try {
                $volume = $partition | Get-Volume -ErrorAction Stop
                $volumeText = (", volume {0} '{1}' {2:N2} GB free of {3:N2} GB" -f $volume.FileSystem, $volume.FileSystemLabel, ($volume.SizeRemaining / 1GB), ($volume.Size / 1GB))
            } catch { $volumeText = ', no readable volume' }
            Write-LogBlock @(("partition {0}: letter {1}, start {2:N0} bytes, size {3:N2} GB, {4}, active {5}{6}" -f `
                $partition.PartitionNumber, $letterText, $partition.Offset, ($partition.Size / 1GB), $typeText, $partition.IsActive, $volumeText))
        }
    } catch {
        Write-LogLine "  Disk $DiskNumber $Moment`: could not read its layout ($($_.Exception.Message))" -Color DarkYellow
    }
}


function Find-TargetDisk {
    <#
    .SYNOPSIS
        Returns the one disk whose device ID contains IdFragment and whose
        size is exactly SizeBytes, or throws. Refuses boot and system disks.
        Logs every USB disk seen, so a mismatch is easy to diagnose.
    #>
    param([string]$Label, [string]$IdFragment, [long]$SizeBytes)
    $matchingDisks = @(Get-Disk | Where-Object {
        $_.UniqueId -like "*$IdFragment*" -and $_.Size -eq $SizeBytes -and $_.BusType -eq 'USB'
    })
    if ($matchingDisks.Count -ne 1) {
        Write-LogLine "  USB disks Windows sees right now:"
        Write-LogBlock @(Get-Disk | Where-Object BusType -eq 'USB' | ForEach-Object { "disk $($_.Number): $($_.FriendlyName), $($_.Size) bytes, id $($_.UniqueId)" })
        throw "$Label`: expected exactly one disk with id containing '$IdFragment' and size $SizeBytes bytes, found $($matchingDisks.Count). Is it plugged in?"
    }
    $disk = $matchingDisks[0]
    if ($disk.IsBoot -or $disk.IsSystem) { throw "$Label`: the matched disk is a boot or system disk. Refusing." }
    Write-LogLine ("  {0}: disk {1}, {2}, {3:N0} bytes, id {4}" -f $Label, $disk.Number, $disk.FriendlyName, $disk.Size, $disk.UniqueId)
    return $disk
}


function Invoke-DiskpartScript {
    <#
    .SYNOPSIS
        Runs diskpart with the given commands, with a two minute limit, and
        logs both the commands and diskpart's full output.

    .DESCRIPTION
        Used for the one thing PowerShell's storage commands cannot do: set
        an MBR partition's type byte to 0xEF (EFI), which the Pi 4 UEFI
        firmware's instructions require for booting.

        Runs through Invoke-ProgramWithTimeLimit, which reads the exit code
        from the process it started itself. The 2026-12-06 03:32 run used
        Start-Process -PassThru with a timed WaitForExit, which in Windows
        PowerShell 5.1 often returns an EMPTY exit code: diskpart had printed
        "DiskPart successfully set the partition ID." yet the check "empty is
        not 0" failed the step. The caller also re-reads the partition type
        afterward, so success is proven by the disk itself, not only by the
        exit code.
    #>
    param([string[]]$Commands)
    $scriptFile = Join-Path $LogFolder "$($RunName)_$($Timestamp)_diskpart.txt"
    Set-Content -Path $scriptFile -Value $Commands -Encoding ASCII
    Write-RunCommand ("diskpart /s with: " + ($Commands -join ' ; '))
    $result = Invoke-ProgramWithTimeLimit -FilePath 'diskpart.exe' -Arguments "/s `"$scriptFile`"" -TimeLimitSeconds 120
    Set-Content -Path "$scriptFile.out" -Value $result.Output -Encoding UTF8
    Write-LogBlock (($result.Output -split "`r?`n") | ForEach-Object { "diskpart: $_" })
    if ("$($result.Error)".Trim()) { Write-LogBlock (($result.Error -split "`r?`n") | ForEach-Object { "diskpart error output: $_" }) }
    Write-LogLine "  diskpart exit code: $($result.ExitCode)"
    if ($result.ExitCode -ne 0) { throw "diskpart failed with exit code $($result.ExitCode)." }
}


function Clear-DiskToEmptyMbr {
    <#
    .SYNOPSIS
        Leaves a disk with an EMPTY MBR partition table, whatever it started
        with, and proves it by re-reading the disk.

    .DESCRIPTION
        Windows' Clear-Disk behaves differently by disk: on some it leaves the
        disk RAW (no table), on others it keeps the MBR table and only removes
        the partitions. The 2026-12-06 03:06 run failed by assuming RAW. This
        re-reads the disk after each change and handles RAW, MBR and GPT.
    #>
    param([int]$DiskNumber, [string]$Label)
    $disk = Get-Disk -Number $DiskNumber
    $partitionCount = @(Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue).Count
    if ($disk.PartitionStyle -ne 'RAW' -and $partitionCount -gt 0) {
        Write-RunCommand "Clear-Disk -Number $DiskNumber -RemoveData -RemoveOEM -Confirm:`$false   ($partitionCount partitions on it)"
        Clear-Disk -Number $DiskNumber -RemoveData -RemoveOEM -Confirm:$false
        Start-Sleep -Seconds 2
    } else {
        Write-LogLine "  $Label`: no partitions to remove (style $($disk.PartitionStyle))."
    }
    Update-Disk -Number $DiskNumber
    $disk = Get-Disk -Number $DiskNumber
    Write-LogLine "  $Label`: after erase Windows reports style $($disk.PartitionStyle)."
    switch ($disk.PartitionStyle) {
        'RAW' {
            Write-RunCommand "Initialize-Disk -Number $DiskNumber -PartitionStyle MBR"
            Initialize-Disk -Number $DiskNumber -PartitionStyle MBR
        }
        'GPT' {
            Write-RunCommand "Set-Disk -Number $DiskNumber -PartitionStyle MBR"
            Set-Disk -Number $DiskNumber -PartitionStyle MBR
        }
        'MBR' { Write-LogLine "  $Label`: already an MBR table, keeping it." }
        default { throw "$Label`: unexpected partition style '$($disk.PartitionStyle)' after erase." }
    }
    Update-Disk -Number $DiskNumber
    $disk = Get-Disk -Number $DiskNumber
    $partitionCount = @(Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue).Count
    if ($disk.PartitionStyle -ne 'MBR' -or $partitionCount -ne 0) {
        throw "$Label`: expected an empty MBR disk, found style $($disk.PartitionStyle) with $partitionCount partitions."
    }
    Write-LogLine "  $Label`: confirmed empty MBR disk." -Color Green
}


function Initialize-FirmwareCard {
    <#
    .SYNOPSIS
        Part A (steps 5 to 8): erases the SD card and makes the Pi 4 UEFI
        firmware partition, leaving the rest of the card unallocated for
        Omarchy.
    #>
    param($Disk)
    $diskNumber = $Disk.Number

    Start-LogStep 5 'SD card: erase to an empty MBR table'
    Write-DiskSnapshot -DiskNumber $diskNumber -Moment 'before erase'
    $script:CardState = 'erase started (contents may be gone)'
    Clear-DiskToEmptyMbr -DiskNumber $diskNumber -Label 'Card'
    $script:CardState = 'erased, empty MBR table, no firmware yet'
    Write-DiskSnapshot -DiskNumber $diskNumber -Moment 'after erase'

    Start-LogStep 6 'SD card: create and format the 512 MB firmware partition'
    Write-RunCommand "New-Partition -DiskNumber $diskNumber -Size $FirmwarePartitionSizeBytes -MbrType FAT32 -IsActive -AssignDriveLetter"
    $partition = New-Partition -DiskNumber $diskNumber -Size $FirmwarePartitionSizeBytes -MbrType FAT32 -IsActive -AssignDriveLetter
    Start-Sleep -Seconds 3
    $partition = Get-Partition -DiskNumber $diskNumber -PartitionNumber $partition.PartitionNumber
    if (-not $partition.DriveLetter -or [int][char]$partition.DriveLetter -eq 0) {
        Write-RunCommand "Add-PartitionAccessPath -DiskNumber $diskNumber -PartitionNumber $($partition.PartitionNumber) -AssignDriveLetter"
        Add-PartitionAccessPath -DiskNumber $diskNumber -PartitionNumber $partition.PartitionNumber -AssignDriveLetter
        Start-Sleep -Seconds 2
        $partition = Get-Partition -DiskNumber $diskNumber -PartitionNumber $partition.PartitionNumber
    }
    Write-RunCommand "Format-Volume -DriveLetter $($partition.DriveLetter) -FileSystem FAT32 -NewFileSystemLabel RPI4UEFI"
    Format-Volume -Partition $partition -FileSystem FAT32 -NewFileSystemLabel 'RPI4UEFI' -Confirm:$false -Force | Out-Null
    $driveRoot = "$($partition.DriveLetter):\"
    $script:CardState = "firmware partition created and formatted at $driveRoot, firmware not copied yet"
    Write-DiskSnapshot -DiskNumber $diskNumber -Moment 'after format'

    Start-LogStep 7 "SD card: unpack the UEFI firmware $FirmwareVersion and setup script, verify every file"
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($FirmwareZipPath)
    $fileCount = 0
    $byteCount = [long]0
    try {
        foreach ($entry in $zip.Entries) {
            Assert-WithinTimeLimit
            $destination = Join-Path $driveRoot $entry.FullName
            if ($entry.FullName.EndsWith('/')) { New-Item -ItemType Directory -Force $destination | Out-Null; continue }
            # Create the file's folder only if it is missing. For files at the
            # top of the zip the folder is the drive root (G:\), and asking
            # New-Item to create a drive root fails with "The path is not of a
            # legal form" (the 2026-12-06 03:19 run stopped here).
            $parentFolder = Split-Path $destination
            if (-not (Test-Path -LiteralPath $parentFolder)) { New-Item -ItemType Directory -Force $parentFolder | Out-Null }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destination, $true)
            $entryStream = $entry.Open()
            try { $zipHash = Get-StreamSha256 -Stream $entryStream -LengthBytes $entry.Length } finally { $entryStream.Dispose() }
            $cardHash = Get-FileSha256 -Path $destination
            if ($zipHash -ne $cardHash) { throw "Firmware file $($entry.FullName) did not copy correctly (zip $zipHash, card $cardHash)." }
            Write-LogBlock @(("OK  {0,-40} {1,10:N0} bytes  sha256 {2}" -f $entry.FullName, $entry.Length, $cardHash.Substring(0, 16)))
            $fileCount++
            $byteCount += $entry.Length
        }
    } finally { $zip.Dispose() }
    $setupDestination = Join-Path $driveRoot 'step6_pi_setup.sh'
    Copy-Item -LiteralPath $SetupScriptPath -Destination $setupDestination -Force
    $setupHash = Get-FileSha256 -Path $SetupScriptPath
    if ($setupHash -ne (Get-FileSha256 -Path $setupDestination)) { throw 'Setup script did not copy correctly.' }
    Write-LogBlock @(("OK  {0,-40} {1,10:N0} bytes  sha256 {2}" -f 'step6_pi_setup.sh', (Get-Item -LiteralPath $setupDestination).Length, $setupHash.Substring(0, 16)))
    Write-LogLine ("  Card: {0} firmware files ({1:N0} bytes) plus the setup script copied and verified by hash." -f $fileCount, $byteCount) -Color Green
    $script:CardState = 'firmware copied and verified; partition type not yet set to 0xEF'

    Start-LogStep 8 'SD card: set the firmware partition type to EFI (0xEF)'
    Invoke-DiskpartScript -Commands @("select disk $diskNumber", 'select partition 1', 'set id=ef override')
    Update-Disk -Number $diskNumber
    $finalPartition = Get-Partition -DiskNumber $diskNumber -PartitionNumber 1
    $finalType = [int]$finalPartition.MbrType
    if ($finalType -ne 0xEF) { throw ('Partition type is 0x{0:X2} after diskpart, expected 0xEF.' -f $finalType) }
    Write-DiskSnapshot -DiskNumber $diskNumber -Moment 'final'
    $unallocatedGigabytes = ($Disk.Size - $FirmwarePartitionSizeBytes) / 1GB
    $script:CardState = ("READY: 512 MB firmware partition (type 0xEF, firmware {0}), {1:N1} GB left empty for Omarchy" -f $FirmwareVersion, $unallocatedGigabytes)
    Write-LogLine "  Card: $($script:CardState)" -Color Green
}


function Write-InstallerStick {
    <#
    .SYNOPSIS
        Part B (step 9): copies the Omarchy installer image byte for byte onto
        the USB stick, then reads it back and compares hashes.

    .DESCRIPTION
        The image's first 4 MiB (its partition tables) is written LAST. Until
        then the stick has an empty partition table, so Windows has nothing
        to mount and cannot lock any of the sectors being written. This works
        whether or not Windows lets the removable stick be taken offline.
    #>
    param($Disk, [long]$IsoLength, [string]$IsoHash)
    $diskNumber = $Disk.Number
    if ($IsoLength -ge $Disk.Size) { throw 'Stick: the image is larger than the stick.' }

    Start-LogStep 9 "USB stick: erase, write the Omarchy $OmarchyVersion installer, read back and verify"
    Write-DiskSnapshot -DiskNumber $diskNumber -Moment 'before erase'
    $script:StickState = 'erase started (old contents may be gone)'
    Clear-DiskToEmptyMbr -DiskNumber $diskNumber -Label 'Stick'
    $script:StickState = 'erased, empty MBR table, image not written yet'
    Write-DiskSnapshot -DiskNumber $diskNumber -Moment 'after erase'

    $tookOffline = $false
    try {
        Write-RunCommand "Set-Disk -Number $diskNumber -IsOffline `$true   (optional; removable disks often refuse)"
        Set-Disk -Number $diskNumber -IsOffline $true
        $tookOffline = $true
        Write-LogLine '  Stick: taken offline.'
    } catch {
        Write-LogLine "  Stick: Windows would not take it offline ($("$($_.Exception.Message)".Trim())). Continuing; the first-chunk-last write order does not need it." -Color DarkYellow
    }

    try {
        $physicalPath = "\\.\PhysicalDrive$diskNumber"
        $firstChunkLength = [int][Math]::Min([long]$ChunkSizeBytes, $IsoLength)
        Write-RunCommand "raw write of $IsoPath ($IsoLength bytes) to $physicalPath, bytes $firstChunkLength onward first, first $firstChunkLength bytes last"
        $isoStream = [IO.File]::OpenRead($IsoPath)
        $diskStream = New-Object IO.FileStream($physicalPath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::ReadWrite, $ChunkSizeBytes, [IO.FileOptions]::WriteThrough)
        $script:StickState = 'image write in progress (stick not usable until this finishes)'
        try {
            $buffer = New-Object byte[] $ChunkSizeBytes
            $clock = [Diagnostics.Stopwatch]::StartNew()
            $nextReportPercent = 5

            # Everything after the first chunk, in order.
            [void]$isoStream.Seek($firstChunkLength, [IO.SeekOrigin]::Begin)
            [void]$diskStream.Seek($firstChunkLength, [IO.SeekOrigin]::Begin)
            $written = [long]$firstChunkLength
            while ($written -lt $IsoLength) {
                Assert-WithinTimeLimit
                $got = $isoStream.Read($buffer, 0, $buffer.Length)
                if ($got -le 0) { throw "The image ended early at byte $written while writing." }
                try { $diskStream.Write($buffer, 0, $got) }
                catch { throw "Write failed at stick byte $written ($([Math]::Round($written / 1GB, 2)) GB): $($_.Exception.Message)" }
                $written += $got
                if ((100.0 * $written / $IsoLength) -ge $nextReportPercent) {
                    Write-ProgressLine -Label 'write' -DoneBytes $written -TotalBytes $IsoLength -Clock $clock
                    $nextReportPercent += 5
                }
            }

            # Now the first chunk, which holds the partition tables.
            [void]$isoStream.Seek(0, [IO.SeekOrigin]::Begin)
            [void]$diskStream.Seek(0, [IO.SeekOrigin]::Begin)
            $got = $isoStream.Read($buffer, 0, $firstChunkLength)
            if ($got -ne $firstChunkLength) { throw "Could only read $got of the first $firstChunkLength image bytes." }
            $diskStream.Write($buffer, 0, $got)
            $diskStream.Flush()
            Write-LogLine ("  Stick: first {0:N0} bytes (partition tables) written last. Write took {1:mm\:ss}." -f $firstChunkLength, $clock.Elapsed) -Color Green
        } finally { $diskStream.Dispose(); $isoStream.Dispose() }
        $script:StickState = 'image written, not yet verified'

        Write-LogLine '  Stick: reading back to verify...'
        $diskStream = New-Object IO.FileStream($physicalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite, $ChunkSizeBytes)
        try { $stickHash = Get-StreamSha256 -Stream $diskStream -LengthBytes $IsoLength -ProgressLabel 'verify' } finally { $diskStream.Dispose() }
        Write-LogLine "  Stick hash: $stickHash"
        Write-LogLine "  Image hash: $IsoHash"
        if ($stickHash -ne $IsoHash) {
            $script:StickState = 'image written but VERIFY FAILED: do not use; run the .bat again'
            throw 'Stick: read back hash does not match the image.'
        }
        $script:StickState = "READY: Omarchy $OmarchyVersion installer written and verified byte for byte"
        Write-LogLine "  Stick: $($script:StickState)" -Color Green
    }
    finally {
        if ($tookOffline) {
            try { Write-RunCommand "Set-Disk -Number $diskNumber -IsOffline `$false"; Set-Disk -Number $diskNumber -IsOffline $false }
            catch { Write-LogLine "  Stick: could not bring it back online: $($_.Exception.Message)" -Color DarkYellow }
        }
        Start-Sleep -Seconds 2
        Update-Disk -Number $diskNumber -ErrorAction SilentlyContinue
        Write-DiskSnapshot -DiskNumber $diskNumber -Moment 'final'
    }
}


# ===========================================================================
# The run
# ===========================================================================

$exitCode = 1
try {
    Write-RunHeader

    Start-LogStep 1 'Check Administrator rights'
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Not running as Administrator. Start one of the step3 .bat files instead of this file.'
    }
    Write-LogLine '  Running as Administrator.'

    Start-LogStep 2 "Find the drive(s) for this run ($Part)"
    if ($DoCard) {
        $cardDisk = Find-TargetDisk -Label 'Card' -IdFragment $CardUniqueIdFragment -SizeBytes $CardSizeBytes
        Write-DiskSnapshot -DiskNumber $cardDisk.Number -Moment 'at start'
    } else { Write-LogLine '  Card: not part of this run, not looked up.' }
    if ($DoStick) {
        $stickDisk = Find-TargetDisk -Label 'Stick' -IdFragment $StickUniqueIdFragment -SizeBytes $StickSizeBytes
        Write-DiskSnapshot -DiskNumber $stickDisk.Number -Moment 'at start'
    } else { Write-LogLine '  Stick: not part of this run, not looked up.' }

    if ($DoStick) {
        Start-LogStep 3 "Check the stick's backup report"
        if ($SkipStickBackupCheck) {
            Write-LogLine '  Skipped on request (-SkipStickBackupCheck).' -Color DarkYellow
        }
        elseif (-not (Test-Path -LiteralPath $StickBackupReportPath) -or -not (Select-String -LiteralPath $StickBackupReportPath -Pattern '^problems 0$' -Quiet)) {
            throw "The stick's backup report is missing or shows problems ($StickBackupReportPath). The stick will not be erased."
        }
        else {
            Write-LogBlock (Get-Content -LiteralPath $StickBackupReportPath -TotalCount 4)
            Write-LogLine '  Stick backup verified with zero problems.' -Color Green
        }
    } else {
        Write-StepSkipped 3 "Check the stick's backup report" 'the stick is not part of this run'
    }

    Start-LogStep 4 'Verify the files this run writes against their verified SHA-256 values'
    if (-not (Test-Path -LiteralPath $SetupScriptPath)) { throw "Missing file: $SetupScriptPath" }
    if ($DoCard) {
        if (-not (Test-Path -LiteralPath $FirmwareZipPath)) { throw "Missing firmware zip: $FirmwareZipPath (run step 1)." }
        $firmwareHash = Get-FileSha256 -Path $FirmwareZipPath
        Write-LogLine "  Firmware zip $FirmwareVersion`: $firmwareHash"
        if ($firmwareHash -ne $ExpectedFirmwareZipSha256) { throw "Firmware zip hash does not match the expected $ExpectedFirmwareZipSha256." }
        Write-LogLine '  Firmware zip matches.' -Color Green
    } else { Write-LogLine '  Firmware zip: not needed for this run.' }
    if ($DoStick) {
        if (-not (Test-Path -LiteralPath $IsoPath)) { throw "Missing installer image: $IsoPath (run step 1)." }
        $isoLength = (Get-Item -LiteralPath $IsoPath).Length
        $isoHash = Get-FileSha256 -Path $IsoPath -ProgressLabel 'hash image'
        Write-LogLine "  Installer image $OmarchyVersion`: $isoHash"
        if ($isoHash -ne $ExpectedIsoSha256) { throw "Installer image hash does not match the expected $ExpectedIsoSha256." }
        Write-LogLine '  Installer image matches.' -Color Green
    } else { Write-LogLine '  Installer image: not needed for this run.' }

    if ($DoCard) {
        Initialize-FirmwareCard -Disk $cardDisk
    } else {
        foreach ($skipped in @(@(5, 'SD card: erase to an empty MBR table'), @(6, 'SD card: create and format the firmware partition'),
                               @(7, 'SD card: unpack the UEFI firmware and setup script'), @(8, 'SD card: set the partition type to EFI (0xEF)'))) {
            Write-StepSkipped $skipped[0] $skipped[1] 'the SD card is not part of this run'
        }
    }
    if ($DoStick) {
        Write-InstallerStick -Disk $stickDisk -IsoLength $isoLength -IsoHash $isoHash
    } else {
        Write-StepSkipped 9 'USB stick: write the installer' 'the USB stick is not part of this run'
    }

    $exitCode = 0
}
catch {
    Write-ErrorDetail -ErrorRecord $_
}
finally {
    if ($script:StepClock) { Write-LogLine ("    (step took {0:N1} s)" -f $script:StepClock.Elapsed.TotalSeconds) -Color DarkGray }
    Write-LogLine ''
    Write-LogLine '================ SUMMARY ================' -Color Cyan
    $doneText = switch ($Part) { 'Card' { 'ALL DONE, SD card ready for the Raspberry Pi 4' } 'Stick' { 'ALL DONE, USB installer ready' } default { 'ALL DONE, both drives ready for the Raspberry Pi 4' } }
    Write-LogLine ("Result: {0}" -f $(if ($exitCode -eq 0) { $doneText } else { 'FAILED, see the ERROR section above' })) -Color $(if ($exitCode -eq 0) { 'Green' } else { 'Red' })
    Write-LogLine "SD card:   $($script:CardState)"
    Write-LogLine "USB stick: $($script:StickState)"
    Write-LogLine ("Total time: {0:mm\:ss}" -f $RunClock.Elapsed)
    Write-LogLine "Log file: $LogPath"
    if ($TranscriptStarted) { Write-LogLine "Terminal copy: $TerminalLogPath" }
    Write-LogLine 'This window closes in 60 seconds.'
    Stop-RunLogging
}

# Keep the window up long enough to read the result, without waiting on a key.
Start-Sleep -Seconds 60
exit $exitCode
