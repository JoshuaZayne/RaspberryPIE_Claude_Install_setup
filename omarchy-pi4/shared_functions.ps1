<#
.SYNOPSIS
    Functions shared by the Omarchy Pi 4 step scripts (step 1 and step 3):
    logging, the terminal transcript, the per run code snapshot, running
    programs with a time limit, hashing, and progress lines.

.DESCRIPTION
    Load it at the top of a step script, AFTER setting $RunName, with:

        $RunName = 'step1_download_and_verify'
        . (Join-Path $PSScriptRoot 'shared_functions.ps1')

    Loading it (dot sourcing) runs the setup block at the bottom of this
    file in the step script's own scope, which creates:

        $Timestamp        2026-12-06_031851 style run time
        $LogFolder        <omarchy-pi4>\logs, created if missing
        $LogPath          logs\<RunName>_<Timestamp>.log
        $TerminalLogPath  logs\<RunName>_<Timestamp>.terminal.log
        $RunClock         stopwatch for the whole run
        $TranscriptStarted  whether the word for word window copy is on

    Keeping these in one file means every step logs the same way, and a fix
    here fixes every step at once.
#>


function Find-ExistingPath {
    <#
    .SYNOPSIS
        Returns the first candidate path that exists, or the first candidate
        if none do (so a later "Missing file" message names a real place).

    .DESCRIPTION
        The same scripts run from the desktop, the laptop or a repo copy on a
        USB drive, and files may sit in a different folder on each. Looping
        over candidates keeps every known location instead of replacing one
        hardcoded path with another.
    #>
    param([string[]]$Candidates)
    foreach ($candidate in $Candidates) { if ($candidate -and (Test-Path -LiteralPath $candidate)) { return $candidate } }
    return $Candidates[0]
}


function Write-LogLine {
    <#
    .SYNOPSIS
        Prints time stamped lines to the window and appends them to the log
        file, so a run can be checked afterward even if the window closed.

    .DESCRIPTION
        A message containing line breaks is split, and every piece gets its
        own time stamp. (On 2026-12-06 a Windows error with an "Activity ID"
        on a second line landed in the log without a time stamp.) Any other
        control character is shown as "?" so the log stays plain text (a
        partition without a drive letter reports its letter as a NUL byte,
        which made tools treat the 03:36 log as a binary file).
    #>
    param([string]$Message, [ConsoleColor]$Color = [ConsoleColor]::Gray)
    $stamp = Get-Date -Format 'HH:mm:ss'
    foreach ($piece in ("$Message" -split "`r?`n")) {
        $line = '{0}  {1}' -f $stamp, ($piece -replace '[\x00-\x08\x0B\x0C\x0E-\x1F]', '?')
        Write-Host $line -ForegroundColor $Color
        Add-Content -Path $LogPath -Value $line -Encoding UTF8
    }
}


function Write-LogBlock {
    <#
    .SYNOPSIS
        Writes several lines indented under the previous log line, for
        tables such as a disk's partition list. Blank lines are skipped.
    #>
    param([string[]]$Lines)
    foreach ($line in @($Lines)) { if ("$line".Trim()) { Write-LogLine "    $line" -Color DarkGray } }
}


function Start-LogStep {
    <#
    .SYNOPSIS
        Marks the start of a numbered step ("STEP 3 of 9: ..."), closing the
        previous one with its duration. Uses $TotalSteps from the step script.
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


function Write-StepSkipped {
    <#
    .SYNOPSIS
        Logs a numbered step that this run deliberately does not do (for
        example the USB stick steps in a card only run), so step numbers stay
        the same in every log and nothing looks silently missing.
    #>
    param([int]$Number, [string]$Title, [string]$Reason)
    Start-LogStep $Number $Title
    Write-LogLine "  Skipped: $Reason" -Color DarkYellow
}


function Write-RunCommand {
    <#
    .SYNOPSIS
        Logs a command BEFORE it runs, so a failure always shows the exact
        command that was being attempted.
    #>
    param([string]$CommandText)
    Write-LogLine "  RUN: $CommandText" -Color Yellow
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


function Write-RunEnvironment {
    <#
    .SYNOPSIS
        Logs who, where and with what a run happened: log locations, script,
        its git commit, machine, Windows and PowerShell versions, account.
    #>
    param([string]$Title)
    Write-LogLine "$Title, run $Timestamp"
    Write-LogLine "  Log file: $LogPath"
    Write-LogLine ("  Terminal copy: {0}" -f $(if ($TranscriptStarted) { $TerminalLogPath } else { 'NOT recording (transcript failed to start)' }))
    Write-LogLine "  Script: $ScriptPathForLog"
    $gitResult = Invoke-ProgramWithTimeLimit -FilePath 'git' -Arguments "-C `"$PSScriptRoot`" log -1 --format=%h_%cd --date=iso" -TimeLimitSeconds 10
    $commitText = if ($gitResult.ExitCode -eq 0 -and $gitResult.Output.Trim()) { $gitResult.Output.Trim() } else { 'unknown (not in a git checkout, or git not found)' }
    Write-LogLine "  Script git commit: $commitText"
    Write-LogLine ("  Machine: {0}, Windows {1}, PowerShell {2}" -f $env:COMPUTERNAME, [Environment]::OSVersion.Version, $PSVersionTable.PSVersion)
    Write-LogLine ("  Account: {0}\{1}" -f $env:USERDOMAIN, $env:USERNAME)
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
        The exit code comes from the process this function started itself,
        which is reliable (Start-Process -PassThru with a timed wait often
        returns an empty exit code in Windows PowerShell 5.1).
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
        $process.StartInfo.RedirectStandardInput = $true
        $process.StartInfo.CreateNoWindow = $true
        [void]$process.Start()
        # Close the program's input at once: nothing it runs may wait for a
        # person to type, and some programs (gpg) warn when input is missing.
        $process.StandardInput.Close()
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
        logs what changed in the code since the previous run of this step.

    .DESCRIPTION
        Each run gets a folder logs\<RunName>_<Timestamp>.code holding every
        step script exactly as it was when the run started. The log shows:
          1. each file's size and SHA-256;
          2. any uncommitted git changes in the omarchy-pi4 folder;
          3. a line by line diff of every file that differs from the copy
             saved by the previous run whose folder name matches one of
             PreviousRunPatterns.
    #>
    param([string[]]$PreviousRunPatterns)
    $codeFileNames = @('shared_functions.ps1', 'step1_download_and_verify.ps1', 'step1_download_and_verify.bat',
        'step2_verify_backup.py', 'step3_prepare_drives.ps1', 'step3_prepare_drives.bat',
        'step3a_prepare_sd_card.bat', 'step3b_prepare_usb_installer.bat', 'step6_pi_setup.sh')
    $snapshotFolder = Join-Path $LogFolder "$($RunName)_$Timestamp.code"
    New-Item -ItemType Directory -Force $snapshotFolder | Out-Null
    Write-LogLine "  Code snapshot: $snapshotFolder"
    foreach ($fileName in $codeFileNames) {
        $sourcePath = Join-Path $PSScriptRoot $fileName
        if (-not (Test-Path -LiteralPath $sourcePath)) { Write-LogBlock @("$fileName  (NOT FOUND)"); continue }
        Copy-Item -LiteralPath $sourcePath -Destination $snapshotFolder -Force
        $item = Get-Item -LiteralPath $sourcePath
        Write-LogBlock @(("{0,-34} {1,8:N0} bytes  sha256 {2}" -f $fileName, $item.Length, (Get-FileSha256 -Path $sourcePath)))
    }

    $statusResult = Invoke-ProgramWithTimeLimit -FilePath 'git' -Arguments "-C `"$PSScriptRoot`" status --porcelain -- ." -TimeLimitSeconds 15
    if ($statusResult.ExitCode -eq 0) {
        $changedLines = @($statusResult.Output -split "`r?`n" | Where-Object { $_.Trim() -and $_ -notmatch 'logs/' -and $_ -notmatch 'downloads/' })
        if ($changedLines.Count -eq 0) { Write-LogLine '  Git: step scripts match the commit above (no uncommitted changes).' }
        else { Write-LogLine '  Git: uncommitted changes in this folder:'; Write-LogBlock $changedLines }
    } else {
        Write-LogLine "  Git: status not available ($("$($statusResult.Error)".Trim()))"
    }

    $previousFolder = $null
    foreach ($pattern in $PreviousRunPatterns) {
        $candidates = Get-ChildItem -LiteralPath $LogFolder -Directory -Filter $pattern -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -ne $snapshotFolder }
        foreach ($candidate in $candidates) {
            if (-not $previousFolder -or $candidate.LastWriteTime -gt $previousFolder.LastWriteTime) { $previousFolder = $candidate }
        }
    }
    if (-not $previousFolder) { Write-LogLine '  Code changes since previous run: none to compare (no earlier code snapshot for this step).'; return }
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
            foreach ($diffLine in ($diffResult.Output -split "`r?`n")) {
                $stamp = Get-Date -Format 'HH:mm:ss'
                $line = "$stamp      | $diffLine"
                Write-Host $line -ForegroundColor DarkGray
                Add-Content -Path $LogPath -Value $line -Encoding UTF8
            }
        } else {
            Write-LogBlock @("$fileName changed (git diff unavailable: $("$($diffResult.Error)".Trim())); compare the two .code folders")
        }
    }
    if (-not $anyChange) { Write-LogBlock @('no code changes') }
}


function Assert-WithinTimeLimit {
    <#
    .SYNOPSIS
        Throws once the whole run passes $WholeRunTimeLimit (set by the step
        script), so a stuck device or download ends the run instead of
        leaving it waiting forever.
    #>
    if ($RunClock.Elapsed -gt $WholeRunTimeLimit) {
        throw "Stopped: the run passed its $($WholeRunTimeLimit.TotalMinutes) minute limit."
    }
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
        $Label, (100.0 * $DoneBytes / [Math]::Max($TotalBytes, 1)), ($DoneBytes / 1GB), ($TotalBytes / 1GB), ($bytesPerSecond / 1MB), `
        $Clock.Elapsed, [TimeSpan]::FromSeconds($secondsLeft))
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
    $buffer = New-Object byte[] (4MB)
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
            if ((100.0 * $done / $LengthBytes) -ge $nextReportPercent) {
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
        Used instead of Get-FileHash so the scripts need no particular
        PowerShell module to be loadable (a Windows PowerShell started from
        PowerShell 7 can fail to find Get-FileHash).
    #>
    param([string]$Path, [string]$ProgressLabel = '')
    $stream = [IO.File]::OpenRead($Path)
    try { return Get-StreamSha256 -Stream $stream -LengthBytes $stream.Length -ProgressLabel $ProgressLabel } finally { $stream.Dispose() }
}


function Stop-RunLogging {
    <#
    .SYNOPSIS
        Ends the word for word window copy (the transcript) cleanly.
    #>
    if ($TranscriptStarted) { try { Stop-Transcript | Out-Null } catch { } }
}


# ===========================================================================
# Setup, run in the step script's scope when this file is loaded.
# ===========================================================================

if (-not $RunName) { throw 'Set $RunName before loading shared_functions.ps1.' }
$Timestamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
# Every log goes in its own folder, omarchy-pi4\logs, created if missing.
$LogFolder = Join-Path $PSScriptRoot 'logs'
New-Item -ItemType Directory -Force $LogFolder | Out-Null
$LogPath = Join-Path $LogFolder "$($RunName)_$Timestamp.log"
$TerminalLogPath = Join-Path $LogFolder "$($RunName)_$Timestamp.terminal.log"
$RunClock = [Diagnostics.Stopwatch]::StartNew()
$script:CurrentStep = 'starting'
$script:StepClock = $null
# A second log that is a word for word copy of everything the window shows,
# including any PowerShell error or warning text that does not pass through
# Write-LogLine. PowerShell's transcript feature writes it as the run goes.
$TranscriptStarted = $false
try { Start-Transcript -Path $TerminalLogPath -IncludeInvocationHeader | Out-Null; $TranscriptStarted = $true }
catch { Write-Host "Note: could not start the terminal transcript: $($_.Exception.Message)" }
