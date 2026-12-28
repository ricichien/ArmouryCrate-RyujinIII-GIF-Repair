# Armoury Crate - ROG Ryujin III GIF profile repair
# Compatible with Windows PowerShell 5.1+
# This utility detects GIF records whose UUID-named files are missing from the
# Ryujin III AIO media folder. It can remove stale records from the local
# profile or recreate the missing files using a GIF already in that folder.

$ErrorActionPreference = 'Stop'

$ConfigPath = 'C:\ProgramData\ASUS\Framework\aioFan\RYUJIN3\fp_1_config.xml'
$MediaDir   = 'C:\Program Files (x86)\ASUS\ArmouryDevice\View\externalFiles\aio\RYUJIN_III'

function Write-Section {
    param([Parameter(Mandatory = $true)][string]$Title)
    Write-Host ''
    Write-Host ('=' * 72) -ForegroundColor DarkCyan
    Write-Host $Title -ForegroundColor Cyan
    Write-Host ('=' * 72) -ForegroundColor DarkCyan
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-GifSignature {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }

    $stream = $null
    try {
        $stream = [System.IO.File]::Open(
            $Path,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            [System.IO.FileShare]::ReadWrite
        )
        if ($stream.Length -lt 10) { return $false }

        $buffer = New-Object byte[] 6
        if ($stream.Read($buffer, 0, 6) -ne 6) { return $false }

        $signature = [System.Text.Encoding]::ASCII.GetString($buffer)
        return ($signature -eq 'GIF87a' -or $signature -eq 'GIF89a')
    }
    catch {
        return $false
    }
    finally {
        if ($null -ne $stream) { $stream.Dispose() }
    }
}

function Read-EncodedProfile {
    param([Parameter(Mandatory = $true)][string]$Path)

    $raw = [System.IO.File]::ReadAllText($Path).Trim()
    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw 'The profile file is empty.'
    }

    # Observed ASUS format: Base64(UTF-8(URL-encoded JSON)).
    $base64 = ($raw -replace '\s', '')
    $urlEncodedJson = [System.Text.Encoding]::UTF8.GetString(
        [System.Convert]::FromBase64String($base64)
    )
    $json = [System.Uri]::UnescapeDataString($urlEncodedJson)
    return (ConvertFrom-Json -InputObject $json -ErrorAction Stop)
}

function Convert-ProfileToEncodedText {
    param([Parameter(Mandatory = $true)][object]$Profile)

    $json = ConvertTo-Json -InputObject $Profile -Depth 100 -Compress
    $urlEncodedJson = [System.Uri]::EscapeDataString($json)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($urlEncodedJson)
    return [System.Convert]::ToBase64String($bytes)
}

function Get-MissingGifRecords {
    param([Parameter(Mandatory = $true)][object]$Profile)

    $results = New-Object 'System.Collections.Generic.List[object]'
    $invalid = New-Object 'System.Collections.Generic.List[object]'

    if ($null -eq $Profile.display) {
        throw 'The profile does not contain a display section.'
    }

    foreach ($sectionName in @('media', 'animation')) {
        $section = $Profile.display.$sectionName
        if ($null -eq $section -or $null -eq $section.uploadImages) { continue }

        $seen = @{}
        foreach ($entry in @($section.uploadImages)) {
            if ($null -eq $entry) { continue }
            if ([string]$entry.ext -ine 'gif') { continue }

            $id = [string]$entry.id
            if ([string]::IsNullOrWhiteSpace($id)) { continue }

            $parsedGuid = [guid]::Empty
            if (-not [guid]::TryParse($id, [ref]$parsedGuid)) {
                Write-Host "WARNING: Skipping non-UUID GIF id: $id" -ForegroundColor Yellow
                continue
            }

            $key = ('{0}|{1}' -f $sectionName, $id.ToLowerInvariant())
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true

            $path = Join-Path $MediaDir ($id + '.gif')
            $record = [pscustomobject]@{
                Section    = $sectionName
                Id         = $id
                Extension  = 'gif'
                MediaIndex = [string]$entry.mediaIndex
                Path       = $path
            }

            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
                $results.Add($record)
            }
            elseif (-not (Test-GifSignature -Path $path)) {
                $invalid.Add($record)
            }
        }
    }

    return [pscustomobject]@{
        Missing = @($results.ToArray())
        Invalid = @($invalid.ToArray())
    }
}

function Save-ProfileWithBackup {
    param(
        [Parameter(Mandatory = $true)][object]$Profile,
        [Parameter(Mandatory = $true)][string]$Path
    )

    $directory = Split-Path -Parent $Path
    $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    $backupPath = "$Path.backup-$timestamp"
    $tempPath = Join-Path $directory ([IO.Path]::GetFileName($Path) + ".tmp-$PID")

    Copy-Item -LiteralPath $Path -Destination $backupPath -ErrorAction Stop

    try {
        $encoded = Convert-ProfileToEncodedText -Profile $Profile
        [System.IO.File]::WriteAllText($tempPath, $encoded, [System.Text.Encoding]::ASCII)

        # Validate the temporary file can be decoded before replacing the original.
        $verified = Read-EncodedProfile -Path $tempPath
        if ($null -eq $verified.display) {
            throw 'Validation failed: the updated profile has no display section.'
        }

        # Atomic replacement on the same volume. The separate timestamped backup
        # above remains available even if the replacement succeeds.
        [System.IO.File]::Replace($tempPath, $Path, $null)

        Write-Host "Backup created: $backupPath" -ForegroundColor Green
    }
    catch {
        if (Test-Path -LiteralPath $tempPath) {
            Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
        }
        throw "Could not safely update the profile. The original was not intentionally overwritten. Backup: $backupPath. Details: $($_.Exception.Message)"
    }
}

function Remove-MissingRecordsFromProfile {
    param(
        [Parameter(Mandatory = $true)][object]$Profile,
        [Parameter(Mandatory = $true)][object[]]$MissingRecords
    )

    foreach ($sectionName in @('media', 'animation')) {
        $sectionRecords = @($MissingRecords | Where-Object { $_.Section -eq $sectionName })
        if ($sectionRecords.Count -eq 0) { continue }

        $section = $Profile.display.$sectionName
        $removedIds = @{}
        foreach ($record in $sectionRecords) {
            $removedIds[$record.Id.ToLowerInvariant()] = $true
        }

        # Remove uploadImages records whose UUID-named local GIF is absent.
        $keptUploads = New-Object 'System.Collections.Generic.List[object]'
        foreach ($entry in @($section.uploadImages)) {
            if ($null -eq $entry) { continue }
            $entryId = [string]$entry.id
            $entryKey = $entryId.ToLowerInvariant()
            if ([string]$entry.ext -ieq 'gif' -and $removedIds.ContainsKey($entryKey)) {
                continue
            }
            $keptUploads.Add($entry)
        }
        $section.uploadImages = [object[]]$keptUploads.ToArray()

        # Remove slideshow rows that point at the missing media UUID via uiID.
        $keptSlides = New-Object 'System.Collections.Generic.List[object]'
        $removedSlideIds = @{}
        foreach ($slide in @($section.slideShowList)) {
            if ($null -eq $slide) { continue }
            $uiId = [string]$slide.uiID
            if (-not [string]::IsNullOrWhiteSpace($uiId) -and $removedIds.ContainsKey($uiId.ToLowerInvariant())) {
                $slideId = [string]$slide.id
                if (-not [string]::IsNullOrWhiteSpace($slideId)) {
                    $removedSlideIds[$slideId] = $true
                }
                continue
            }
            $keptSlides.Add($slide)
        }
        $section.slideShowList = [object[]]$keptSlides.ToArray()

        # If the selected slideshow row was removed, select the first remaining
        # row, or the firmware/UI default value "0" when none remain.
        $selectedId = [string]$section.selectedSlideShowID
        if (-not [string]::IsNullOrWhiteSpace($selectedId) -and $removedSlideIds.ContainsKey($selectedId)) {
            if ($keptSlides.Count -gt 0) {
                $section.selectedSlideShowID = [string]$keptSlides[0].id
            }
            else {
                $section.selectedSlideShowID = '0'
            }
        }

        # Return media indexes to availableGifIndex only if no remaining upload
        # record uses that index. Ryujin III exposes ten GIF slots (0 through 9).
        $available = New-Object 'System.Collections.Generic.List[string]'
        foreach ($index in @($section.availableGifIndex)) {
            $value = [string]$index
            if (-not [string]::IsNullOrWhiteSpace($value) -and -not $available.Contains($value)) {
                $available.Add($value)
            }
        }

        $occupied = @{}
        foreach ($entry in @($section.uploadImages)) {
            if ($null -eq $entry -or [string]$entry.ext -ine 'gif') { continue }
            $value = [string]$entry.mediaIndex
            if (-not [string]::IsNullOrWhiteSpace($value)) { $occupied[$value] = $true }
        }

        foreach ($record in $sectionRecords) {
            $index = [string]$record.MediaIndex
            if ($index -match '^\d+$' -and [int]$index -ge 0 -and [int]$index -le 9 -and
                -not $occupied.ContainsKey($index) -and -not $available.Contains($index)) {
                $available.Add($index)
            }
        }
        $section.availableGifIndex = [string[]]$available.ToArray()
    }
}

Write-Section 'ARMOURY CRATE - RYUJIN III GIF REPAIR'
Write-Host 'This tool checks the local Ryujin III profile against the AIO GIF folder.'
Write-Host 'Close the Armoury Crate window before continuing.'

if (-not (Test-IsAdministrator)) {
    Write-Host ''
    Write-Host 'ERROR: Run this BAT file as Administrator.' -ForegroundColor Red
    exit 1
}

if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
    Write-Host "ERROR: Profile not found:`n$ConfigPath" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path -LiteralPath $MediaDir -PathType Container)) {
    Write-Host "ERROR: Ryujin III AIO media folder not found:`n$MediaDir" -ForegroundColor Red
    exit 1
}

try {
    $profile = Read-EncodedProfile -Path $ConfigPath
    $scan = Get-MissingGifRecords -Profile $profile
}
catch {
    Write-Host "ERROR while reading/scanning the profile: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

$missing = @($scan.Missing)
$invalid = @($scan.Invalid)

Write-Section 'SCAN RESULTS'
Write-Host "Missing GIF files: $($missing.Count)" -ForegroundColor $(if ($missing.Count -gt 0) { 'Yellow' } else { 'Green' })
Write-Host "Files with a non-GIF header: $($invalid.Count)" -ForegroundColor $(if ($invalid.Count -gt 0) { 'Yellow' } else { 'Green' })

if ($invalid.Count -gt 0) {
    Write-Host ''
    Write-Host 'These files exist but do not begin with GIF87a/GIF89a. They are NOT changed automatically:' -ForegroundColor Yellow
    $invalid | Format-Table Section, Id, MediaIndex -AutoSize
}

if ($missing.Count -eq 0) {
    Write-Host ''
    Write-Host 'No missing UUID-named GIF files were found. Nothing was changed.' -ForegroundColor Green
    exit 0
}

Write-Host ''
Write-Host 'Missing records:' -ForegroundColor Yellow
$missing | Format-Table Section, Id, MediaIndex -AutoSize

$validSources = @(
    Get-ChildItem -LiteralPath $MediaDir -Filter '*.gif' -File -ErrorAction Stop |
    Where-Object { Test-GifSignature -Path $_.FullName } |
    Sort-Object Name
)

Write-Section 'CHOOSE A REPAIR ACTION'
Write-Host '1. Remove the orphaned records from the local profile (recommended).'
Write-Host '   Also removes slideshow rows pointing to those missing GIFs and frees their media indexes.'
if ($validSources.Count -gt 0) {
    Write-Host '2. Recreate the missing files using a GIF from the Ryujin III AIO folder.'
}
else {
    Write-Host '2. Recreate missing files (unavailable: no valid GIFs found in the AIO folder).' -ForegroundColor DarkGray
}
Write-Host '0. Exit without changes.'
$action = Read-Host 'Select an action'

if ($action -eq '0' -or [string]::IsNullOrWhiteSpace($action)) {
    Write-Host 'Cancelled. No files were changed.' -ForegroundColor Yellow
    exit 0
}

if ($action -eq '1') {
    Write-Host ''
    Write-Host 'This will update the local encoded profile:' -ForegroundColor Yellow
    Write-Host $ConfigPath
    Write-Host 'A timestamped backup will be created first.'
    Write-Host 'It will not delete any physical GIF files or send commands to the cooler.'
    $confirm = Read-Host 'Type DELETE to remove the missing records'
    if ($confirm -cne 'DELETE') {
        Write-Host 'Cancelled. No changes were made.' -ForegroundColor Yellow
        exit 0
    }

    try {
        Remove-MissingRecordsFromProfile -Profile $profile -MissingRecords $missing
        Save-ProfileWithBackup -Profile $profile -Path $ConfigPath
        Write-Host ''
        Write-Host "Removed $($missing.Count) orphaned GIF record(s) from the local profile." -ForegroundColor Green
        Write-Host 'Their unoccupied media indexes were returned to availableGifIndex.' -ForegroundColor Green
        Write-Host 'Reopen Armoury Crate and test the Ryujin III GIF manager.'
    }
    catch {
        Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host 'Check the backup file before attempting another repair.' -ForegroundColor Yellow
        exit 1
    }
    exit 0
}

if ($action -eq '2') {
    if ($validSources.Count -eq 0) {
        Write-Host 'No valid GIF sources are available in the Ryujin III AIO folder.' -ForegroundColor Red
        exit 1
    }

    Write-Host ''
    Write-Host 'Choose a source GIF from this folder only:'
    Write-Host $MediaDir
    for ($i = 0; $i -lt $validSources.Count; $i++) {
        $sizeMB = [math]::Round($validSources[$i].Length / 1MB, 2)
        Write-Host ('{0,2}. {1} ({2} MB)' -f ($i + 1), $validSources[$i].Name, $sizeMB)
    }

    $choiceText = Read-Host 'Enter the source GIF number'
    $choiceNumber = 0
    if (-not [int]::TryParse($choiceText, [ref]$choiceNumber) -or
        $choiceNumber -lt 1 -or $choiceNumber -gt $validSources.Count) {
        Write-Host 'Invalid selection. No files were changed.' -ForegroundColor Red
        exit 1
    }

    $source = $validSources[$choiceNumber - 1]
    Write-Host ''
    Write-Host "Selected source: $($source.Name) ($([math]::Round($source.Length / 1MB, 2)) MB)"
    Write-Host "Missing copies to create: $($missing.Count)"
    $confirm = Read-Host 'Type COPY to create the UUID-named copies'
    if ($confirm -cne 'COPY') {
        Write-Host 'Cancelled. No files were changed.' -ForegroundColor Yellow
        exit 0
    }

    $created = 0
    $failed = 0
    foreach ($record in $missing) {
        try {
            if (Test-Path -LiteralPath $record.Path) {
                Write-Host "SKIPPED (destination now exists): $($record.Id).gif" -ForegroundColor Yellow
                continue
            }
            [System.IO.File]::Copy($source.FullName, $record.Path, $false)
            if (Test-GifSignature -Path $record.Path) {
                Write-Host "CREATED: $($record.Id).gif (media index $($record.MediaIndex))" -ForegroundColor Green
                $created++
            }
            else {
                Remove-Item -LiteralPath $record.Path -Force -ErrorAction SilentlyContinue
                Write-Host "VALIDATION FAILED: $($record.Id).gif" -ForegroundColor Red
                $failed++
            }
        }
        catch {
            Write-Host "FAILED: $($record.Id).gif - $($_.Exception.Message)" -ForegroundColor Red
            $failed++
        }
    }

    Write-Host ''
    Write-Host "Copies created: $created"
    Write-Host "Failures: $failed"
    Write-Host 'The local profile was not modified.'
    Write-Host 'Reopen Armoury Crate and test the GIF manager.'
    exit $(if ($failed -gt 0) { 1 } else { 0 })
}

Write-Host 'Unknown option. No changes were made.' -ForegroundColor Red
exit 1
