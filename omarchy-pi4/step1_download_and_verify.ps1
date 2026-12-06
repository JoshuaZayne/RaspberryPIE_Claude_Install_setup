<#
.SYNOPSIS
    Step 1: finds the NEWEST stable Omarchy release and the newest stable
    Raspberry Pi 4 UEFI firmware, downloads both, verifies them, and writes
    downloads\manifest.json for step 3 to use.

.DESCRIPTION
    No Administrator rights needed. Start it with step1_download_and_verify.bat.

    How "newest" is decided:
      1. Omarchy: https://nightly.omarchy.org/stable/latest.json, which
         Omarchy's own release pipeline updates with every release (its
         "version" field), cross checked against the ARM ISO link on
         https://omarchy.org/. The highest version whose ARM image actually
         exists at https://iso.omarchy.org/omarchy-<version>-aarch64.iso wins.
         Only stable releases are considered (no nightly "edge" builds:
         those are unsigned).
      2. Firmware: the newest GitHub release of pftf/RPi4 that is not a
         pre-release and not a release candidate ("-rc").

    How the downloads are verified:
      1. Omarchy ISO: its SHA-256 must equal the published .sha256 file, AND
         its GPG signature (.sig) must be valid and made by Omarchy's signing
         key with the exact pinned fingerprint
         40DFB630FF42BCFFB047046CF0134EE680CAC571. The key is fetched over
         HTTPS from keys.openpgp.org by that fingerprint.
      2. Firmware zip: its SHA-256 must equal the digest GitHub publishes for
         the release asset.

    A copy already on disk (in omarchy-pi4\downloads or the Windows
    Downloads folder) is reused when its size and SHA-256 match, so a 6 GB
    image is not downloaded twice.

    Logs: logs\step1_download_and_verify_<date>_<time>.log, a .terminal.log
    word for word copy of the window, and a .code snapshot of every step
    script with a diff against the previous step 1 run.
#>

param(
    # Only if GPG cannot be found at all: skip the signature check (the
    # SHA-256 check still runs). Logged loudly. Not recommended.
    [switch]$SkipSignatureCheck
)

$ErrorActionPreference = 'Stop'
$RunName = 'step1_download_and_verify'
$ScriptPathForLog = $PSCommandPath
$TotalSteps = 7
$WholeRunTimeLimit = [TimeSpan]::FromMinutes(90)
. (Join-Path $PSScriptRoot 'shared_functions.ps1')

# Windows PowerShell 5.1 does not offer TLS 1.2 by default; the release
# sites require it.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# Omarchy's release signing key (Omarchy <pkgs@omarchy.org>), pinned.
$OmarchySigningKeyFingerprint = '40DFB630FF42BCFFB047046CF0134EE680CAC571'
$DownloadFolder = Join-Path $PSScriptRoot 'downloads'
$ManifestPath = Join-Path $DownloadFolder 'manifest.json'
New-Item -ItemType Directory -Force $DownloadFolder | Out-Null


function Get-WebHeadInfo {
    <#
    .SYNOPSIS
        Asks a web server about a file without downloading it. Returns
        exists (true or false) and its size in bytes when known.
    #>
    param([string]$Url)
    try {
        $response = Invoke-WebRequest -Method Head -Uri $Url -TimeoutSec 30 -UseBasicParsing
        $length = 0
        if ($response.Headers['Content-Length']) { $length = [long]("$($response.Headers['Content-Length'])" -split ',')[0] }
        return @{ Exists = ($response.StatusCode -eq 200); Bytes = $length }
    } catch {
        return @{ Exists = $false; Bytes = 0 }
    }
}


function Save-UrlToFile {
    <#
    .SYNOPSIS
        Downloads a URL to a file with curl.exe (built into Windows 10),
        logging progress every 10 percent, with retries, resume and a hard
        time limit.

    .DESCRIPTION
        curl runs as a separate process; this function checks the growing
        file every 5 seconds to log progress, and stops curl if it passes the
        time limit. A partial file from an earlier attempt is resumed.
    #>
    param([string]$Url, [string]$Path, [long]$ExpectedBytes, [string]$Label, [int]$TimeLimitSeconds = 3600)
    New-Item -ItemType Directory -Force (Split-Path $Path) | Out-Null
    $arguments = "-L --fail -sS --retry 3 --retry-delay 5 --connect-timeout 30 --max-time $TimeLimitSeconds -C - -o `"$Path`" `"$Url`""
    Write-RunCommand "curl.exe $arguments"
    $process = New-Object Diagnostics.Process
    $process.StartInfo.FileName = 'curl.exe'
    $process.StartInfo.Arguments = $arguments
    $process.StartInfo.UseShellExecute = $false
    $process.StartInfo.RedirectStandardError = $true
    $process.StartInfo.RedirectStandardOutput = $true
    $process.StartInfo.CreateNoWindow = $true
    [void]$process.Start()
    $errorTask = $process.StandardError.ReadToEndAsync()
    [void]$process.StandardOutput.ReadToEndAsync()
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $nextReportPercent = 10
    while (-not $process.WaitForExit(5000)) {
        if ($clock.Elapsed.TotalSeconds -gt ($TimeLimitSeconds + 60)) { $process.Kill(); throw "$Label`: download passed its time limit and was stopped." }
        Assert-WithinTimeLimit
        if ($ExpectedBytes -gt 0 -and (Test-Path -LiteralPath $Path)) {
            $done = (Get-Item -LiteralPath $Path).Length
            if ((100.0 * $done / $ExpectedBytes) -ge $nextReportPercent) {
                Write-ProgressLine -Label "download $Label" -DoneBytes $done -TotalBytes $ExpectedBytes -Clock $clock
                $nextReportPercent = [Math]::Floor(100.0 * $done / $ExpectedBytes / 10) * 10 + 10
            }
        }
    }
    $process.WaitForExit()
    $curlErrors = "$($errorTask.Result)".Trim()
    if ($process.ExitCode -ne 0) { throw "$Label`: curl failed with exit code $($process.ExitCode). $curlErrors" }
    $finalBytes = (Get-Item -LiteralPath $Path).Length
    if ($ExpectedBytes -gt 0 -and $finalBytes -ne $ExpectedBytes) { throw "$Label`: downloaded $finalBytes bytes, the server said $ExpectedBytes." }
    Write-LogLine ("  {0}: downloaded {1:N0} bytes in {2:mm\:ss}." -f $Label, $finalBytes, $clock.Elapsed) -Color Green
}


function Find-ReusableCopy {
    <#
    .SYNOPSIS
        Looks for an existing copy of a file whose size and SHA-256 match,
        and returns its path, or nothing.

    .DESCRIPTION
        Checks each candidate folder in order and logs what it found, so the
        log says exactly why a copy was or was not reused.
    #>
    param([string[]]$CandidatePaths, [long]$ExpectedBytes, [string]$ExpectedSha256, [string]$Label)
    foreach ($candidate in $CandidatePaths) {
        if (-not (Test-Path -LiteralPath $candidate)) { continue }
        $size = (Get-Item -LiteralPath $candidate).Length
        if ($ExpectedBytes -gt 0 -and $size -ne $ExpectedBytes) {
            Write-LogLine ("  {0}: found {1}, but its size {2:N0} differs from {3:N0}; not reused." -f $Label, $candidate, $size, $ExpectedBytes)
            continue
        }
        $hash = Get-FileSha256 -Path $candidate -ProgressLabel "check existing $Label"
        if ($hash -eq $ExpectedSha256.ToUpper()) {
            Write-LogLine "  $Label`: reusing $candidate (size and SHA-256 match)." -Color Green
            return $candidate
        }
        Write-LogLine "  $Label`: found $candidate, but its SHA-256 differs; not reused."
    }
    return $null
}


function Find-GpgProgram {
    <#
    .SYNOPSIS
        Finds a gpg.exe and says whether it is the one bundled with Git for
        Windows (an MSYS program, which needs /c/... style paths).
    #>
    $candidates = New-Object System.Collections.Generic.List[string]
    $onPath = Get-Command gpg.exe -ErrorAction SilentlyContinue
    if ($onPath) { $candidates.Add($onPath.Source) }
    $git = Get-Command git.exe -ErrorAction SilentlyContinue
    if ($git) { $candidates.Add((Join-Path (Split-Path (Split-Path $git.Source)) 'usr\bin\gpg.exe')) }
    foreach ($known in @("F:\Josh's Stuff\Git\usr\bin\gpg.exe", 'C:\Program Files\Git\usr\bin\gpg.exe',
                         'C:\Program Files (x86)\GnuPG\bin\gpg.exe', 'C:\Program Files\GnuPG\bin\gpg.exe')) { $candidates.Add($known) }
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) {
            $isMsys = Test-Path -LiteralPath (Join-Path (Split-Path $candidate) 'msys-2.0.dll')
            return @{ Path = $candidate; IsMsys = $isMsys }
        }
    }
    return $null
}


function ConvertTo-GpgPath {
    <#
    .SYNOPSIS
        Turns C:\folder\file into /c/folder/file for Git's bundled (MSYS)
        gpg, which misreads Windows style paths; returns other paths as is.

    .DESCRIPTION
        Found on 2026-12-06: with C:\ or C:/ paths, Git's gpg failed to
        import the key ("General error"); with /c/ paths it worked.
    #>
    param([string]$Path, [bool]$IsMsys)
    if (-not $IsMsys) { return $Path }
    $full = [IO.Path]::GetFullPath($Path)
    return ('/' + $full.Substring(0, 1).ToLower() + $full.Substring(2).Replace('\', '/'))
}


function Test-OmarchySignature {
    <#
    .SYNOPSIS
        Verifies the ISO's GPG signature and requires that it was made by the
        pinned Omarchy key. Throws if anything is wrong.

    .DESCRIPTION
        Uses a keyring of its own in downloads\gnupg, so nothing in the
        user's own GPG setup is touched. The key is fetched over HTTPS from
        keys.openpgp.org by its full fingerprint. GPG's machine readable
        status output must contain "VALIDSIG <pinned fingerprint>". GPG's
        helper programs are stopped afterward so nothing is left running.
    #>
    param([string]$IsoPath, [string]$SignaturePath)
    $gpg = Find-GpgProgram
    if (-not $gpg) { throw 'No gpg.exe found (Git for Windows includes one). Install Git or GnuPG, or rerun with -SkipSignatureCheck.' }
    Write-LogLine "  GPG: $($gpg.Path) ($(if ($gpg.IsMsys) { 'Git for Windows build, using /c/ style paths' } else { 'native Windows build' }))"
    $keyringFolder = Join-Path $DownloadFolder 'gnupg'
    New-Item -ItemType Directory -Force $keyringFolder | Out-Null
    $homeArgument = ConvertTo-GpgPath -Path $keyringFolder -IsMsys $gpg.IsMsys

    $keyFile = Join-Path $keyringFolder 'omarchy_signing_key.asc'
    $keyUrl = "https://keys.openpgp.org/vks/v1/by-fingerprint/$OmarchySigningKeyFingerprint"
    Write-RunCommand "download signing key $keyUrl"
    Invoke-WebRequest -Uri $keyUrl -OutFile $keyFile -TimeoutSec 30 -UseBasicParsing
    Write-LogLine ("  Signing key file: {0:N0} bytes" -f (Get-Item $keyFile).Length)

    try {
        # Success is judged by gpg's machine readable IMPORT_OK line naming the
        # pinned fingerprint, not by the exit code: on 2026-12-06 the key
        # imported fine but gpg still exited 2 because its helper gpg-agent
        # could not start in a window-less process, and importing a public
        # key does not need gpg-agent at all.
        $import = Invoke-ProgramWithTimeLimit -FilePath $gpg.Path -Arguments "--homedir `"$homeArgument`" --batch --status-fd 1 --import `"$(ConvertTo-GpgPath -Path $keyFile -IsMsys $gpg.IsMsys)`"" -TimeLimitSeconds 60
        Write-LogBlock (("$($import.Output)" -split "`r?`n") | Where-Object { $_ -match 'IMPORT' } | ForEach-Object { "gpg status: $_" })
        Write-LogBlock (("$($import.Error)" -split "`r?`n") | ForEach-Object { $_ })
        Write-LogLine "  gpg import exit code: $($import.ExitCode)"
        if (-not (("$($import.Output)" -split "`r?`n") | Where-Object { $_ -match "^\[GNUPG:\] IMPORT_OK \d+ $OmarchySigningKeyFingerprint$" })) {
            throw "gpg did not import Omarchy's signing key $OmarchySigningKeyFingerprint (exit $($import.ExitCode))."
        }

        $verifyArguments = "--homedir `"$homeArgument`" --batch --status-fd 1 --verify `"$(ConvertTo-GpgPath -Path $SignaturePath -IsMsys $gpg.IsMsys)`" `"$(ConvertTo-GpgPath -Path $IsoPath -IsMsys $gpg.IsMsys)`""
        Write-RunCommand "gpg $verifyArguments"
        $verify = Invoke-ProgramWithTimeLimit -FilePath $gpg.Path -Arguments $verifyArguments -TimeLimitSeconds 300
        Write-LogBlock (("$($verify.Output)" -split "`r?`n") | Where-Object { $_ -match 'GOODSIG|VALIDSIG|BADSIG|ERRSIG|EXPKEYSIG|REVKEYSIG|NO_PUBKEY' } | ForEach-Object { "gpg status: $_" })
        Write-LogBlock (("$($verify.Error)" -split "`r?`n") | ForEach-Object { $_ })
        Write-LogLine "  gpg verify exit code: $($verify.ExitCode)"
        $validLine = ("$($verify.Output)" -split "`r?`n") | Where-Object { $_ -match "^\[GNUPG:\] VALIDSIG $OmarchySigningKeyFingerprint " }
        # The proof is VALIDSIG with the pinned fingerprint and no bad or
        # failed signature line. The exit code is logged but not required to
        # be 0, for the same gpg-agent reason as the import above.
        $badLine = ("$($verify.Output)" -split "`r?`n") | Where-Object { $_ -match '^\[GNUPG:\] (BADSIG|ERRSIG|EXPKEYSIG|REVKEYSIG) ' }
        if (-not $validLine -or $badLine) {
            throw "The ISO's GPG signature did NOT verify with Omarchy's key $OmarchySigningKeyFingerprint (gpg exit $($verify.ExitCode))."
        }
        Write-LogLine "  GPG: Good signature from Omarchy <pkgs@omarchy.org>, key $OmarchySigningKeyFingerprint." -Color Green
    }
    finally {
        # Stop gpg-agent, keyboxd and dirmngr started for this keyring.
        $gpgconf = Join-Path (Split-Path $gpg.Path) 'gpgconf.exe'
        if (Test-Path -LiteralPath $gpgconf) { [void](Invoke-ProgramWithTimeLimit -FilePath $gpgconf -Arguments "--homedir `"$homeArgument`" --kill all" -TimeLimitSeconds 30) }
    }
}


$exitCode = 1
$omarchyState = 'not checked'
$firmwareState = 'not checked'
try {
    Write-RunEnvironment -Title 'Omarchy Pi 4 step 1: download and verify'
    Write-LogLine "  Downloads folder: $DownloadFolder"
    Write-LogLine "  Manifest: $ManifestPath"
    if (Test-Path $ManifestPath) {
        $previousManifest = Get-Content $ManifestPath -Raw | ConvertFrom-Json
        Write-LogLine "  Previous manifest: Omarchy $($previousManifest.omarchy.version), firmware $($previousManifest.firmware.version), made $($previousManifest.created)"
    }
    Save-CodeSnapshot -PreviousRunPatterns @("$($RunName)_*.code")

    Start-LogStep 1 'Find the newest stable Omarchy release with an ARM (Pi 4) image'
    $versionCandidates = New-Object System.Collections.Generic.List[string]
    try {
        $latest = Invoke-RestMethod -Uri 'https://nightly.omarchy.org/stable/latest.json' -TimeoutSec 30
        Write-LogLine "  nightly.omarchy.org/stable/latest.json: version $($latest.version), built $($latest.built_at)"
        $versionCandidates.Add("$($latest.version)")
    } catch { Write-LogLine "  latest.json not available: $($_.Exception.Message)" -Color DarkYellow }
    try {
        $page = (Invoke-WebRequest -Uri 'https://omarchy.org/' -TimeoutSec 30 -UseBasicParsing).Content
        $pageVersions = [regex]::Matches($page, 'iso\.omarchy\.org/omarchy-([0-9]+(?:\.[0-9]+)+)-aarch64\.iso') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        Write-LogLine "  omarchy.org ARM download link(s): $(if ($pageVersions) { $pageVersions -join ', ' } else { 'none found' })"
        foreach ($pageVersion in $pageVersions) { $versionCandidates.Add($pageVersion) }
    } catch { Write-LogLine "  omarchy.org not available: $($_.Exception.Message)" -Color DarkYellow }
    $releaseVersions = @($versionCandidates | Where-Object { $_ -match '^[0-9]+(\.[0-9]+)+$' } | Sort-Object -Unique | Sort-Object { [version]$_ } -Descending)
    if ($releaseVersions.Count -eq 0) { throw 'Could not find any Omarchy release version (latest.json and omarchy.org both failed).' }
    $omarchyVersion = $null
    foreach ($candidateVersion in $releaseVersions) {
        $candidateUrl = "https://iso.omarchy.org/omarchy-$candidateVersion-aarch64.iso"
        $head = Get-WebHeadInfo -Url $candidateUrl
        Write-LogLine ("  {0}: {1}" -f $candidateUrl, $(if ($head.Exists) { "exists, {0:N0} bytes" -f $head.Bytes } else { 'not found' }))
        if ($head.Exists) { $omarchyVersion = $candidateVersion; $isoUrl = $candidateUrl; $isoBytes = $head.Bytes; break }
    }
    if (-not $omarchyVersion) { throw "None of these Omarchy versions has an ARM image: $($releaseVersions -join ', ')." }
    Write-LogLine "  Newest stable Omarchy with an ARM image: $omarchyVersion" -Color Green
    $omarchyState = "found $omarchyVersion, not downloaded yet"

    Start-LogStep 2 'Find the newest stable Raspberry Pi 4 UEFI firmware'
    $releases = Invoke-RestMethod -Uri 'https://api.github.com/repos/pftf/RPi4/releases?per_page=20' -TimeoutSec 30
    $firmwareRelease = $releases | Where-Object { -not $_.prerelease -and -not $_.draft -and $_.tag_name -notmatch 'rc' } | Select-Object -First 1
    if (-not $firmwareRelease) { throw 'No stable pftf/RPi4 release found.' }
    $firmwareAsset = $firmwareRelease.assets | Where-Object { $_.name -like 'RPi4_UEFI_Firmware_*.zip' -and $_.name -notmatch 'rc' } | Select-Object -First 1
    if (-not $firmwareAsset) { throw "Release $($firmwareRelease.tag_name) has no firmware zip." }
    if ("$($firmwareAsset.digest)" -notmatch '^sha256:([0-9a-fA-F]{64})$') { throw "GitHub gave no SHA-256 digest for $($firmwareAsset.name)." }
    $firmwareSha256 = $Matches[1].ToUpper()
    Write-LogLine ("  Newest stable firmware: {0} (published {1}), {2}, {3:N0} bytes, sha256 {4}" -f $firmwareRelease.tag_name, $firmwareRelease.published_at, $firmwareAsset.name, $firmwareAsset.size, $firmwareSha256) -Color Green
    $skippedNewer = $releases | Where-Object { ($_.prerelease -or $_.tag_name -match 'rc') -and [datetime]$_.published_at -gt [datetime]$firmwareRelease.published_at } | ForEach-Object { $_.tag_name }
    if ($skippedNewer) { Write-LogLine "  Skipped newer test releases: $($skippedNewer -join ', ')" }
    $firmwareState = "found $($firmwareRelease.tag_name), not downloaded yet"

    Start-LogStep 3 "Download Omarchy $omarchyVersion's checksum and signature files"
    $isoFileName = "omarchy-$omarchyVersion-aarch64.iso"
    $isoFolder = Join-Path $DownloadFolder "omarchy-$omarchyVersion-aarch64"
    $shaPath = Join-Path $isoFolder "$isoFileName.sha256"
    $sigPath = Join-Path $isoFolder "$isoFileName.sig"
    # Always fetch these two small files fresh (never resume or reuse an old
    # copy), so the checks below use exactly what the server publishes now.
    Remove-Item -LiteralPath $shaPath, $sigPath -Force -ErrorAction SilentlyContinue
    Save-UrlToFile -Url "$isoUrl.sha256" -Path $shaPath -ExpectedBytes 0 -Label '.sha256' -TimeLimitSeconds 120
    Save-UrlToFile -Url "$isoUrl.sig" -Path $sigPath -ExpectedBytes 0 -Label '.sig' -TimeLimitSeconds 120
    $publishedIsoSha256 = ((Get-Content $shaPath -Raw).Trim() -split '\s+')[0].ToUpper()
    if ($publishedIsoSha256 -notmatch '^[0-9A-F]{64}$') { throw "The .sha256 file does not hold a SHA-256: $(Get-Content $shaPath -Raw)" }
    Write-LogLine "  Published SHA-256: $publishedIsoSha256"

    Start-LogStep 4 "Get the Omarchy $omarchyVersion ARM installer image"
    # Original desktop download folder kept as a candidate: C:\Users\ohjos\Downloads\omarchy-<version>-aarch64
    $isoPath = Find-ReusableCopy -Label 'installer image' -ExpectedBytes $isoBytes -ExpectedSha256 $publishedIsoSha256 -CandidatePaths @(
        (Join-Path $isoFolder $isoFileName),
        "C:\Users\ohjos\Downloads\omarchy-$omarchyVersion-aarch64\$isoFileName",
        (Join-Path $env:USERPROFILE "Downloads\omarchy-$omarchyVersion-aarch64\$isoFileName"))
    $isoReused = [bool]$isoPath
    if (-not $isoPath) {
        $isoPath = Join-Path $isoFolder $isoFileName
        Save-UrlToFile -Url $isoUrl -Path $isoPath -ExpectedBytes $isoBytes -Label 'installer image' -TimeLimitSeconds 3600
    }
    $omarchyState = "downloaded to $isoPath, not verified yet"

    Start-LogStep 5 'Verify the installer image: SHA-256 and GPG signature'
    if ($isoReused) {
        # Find-ReusableCopy just hashed this exact file in step 4; hashing
        # 6 GB again would only repeat the same result.
        $isoSha256 = $publishedIsoSha256
        Write-LogLine '  SHA-256 was computed in step 4 when the existing copy was checked.'
    } else {
        $isoSha256 = Get-FileSha256 -Path $isoPath -ProgressLabel 'hash image'
    }
    Write-LogLine "  Image SHA-256:     $isoSha256"
    Write-LogLine "  Published SHA-256: $publishedIsoSha256"
    if ($isoSha256 -ne $publishedIsoSha256) { throw 'The installer image SHA-256 does not match the published value.' }
    Write-LogLine '  SHA-256 matches.' -Color Green
    $signatureNote = 'verified'
    if ($SkipSignatureCheck) {
        Write-LogLine '  GPG signature check SKIPPED on request (-SkipSignatureCheck). Only the SHA-256 was checked.' -Color DarkYellow
        $signatureNote = 'SKIPPED'
    } else {
        Test-OmarchySignature -IsoPath $isoPath -SignaturePath $sigPath
    }
    $omarchyState = "READY: $isoFileName, SHA-256 matches, signature $signatureNote"

    Start-LogStep 6 "Get and verify the Pi 4 UEFI firmware $($firmwareRelease.tag_name)"
    $firmwareFolder = Join-Path $DownloadFolder ($firmwareAsset.name -replace '\.zip$', '')
    # Original desktop download folder kept as a candidate: C:\Users\ohjos\Downloads\RPi4_UEFI_Firmware_<version>
    $firmwarePath = Find-ReusableCopy -Label 'firmware zip' -ExpectedBytes $firmwareAsset.size -ExpectedSha256 $firmwareSha256 -CandidatePaths @(
        (Join-Path $firmwareFolder $firmwareAsset.name),
        ("C:\Users\ohjos\Downloads\{0}\{1}" -f ($firmwareAsset.name -replace '\.zip$', ''), $firmwareAsset.name),
        (Join-Path $env:USERPROFILE ("Downloads\{0}\{1}" -f ($firmwareAsset.name -replace '\.zip$', ''), $firmwareAsset.name)))
    if (-not $firmwarePath) {
        $firmwarePath = Join-Path $firmwareFolder $firmwareAsset.name
        Save-UrlToFile -Url $firmwareAsset.browser_download_url -Path $firmwarePath -ExpectedBytes $firmwareAsset.size -Label 'firmware zip' -TimeLimitSeconds 600
    }
    $firmwareHash = Get-FileSha256 -Path $firmwarePath
    Write-LogLine "  Firmware SHA-256: $firmwareHash"
    Write-LogLine "  GitHub digest:    $firmwareSha256"
    if ($firmwareHash -ne $firmwareSha256) { throw 'The firmware zip SHA-256 does not match the digest GitHub publishes.' }
    Write-LogLine '  Firmware SHA-256 matches.' -Color Green
    $firmwareState = "READY: $($firmwareAsset.name), SHA-256 matches GitHub's digest"

    Start-LogStep 7 'Write downloads\manifest.json for step 3'
    $manifest = [ordered]@{
        created  = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')
        made_by  = "step1_download_and_verify.ps1, run $Timestamp"
        omarchy  = [ordered]@{
            version                  = $omarchyVersion
            iso_url                  = $isoUrl
            iso_path                 = $isoPath
            iso_bytes                = (Get-Item -LiteralPath $isoPath).Length
            iso_sha256               = $isoSha256
            published_sha256_url     = "$isoUrl.sha256"
            signature_url            = "$isoUrl.sig"
            signature_check          = $signatureNote
            signing_key_fingerprint  = $OmarchySigningKeyFingerprint
        }
        firmware = [ordered]@{
            version       = $firmwareRelease.tag_name
            release_url   = $firmwareRelease.html_url
            zip_url       = $firmwareAsset.browser_download_url
            zip_path      = $firmwarePath
            zip_bytes     = (Get-Item -LiteralPath $firmwarePath).Length
            zip_sha256    = $firmwareHash
            github_digest = "sha256:$($firmwareSha256.ToLower())"
        }
    }
    $manifestJson = $manifest | ConvertTo-Json -Depth 4
    Set-Content -Path $ManifestPath -Value $manifestJson -Encoding UTF8
    Write-LogBlock ($manifestJson -split "`r?`n")
    if ($previousManifest -and ($previousManifest.omarchy.version -ne $omarchyVersion -or $previousManifest.firmware.version -ne $firmwareRelease.tag_name)) {
        Write-LogLine "  NEW VERSIONS since the previous manifest: Omarchy $($previousManifest.omarchy.version) -> $omarchyVersion, firmware $($previousManifest.firmware.version) -> $($firmwareRelease.tag_name). Run step 3 to put them on the drives." -Color Yellow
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
    Write-LogLine ("Result: {0}" -f $(if ($exitCode -eq 0) { 'ALL DONE, downloads verified and manifest written' } else { 'FAILED, see the ERROR section above' })) -Color $(if ($exitCode -eq 0) { 'Green' } else { 'Red' })
    Write-LogLine "Omarchy:  $omarchyState"
    Write-LogLine "Firmware: $firmwareState"
    Write-LogLine ("Total time: {0:mm\:ss}" -f $RunClock.Elapsed)
    Write-LogLine "Log file: $LogPath"
    if ($TranscriptStarted) { Write-LogLine "Terminal copy: $TerminalLogPath" }
    Write-LogLine 'This window closes in 60 seconds.'
    Stop-RunLogging
}

Start-Sleep -Seconds 60
exit $exitCode
