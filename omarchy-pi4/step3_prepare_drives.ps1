<#
.SYNOPSIS
    Prepares the two drives a Raspberry Pi 4 needs to install Omarchy:

      A. The SD card (in a USB card reader): erased, given one small FAT32
         partition holding the Raspberry Pi 4 UEFI firmware (pftf/RPi4
         v1.53) and the first boot setup script, and the rest left EMPTY for
         Omarchy's "free space" install to fill.

      B. The USB stick: erased and given the Omarchy 4.6.0 ARM installer
         image, byte for byte, then read back to verify.

.DESCRIPTION
    Why two drives: a Pi 4 cannot boot Omarchy's installer image directly.
    Its built in boot loader only knows the Pi's own boot files, so the card
    carries a UEFI firmware that the Pi starts first; that firmware can then
    boot the Omarchy installer from the USB stick, and later boot Omarchy
    itself from the card.

    Must run as Administrator (raw disk writes need it). Start it with
    step3_prepare_drives.bat, which asks for elevation by itself.

    Safety rules this script follows:
      1. Each drive is found by its exact Windows device ID AND exact size in
         bytes. Disk numbers change between plug ins, so a number alone is
         never trusted. No match means nothing is touched.
      2. A boot or system disk is never touched.
      3. The stick is only erased if the hash verified backup of it reported
         zero problems (unless -SkipStickBackupCheck is given).
      4. The installer image and the firmware zip are checked against their
         published SHA-256 values before anything is written.
      5. Everything written is read back and compared.
      6. Every step is time limited and the run never asks a question;
         double clicking the .bat file is the go ahead.

    Logging: every run writes logs\omarchy_pi_prepare_<date>_<time>.log, in
    the logs folder beside this script (diskpart's commands and output go
    there too). It records numbered steps and their timings, the full disk
    layout before and after each change, every storage command before it runs, each
    firmware file with its size and hash, write and read speeds with time
    remaining, full error details (type, script line, stack, inner errors),
    and a closing summary of the exact state each drive was left in.

    History:
      2026-12-06 03:06: the first run stopped with "The disk has already been
      initialized": Clear-Disk had removed the card's partitions but kept its
      MBR table, and the script then tried to initialize it again. The card
      step now re-reads the disk after erasing and handles RAW, MBR and GPT.
      The stick step no longer depends on taking a removable disk offline
      (Windows often refuses); it writes the image's first 4 MiB LAST, so the
      stick carries no partition table Windows could mount until every other
      byte is in place.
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
    # The step2_verify_backup.py report for the stick's backup; must say "problems 0".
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
$SetupScriptPath = Join-Path $PSScriptRoot 'step6_pi_setup.sh'

# Firmware partition size. The firmware is about 6 MB; 512 MB leaves room
# and matches what Raspberry Pi OS uses for its own boot partition.
$FirmwarePartitionSizeBytes = 512MB

$ChunkSizeBytes = 4MB
$WholeRunTimeLimit = [TimeSpan]::FromMinutes(60)
$TotalSteps = 9

$Timestamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
# Every log goes in its own folder, omarchy-pi4\logs, created if missing.
$LogFolder = Join-Path $PSScriptRoot 'logs'
New-Item -ItemType Directory -Force $LogFolder | Out-Null
$LogPath = Join-Path $LogFolder "omarchy_pi_prepare_$Timestamp.log"

# A second log that is a word for word copy of everything the window shows,
# including any PowerShell error or warning text that does not pass through
# Write-LogLine. PowerShell's transcript feature writes it as the run goes.
$TerminalLogPath = Join-Path $LogFolder "omarchy_pi_prepare_$Timestamp.terminal.log"
$TranscriptStarted = $false
try { Start-Transcript -Path $TerminalLogPath -IncludeInvocationHeader | Out-Null; $TranscriptStarted = $true }
catch { Write-Host "Note: could not start the terminal transcript: $($_.Exception.Message)" }
$RunClock = [Diagnostics.Stopwatch]::StartNew()

# What each drive looks like right now, in plain words. Updated as the run
# goes, and printed in the closing summary whether the run worked or not, so
# the log always says exactly what was and was not changed.
$script:CardState = 'not touched'
$script:StickState = 'not touched'
$script:CurrentStep = 'starting'
$script:StepClock = $null


# ===========================================================================
# Logging helpers
# ===========================================================================

function Write-LogLine {
    <#
    .SYNOPSIS
        Prints one time stamped line to the window and appends it to the log
        file, so the run can be checked afterward even if the window closed.
    #>
    param([string]$Message, [ConsoleColor]$Color = [ConsoleColor]::Gray)
    $line = '{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $Message
    Write-Host $line -ForegroundColor $Color
    Add-Content -Path $LogPath -Value $line -Encoding UTF8
}


function Write-LogBlock {
    <#
    .SYNOPSIS
        Writes several lines indented under the previous log line, for
        tables such as a disk's partition list.
    #>
    param([string[]]$Lines)
    foreach ($line in @($Lines)) { if ("$line".Trim()) { Write-LogLine "    $line" -Color DarkGray } }
}


function Start-LogStep {
    <#
    .SYNOPSIS
        Marks the start of a numbered step ("STEP 3 of 9: ..."), closing the
        previous one with its duration.
    #>
    param([int]$Number, [string]$Title)
    if ($script:StepClock) {
        Write-LogLine ("    (step took {0:N1} s)" -f $script:StepClock.Elapsed.TotalSeconds) -Color DarkGray
    }
    $script:CurrentStep = "STEP $Number of $TotalSteps`: $Title"
    $script:StepClock = [Diagnostics.Stopwatch]::StartNew()
    Write-LogLine ''
    Write-LogLine $script:CurrentStep -Color Cyan
}


function Write-RunCommand {
    <#
    .SYNOPSIS
        Logs a storage command BEFORE it runs, so a failure always shows the
        exact command that was being attempted.
    #>
    param([string]$CommandText)
    Write-LogLine "  RUN: $CommandText" -Color Yellow
}


function Write-DiskSnapshot {
    <#
    .SYNOPSIS
        Logs a disk's full current layout: identity, partition style, status,
        and every partition and volume on it.

    .DESCRIPTION
        Written before and after every change to a disk, so the log shows
        exactly what each command did, and where things stood if a step
        failed halfway.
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
            $volumeText = ''
            try {
                $volume = $partition | Get-Volume -ErrorAction Stop
                $volumeText = (", volume {0} '{1}' {2:N2} GB free of {3:N2} GB" -f $volume.FileSystem, $volume.FileSystemLabel, ($volume.SizeRemaining / 1GB), ($volume.Size / 1GB))
            } catch { $volumeText = ', no readable volume' }
            Write-LogBlock @(("partition {0}: letter '{1}', start {2:N0} bytes, size {3:N2} GB, {4}, active {5}{6}" -f `
                $partition.PartitionNumber, $partition.DriveLetter, $partition.Offset, ($partition.Size / 1GB), $typeText, $partition.IsActive, $volumeText))
        }
    } catch {
        Write-LogLine "  Disk $DiskNumber $Moment`: could not read its layout ($($_.Exception.Message))" -Color DarkYellow
    }
}


function Write-ErrorDetail {
    <#
    .SYNOPSIS
        Logs everything known about a failure: the step it happened in, the
        message, the exception type and every inner exception, the error id,
        the script line and its text, and the PowerShell call stack.
    #>
    param($ErrorRecord)
    Write-LogLine ''
    Write-LogLine "ERROR in $($script:CurrentStep)" -Color Red
    Write-LogLine "  Message: $("$($ErrorRecord.Exception.Message)".Trim())" -Color Red
    $exception = $ErrorRecord.Exception
    $depth = 0
    while ($exception) {
        Write-LogLine ("  Exception{0}: {1}" -f $(if ($depth) { " (inner $depth)" } else { '' }), $exception.GetType().FullName) -Color Red
        if ($depth -gt 0) { Write-LogLine "    $("$($exception.Message)".Trim())" -Color Red }
        if ($exception.PSObject.Properties['HResult']) { Write-LogLine ('    HResult: 0x{0:X8}' -f $exception.HResult) -Color DarkRed }
        $exception = $exception.InnerException
        $depth++
    }
    Write-LogLine "  Category: $($ErrorRecord.CategoryInfo)" -Color DarkRed
    Write-LogLine "  Error id: $($ErrorRecord.FullyQualifiedErrorId)" -Color DarkRed
    if ($ErrorRecord.InvocationInfo) {
        Write-LogLine ("  Script line {0}: {1}" -f $ErrorRecord.InvocationInfo.ScriptLineNumber, "$($ErrorRecord.InvocationInfo.Line)".Trim()) -Color DarkRed
    }
    if ($ErrorRecord.ScriptStackTrace) {
        Write-LogLine '  Call stack:' -Color DarkRed
        Write-LogBlock ($ErrorRecord.ScriptStackTrace -split "`r?`n")
    }
}


function Write-RunHeader {
    <#
    .SYNOPSIS
        Logs who, where and with what this run happened: machine, Windows and
        PowerShell versions, account, script location and its git commit, and
        every input file with its size and date.
    #>
    Write-LogLine "Omarchy Pi 4 drive preparation, run $Timestamp"
    Write-LogLine "  Log file: $LogPath"
    Write-LogLine ("  Terminal copy: {0}" -f $(if ($TranscriptStarted) { $TerminalLogPath } else { 'NOT recording (transcript failed to start)' }))
    Write-LogLine "  Script: $PSCommandPath"
    $gitResult = Invoke-ProgramWithTimeLimit -FilePath 'git' -Arguments "-C `"$PSScriptRoot`" log -1 --format=%h_%cd --date=iso" -TimeLimitSeconds 10
    $commitText = if ($gitResult.ExitCode -eq 0 -and $gitResult.Output.Trim()) { $gitResult.Output.Trim() } else { 'unknown (not in a git checkout, or git not found)' }
    Write-LogLine "  Script git commit: $commitText"
    Write-LogLine ("  Machine: {0}, Windows {1}, PowerShell {2}" -f $env:COMPUTERNAME, [Environment]::OSVersion.Version, $PSVersionTable.PSVersion)
    Write-LogLine ("  Account: {0}\{1}" -f $env:USERDOMAIN, $env:USERNAME)
    Write-LogLine '  Inputs:'
    foreach ($inputPath in @($IsoPath, $FirmwareZipPath, $SetupScriptPath, $StickBackupReportPath)) {
        if ($inputPath -and (Test-Path $inputPath)) {
            $item = Get-Item $inputPath
            Write-LogBlock @(("{0}  ({1:N0} bytes, modified {2:yyyy-MM-dd HH:mm:ss})" -f $item.FullName, $item.Length, $item.LastWriteTime))
        } else {
            Write-LogBlock @("$inputPath  (NOT FOUND)")
        }
    }
    Write-LogLine ("  Parameters: card id '{0}' size {1:N0}; stick id '{2}' size {3:N0}; skip backup check {4}" -f `
        $CardUniqueIdFragment, $CardSizeBytes, $StickUniqueIdFragment, $StickSizeBytes, [bool]$SkipStickBackupCheck)
    Save-CodeSnapshot
}


function Invoke-ProgramWithTimeLimit {
    <#
    .SYNOPSIS
        Runs a program with a hard time limit and returns its standard output,
        standard error and exit code, without letting either reach the window.

    .DESCRIPTION
        Both output streams are read in the background while the program
        runs, so a program printing a lot (such as a long git diff) can never
        fill its pipe and hang. A program still running at the limit is
        stopped. Exit code -1 means it could not start or was stopped.
    #>
    param([string]$FilePath, [string]$Arguments, [int]$TimeLimitSeconds = 20)
    $result = @{ Output = ''; Error = ''; ExitCode = -1 }
    try {
        $process = New-Object Diagnostics.Process
        $process.StartInfo.FileName = $FilePath
        $process.StartInfo.Arguments = $Arguments
        $process.StartInfo.UseShellExecute = $false
        $process.StartInfo.RedirectStandardOutput = $true
        $process.StartInfo.RedirectStandardError = $true
        $process.StartInfo.CreateNoWindow = $true
        [void]$process.Start()
        $outputTask = $process.StandardOutput.ReadToEndAsync()
        $errorTask = $process.StandardError.ReadToEndAsync()
        if ($process.WaitForExit($TimeLimitSeconds * 1000)) {
            $result.Output = $outputTask.Result
            $result.Error = $errorTask.Result
            $result.ExitCode = $process.ExitCode
        } else {
            $process.Kill()
            $result.Error = "stopped after $TimeLimitSeconds seconds"
        }
    } catch { $result.Error = $_.Exception.Message }
    return $result
}


function Save-CodeSnapshot {
    <#
    .SYNOPSIS
        Saves an exact copy of every step script beside this run's log and
        logs what changed in the code since the previous run.

    .DESCRIPTION
        Each run gets a folder logs\omarchy_pi_prepare_<date>_<time>.code
        holding the .ps1, .bat, .sh and .py exactly as they were when the run
        started. The log then shows:
          1. each file's size and SHA-256, so two runs can be compared at a
             glance;
          2. any uncommitted git changes in the step scripts (git status);
          3. a line by line diff of every file that differs from the copy
             saved by the previous run, so the log records what was changed
             between one attempt and the next.
    #>
    $codeFileNames = @('step3_prepare_drives.ps1', 'step3_prepare_drives.bat', 'step6_pi_setup.sh', 'step2_verify_backup.py')
    $snapshotFolder = Join-Path $LogFolder "omarchy_pi_prepare_$Timestamp.code"
    New-Item -ItemType Directory -Force $snapshotFolder | Out-Null
    Write-LogLine "  Code snapshot: $snapshotFolder"
    foreach ($fileName in $codeFileNames) {
        $sourcePath = Join-Path $PSScriptRoot $fileName
        if (-not (Test-Path -LiteralPath $sourcePath)) { Write-LogBlock @("$fileName  (NOT FOUND)"); continue }
        Copy-Item -LiteralPath $sourcePath -Destination $snapshotFolder -Force
        $item = Get-Item -LiteralPath $sourcePath
        $hash = (Get-FileSha256 -Path $sourcePath)
        Write-LogBlock @(("{0,-26} {1,8:N0} bytes  sha256 {2}" -f $fileName, $item.Length, $hash))
    }

    $statusResult = Invoke-ProgramWithTimeLimit -FilePath 'git' -Arguments "-C `"$PSScriptRoot`" status --porcelain -- ." -TimeLimitSeconds 15
    if ($statusResult.ExitCode -eq 0) {
        $changedLines = @($statusResult.Output -split "`r?`n" | Where-Object { $_.Trim() -and $_ -notmatch 'logs/' })
        if ($changedLines.Count -eq 0) { Write-LogLine '  Git: step scripts match the commit above (no uncommitted changes).' }
        else { Write-LogLine '  Git: uncommitted changes in this folder:'; Write-LogBlock $changedLines }
    } else {
        Write-LogLine "  Git: status not available ($($statusResult.Error.Trim()))"
    }

    # The newest earlier snapshot folder is the previous run's code.
    $previousFolder = Get-ChildItem -LiteralPath $LogFolder -Directory -Filter 'omarchy_pi_prepare_*.code' |
        Where-Object { $_.FullName -ne $snapshotFolder } | Sort-Object Name | Select-Object -Last 1
    if (-not $previousFolder) { Write-LogLine '  Code changes since previous run: none to compare (first run with a code snapshot).'; return }
    Write-LogLine "  Code changes since previous run ($($previousFolder.Name)):"
    $anyChange = $false
    foreach ($fileName in $codeFileNames) {
        $oldPath = Join-Path $previousFolder.FullName $fileName
        $newPath = Join-Path $snapshotFolder $fileName
        if (-not (Test-Path -LiteralPath $newPath)) { continue }
        if (-not (Test-Path -LiteralPath $oldPath)) { Write-LogBlock @("$fileName  (new since the previous run)"); $anyChange = $true; continue }
        if ((Get-FileSha256 -Path $oldPath) -eq (Get-FileSha256 -Path $newPath)) { continue }
        $anyChange = $true
        $diffResult = Invoke-ProgramWithTimeLimit -FilePath 'git' -Arguments "diff --no-index --no-color -U2 `"$oldPath`" `"$newPath`"" -TimeLimitSeconds 20
        if ($diffResult.Output) {
            Write-LogLine "    ---- $fileName changed:"
            foreach ($diffLine in ($diffResult.Output -split "`r?`n")) { Write-LogLine "    | $diffLine" -Color DarkGray }
        } else {
            Write-LogBlock @("$fileName changed (git diff unavailable: $($diffResult.Error.Trim())); compare the two .code folders")
        }
    }
    if (-not $anyChange) { Write-LogBlock @('no code changes') }
}


# ===========================================================================
# Work helpers
# ===========================================================================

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
        Hashes exactly LengthBytes bytes from the start of an open stream,
        logging progress every 10 percent when a label is given.

    .DESCRIPTION
        Reading a fixed length matters when hashing a disk after writing an
        image to it: the disk is larger than the image, and only the written
        span should match.
    #>
    param([IO.Stream]$Stream, [long]$LengthBytes, [string]$ProgressLabel = '')
    $hasher = [Security.Cryptography.SHA256]::Create()
    $buffer = New-Object byte[] $ChunkSizeBytes
    $remaining = $LengthBytes
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $nextReportPercent = 10
    while ($remaining -gt 0) {
        Assert-WithinTimeLimit
        $want = [int][Math]::Min([long]$buffer.Length, $remaining)
        $got = $Stream.Read($buffer, 0, $want)
        if ($got -le 0) { throw "Stream ended with $remaining bytes still expected." }
        [void]$hasher.TransformBlock($buffer, 0, $got, $null, 0)
        $remaining -= $got
        if ($ProgressLabel) {
            $done = $LengthBytes - $remaining
            $percent = 100.0 * $done / $LengthBytes
            if ($percent -ge $nextReportPercent) {
                Write-ProgressLine -Label $ProgressLabel -DoneBytes $done -TotalBytes $LengthBytes -Clock $clock
                $nextReportPercent += 10
            }
        }
    }
    [void]$hasher.TransformFinalBlock($buffer, 0, 0)
    return ([BitConverter]::ToString($hasher.Hash) -replace '-', '')
}


function Get-FileSha256 {
    <#
    .SYNOPSIS
        Returns a file's SHA-256 as upper case hex, using .NET directly.

    .DESCRIPTION
        Used instead of Get-FileHash so the script needs no particular
        PowerShell module to be loadable (a Windows PowerShell started from
        PowerShell 7 can fail to find Get-FileHash).
    #>
    param([string]$Path)
    $stream = [IO.File]::OpenRead($Path)
    try { return Get-StreamSha256 -Stream $stream -LengthBytes $stream.Length } finally { $stream.Dispose() }
}


function Write-ProgressLine {
    <#
    .SYNOPSIS
        Logs one progress line: percent, amount done, average speed, time
        spent and estimated time left.
    #>
    param([string]$Label, [long]$DoneBytes, [long]$TotalBytes, [Diagnostics.Stopwatch]$Clock)
    $seconds = [Math]::Max($Clock.Elapsed.TotalSeconds, 0.001)
    $bytesPerSecond = $DoneBytes / $seconds
    $secondsLeft = if ($bytesPerSecond -gt 0) { ($TotalBytes - $DoneBytes) / $bytesPerSecond } else { 0 }
    Write-LogLine ("  {0} {1,3:N0}%  {2:N2} of {3:N2} GB  {4:N1} MB/s  elapsed {5:mm\:ss}  left about {6:mm\:ss}" -f `
        $Label, (100.0 * $DoneBytes / $TotalBytes), ($DoneBytes / 1GB), ($TotalBytes / 1GB), ($bytesPerSecond / 1MB), `
        $Clock.Elapsed, [TimeSpan]::FromSeconds($secondsLeft))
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
    $scriptFile = Join-Path $LogFolder "omarchy_diskpart_$Timestamp.txt"
    Set-Content -Path $scriptFile -Value $Commands -Encoding ASCII
    Write-RunCommand ("diskpart /s with: " + ($Commands -join ' ; '))
    $result = Invoke-ProgramWithTimeLimit -FilePath 'diskpart.exe' -Arguments "/s `"$scriptFile`"" -TimeLimitSeconds 120
    Set-Content -Path "$scriptFile.out" -Value $result.Output -Encoding UTF8
    Write-LogBlock (($result.Output -split "`r?`n") | ForEach-Object { "diskpart: $_" })
    if ($result.Error.Trim()) { Write-LogBlock (($result.Error -split "`r?`n") | ForEach-Object { "diskpart error output: $_" }) }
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
        Part A: erases the SD card and makes the Pi 4 UEFI firmware partition,
        leaving the rest of the card unallocated for Omarchy.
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
    if (-not $partition.DriveLetter -or $partition.DriveLetter -eq [char]0) {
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

    Start-LogStep 7 'SD card: unpack the UEFI firmware and setup script, verify every file'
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
            $cardHash = (Get-FileSha256 -Path $destination)
            if ($zipHash -ne $cardHash) { throw "Firmware file $($entry.FullName) did not copy correctly (zip $zipHash, card $cardHash)." }
            Write-LogBlock @(("OK  {0,-40} {1,10:N0} bytes  sha256 {2}" -f $entry.FullName, $entry.Length, $cardHash.Substring(0, 16)))
            $fileCount++
            $byteCount += $entry.Length
        }
    } finally { $zip.Dispose() }
    $setupDestination = Join-Path $driveRoot 'step6_pi_setup.sh'
    Copy-Item -Path $SetupScriptPath -Destination $setupDestination -Force
    $setupHash = (Get-FileSha256 -Path $SetupScriptPath)
    if ($setupHash -ne (Get-FileSha256 -Path $setupDestination)) { throw 'Setup script did not copy correctly.' }
    Write-LogBlock @(("OK  {0,-40} {1,10:N0} bytes  sha256 {2}" -f 'step6_pi_setup.sh', (Get-Item $setupDestination).Length, $setupHash.Substring(0, 16)))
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
    $script:CardState = ("READY: 512 MB firmware partition (type 0xEF), {0:N1} GB left empty for Omarchy" -f $unallocatedGigabytes)
    Write-LogLine "  Card: $($script:CardState)" -Color Green
}


function Write-InstallerStick {
    <#
    .SYNOPSIS
        Part B: copies the Omarchy installer image byte for byte onto the USB
        stick, then reads it back and compares hashes.

    .DESCRIPTION
        The image's first 4 MiB (its partition tables) is written LAST. Until
        then the stick has an empty partition table, so Windows has nothing
        to mount and cannot lock any of the sectors being written. This works
        whether or not Windows lets the removable stick be taken offline.
    #>
    param($Disk, [long]$IsoLength, [string]$IsoHash)
    $diskNumber = $Disk.Number
    if ($IsoLength -ge $Disk.Size) { throw 'Stick: the image is larger than the stick.' }

    Start-LogStep 9 'USB stick: erase, write the installer image, read back and verify'
    Write-DiskSnapshot -DiskNumber $diskNumber -Moment 'before erase'
    $script:StickState = 'erase started (old files may be gone; backup is on C:)'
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
        Write-LogLine "  Stick: Windows would not take it offline ($($_.Exception.Message.Trim())). Continuing; the first-chunk-last write order does not need it." -Color DarkYellow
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
                $percent = 100.0 * $written / $IsoLength
                if ($percent -ge $nextReportPercent) {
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
        $script:StickState = 'READY: Omarchy 4.6.0 installer written and verified byte for byte'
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
        throw 'Not running as Administrator. Start step3_prepare_drives.bat instead of this file.'
    }
    Write-LogLine '  Running as Administrator.'

    Start-LogStep 2 'Find the SD card and the USB stick'
    $cardDisk = Find-TargetDisk -Label 'Card' -IdFragment $CardUniqueIdFragment -SizeBytes $CardSizeBytes
    $stickDisk = Find-TargetDisk -Label 'Stick' -IdFragment $StickUniqueIdFragment -SizeBytes $StickSizeBytes
    Write-DiskSnapshot -DiskNumber $cardDisk.Number -Moment 'at start'
    Write-DiskSnapshot -DiskNumber $stickDisk.Number -Moment 'at start'

    Start-LogStep 3 "Check the stick's backup report"
    if ($SkipStickBackupCheck) {
        Write-LogLine '  Skipped on request (-SkipStickBackupCheck).' -Color DarkYellow
    }
    elseif (-not (Test-Path $StickBackupReportPath) -or -not (Select-String -Path $StickBackupReportPath -Pattern '^problems 0$' -Quiet)) {
        throw "The stick's backup report is missing or shows problems ($StickBackupReportPath). The stick will not be erased."
    }
    else {
        Write-LogBlock (Get-Content $StickBackupReportPath -TotalCount 4)
        Write-LogLine '  Stick backup verified with zero problems.' -Color Green
    }

    Start-LogStep 4 'Verify the downloads against their published SHA-256 values'
    foreach ($required in @($IsoPath, $FirmwareZipPath, $SetupScriptPath)) {
        if (-not (Test-Path $required)) { throw "Missing file: $required" }
    }
    $firmwareHash = (Get-FileSha256 -Path $FirmwareZipPath)
    Write-LogLine "  Firmware zip: $firmwareHash"
    if ($firmwareHash -ne $ExpectedFirmwareZipSha256) { throw "Firmware zip hash does not match the published $ExpectedFirmwareZipSha256." }
    Write-LogLine '  Firmware zip matches the published SHA-256.' -Color Green
    $isoLength = (Get-Item $IsoPath).Length
    $isoStream = [IO.File]::OpenRead($IsoPath)
    try { $isoHash = Get-StreamSha256 -Stream $isoStream -LengthBytes $isoLength -ProgressLabel 'hash image' } finally { $isoStream.Dispose() }
    Write-LogLine "  Installer image: $isoHash"
    if ($isoHash -ne $ExpectedIsoSha256) { throw "Installer image hash does not match the published $ExpectedIsoSha256." }
    Write-LogLine '  Installer image matches the published SHA-256.' -Color Green

    Initialize-FirmwareCard -Disk $cardDisk
    Write-InstallerStick -Disk $stickDisk -IsoLength $isoLength -IsoHash $isoHash

    $exitCode = 0
}
catch {
    Write-ErrorDetail -ErrorRecord $_
}
finally {
    if ($script:StepClock) { Write-LogLine ("    (step took {0:N1} s)" -f $script:StepClock.Elapsed.TotalSeconds) -Color DarkGray }
    Write-LogLine ''
    Write-LogLine '================ SUMMARY ================' -Color Cyan
    Write-LogLine ("Result: {0}" -f $(if ($exitCode -eq 0) { 'ALL DONE, both drives ready for the Raspberry Pi 4' } else { 'FAILED, see the ERROR section above' })) -Color $(if ($exitCode -eq 0) { 'Green' } else { 'Red' })
    Write-LogLine "SD card:   $($script:CardState)"
    Write-LogLine "USB stick: $($script:StickState)"
    Write-LogLine ("Total time: {0:mm\:ss}" -f $RunClock.Elapsed)
    Write-LogLine "Log file: $LogPath"
    if ($TranscriptStarted) { Write-LogLine "Terminal copy: $TerminalLogPath" }
    Write-LogLine 'This window closes in 60 seconds.'
    if ($TranscriptStarted) { try { Stop-Transcript | Out-Null } catch { } }
}

# Keep the window up long enough to read the result, without waiting on a key.
Start-Sleep -Seconds 60
exit $exitCode
