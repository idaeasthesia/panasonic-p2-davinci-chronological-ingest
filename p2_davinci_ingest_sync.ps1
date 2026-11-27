[CmdletBinding()]
param(
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
    [string[]]$Paths,

    [Parameter()]
    [string]$OffloadFrom,

    [Parameter()]
    [string]$OffloadTo
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertTo-CleanPath {
    param([string]$InputPath)

    if ([string]::IsNullOrWhiteSpace($InputPath)) {
        return $null
    }

    $cleaned = $InputPath.Trim()
    # Handle Windows Explorer drag-and-drop trailing \" when a folder ends with backslash (e.g., "E:\")
    $cleaned = $cleaned.Trim('"')
    if ($cleaned.EndsWith('"')) {
        $cleaned = $cleaned.TrimEnd('"')
    }
    $cleaned = $cleaned.Trim()

    if ($cleaned -match '^[A-Za-z]:$') {
        $cleaned = "$cleaned\"
    }

    if ([string]::IsNullOrWhiteSpace($cleaned)) {
        return $null
    }

    return $cleaned
}

function Select-FolderViaDialog {
    Add-Type -AssemblyName System.Windows.Forms | Out-Null

    $owner = New-Object System.Windows.Forms.Form
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    try {
        $owner.TopMost = $true
        $owner.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
        $owner.Location = New-Object System.Drawing.Point(-32000, -32000)
        $owner.Size = New-Object System.Drawing.Size(1, 1)
        $owner.ShowInTaskbar = $false

        $dialog.Description = 'Select a Panasonic P2 card folder, CONTENTS folder, or a parent folder containing multiple P2 cards:'
        $dialog.ShowNewFolderButton = $false

        $result = $dialog.ShowDialog($owner)
        if ($result -eq [System.Windows.Forms.DialogResult]::OK -and -not [string]::IsNullOrWhiteSpace($dialog.SelectedPath)) {
            return $dialog.SelectedPath
        }
        return $null
    }
    finally {
        $dialog.Dispose()
        $owner.Dispose()
    }
}

function Get-SubdirectoryCaseInsensitive {
    param(
        [string]$ParentPath,
        [string]$TargetName
    )

    if (-not (Test-Path -LiteralPath $ParentPath -PathType Container)) {
        return $null
    }

    $dirs = @(Get-ChildItem -LiteralPath $ParentPath -Directory -ErrorAction SilentlyContinue)
    foreach ($dir in $dirs) {
        if ($dir.Name -ieq $TargetName) {
            return $dir.FullName
        }
    }
    return $null
}

function Invoke-CardOffload {
    param(
        [string]$SourcePath,
        [string]$DestinationRoot
    )

    $cleanSource = ConvertTo-CleanPath -InputPath $SourcePath
    $cleanDestRoot = ConvertTo-CleanPath -InputPath $DestinationRoot

    if ([string]::IsNullOrWhiteSpace($cleanSource) -or -not (Test-Path -LiteralPath $cleanSource -PathType Container)) {
        Write-Host "[ERROR] Offload source directory not found: '$SourcePath'" -ForegroundColor Red
        return $null
    }

    $sourceItem = Get-Item -LiteralPath $cleanSource
    $cardRoot = $sourceItem.FullName
    if ($sourceItem.Name -ieq 'CONTENTS') {
        $cardRoot = Split-Path -Path $sourceItem.FullName -Parent
    }

    $contentsSource = Get-SubdirectoryCaseInsensitive -ParentPath $cardRoot -TargetName 'CONTENTS'
    if ($null -eq $contentsSource) {
        Write-Host "[ERROR] No CONTENTS folder found under offload source: '$cardRoot'" -ForegroundColor Red
        return $null
    }

    if (-not (Test-Path -LiteralPath $cleanDestRoot -PathType Container)) {
        New-Item -ItemType Directory -Path $cleanDestRoot -Force | Out-Null
    }

    $timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $destCardDir = Join-Path -Path $cleanDestRoot -ChildPath "P2_Card_$timestamp"
    if (Test-Path -LiteralPath $destCardDir) {
        $suffix = 1
        while (Test-Path -LiteralPath "${destCardDir}_$suffix") {
            $suffix++
        }
        $destCardDir = "${destCardDir}_$suffix"
    }

    New-Item -ItemType Directory -Path $destCardDir -Force | Out-Null
    Write-Host "[INFO] Offloading P2 card from '$cardRoot' to '$destCardDir'..." -ForegroundColor Cyan

    Copy-Item -LiteralPath $contentsSource -Destination $destCardDir -Recurse -Force

    $lastClipFile = @(Get-ChildItem -LiteralPath $cardRoot -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ieq 'LASTCLIP.TXT' })
    if ($lastClipFile.Count -gt 0) {
        Copy-Item -LiteralPath $lastClipFile[0].FullName -Destination (Join-Path -Path $destCardDir -ChildPath $lastClipFile[0].Name) -Force
    }
    else {
        Write-Host "[WARN] LASTCLIP.TXT not found in '$cardRoot'; continuing offload without it." -ForegroundColor Yellow
    }

    Write-Host "[INFO] Offload complete: '$destCardDir'" -ForegroundColor Cyan
    return $destCardDir
}

function Find-P2ContentsDirectories {
    param([string[]]$InputPaths)

    $uniqueSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($rawPath in $InputPaths) {
        $cleanPath = ConvertTo-CleanPath -InputPath $rawPath
        if ([string]::IsNullOrWhiteSpace($cleanPath)) {
            continue
        }

        if (-not (Test-Path -LiteralPath $cleanPath -PathType Container)) {
            Write-Host "[WARN] Path does not exist or is not a directory, skipping: '$cleanPath'" -ForegroundColor Yellow
            continue
        }

        $rootItem = Get-Item -LiteralPath $cleanPath
        if ($rootItem.Name -ieq 'CONTENTS') {
            [void]$uniqueSet.Add($rootItem.FullName)
        }

        $found = @(Get-ChildItem -LiteralPath $rootItem.FullName -Directory -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -ieq 'CONTENTS' })
        foreach ($dir in $found) {
            [void]$uniqueSet.Add($dir.FullName)
        }
    }

    $sortedPaths = @($uniqueSet | Sort-Object)
    return $sortedPaths
}

function Get-XmlLocalTagText {
    param(
        [System.Xml.XmlDocument]$XmlDoc,
        [string]$XPath
    )

    if ($null -eq $XmlDoc) {
        return ''
    }

    $node = $XmlDoc.SelectSingleNode($XPath)
    if ($null -ne $node -and -not [string]::IsNullOrWhiteSpace($node.InnerText)) {
        return $node.InnerText.Trim()
    }
    return ''
}

function Get-NumericCounter {
    param(
        [string]$UserClipName,
        [string]$ClipId
    )

    if (-not [string]::IsNullOrWhiteSpace($UserClipName)) {
        $digitMatches = [regex]::Matches($UserClipName, '\d+')
        if ($digitMatches.Count -gt 0) {
            $lastDigits = $digitMatches[$digitMatches.Count - 1].Value
            [long]$parsed = 0
            if ([long]::TryParse($lastDigits, [ref]$parsed)) {
                return $parsed
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($ClipId) -and $ClipId -match '^(\d{1,4})') {
        [long]$fallbackParsed = 0
        if ([long]::TryParse($Matches[1], [ref]$fallbackParsed)) {
            return $fallbackParsed
        }
    }

    return $null
}

function Set-FileTimestampSafe {
    param(
        [System.IO.FileInfo]$FileInfo,
        [datetime]$TargetUtc
    )

    if ($null -eq $FileInfo -or -not $FileInfo.Exists) {
        return
    }

    $wasReadOnly = $FileInfo.IsReadOnly
    try {
        if ($wasReadOnly) {
            $FileInfo.IsReadOnly = $false
        }
        $FileInfo.LastWriteTimeUtc = $TargetUtc
    }
    finally {
        if ($wasReadOnly) {
            $FileInfo.Refresh()
            $FileInfo.IsReadOnly = $true
        }
    }
}

function Format-CsvField {
    param([string]$Value)

    if ($null -eq $Value) {
        $Value = ''
    }

    if ($Value.Contains('"') -or $Value.Contains(',') -or $Value.Contains("`r") -or $Value.Contains("`n")) {
        $escaped = $Value.Replace('"', '""')
        return '"' + $escaped + '"'
    }
    return $Value
}

function Get-SceneNameFromCardRoot {
    param([string]$CardRootPath)

    if ([string]::IsNullOrWhiteSpace($CardRootPath)) {
        return 'P2_Card'
    }

    $trimmed = $CardRootPath.TrimEnd('\', '/')
    if ($trimmed -match '^[A-Za-z]:$') {
        return $trimmed.TrimEnd(':')
    }

    $leaf = Split-Path -Path $trimmed -Leaf
    if ([string]::IsNullOrWhiteSpace($leaf)) {
        return 'P2_Card'
    }
    return $leaf
}

# --- Main Execution ---

$hasOffloadFrom = -not [string]::IsNullOrWhiteSpace($OffloadFrom)
$hasOffloadTo = -not [string]::IsNullOrWhiteSpace($OffloadTo)

if ($hasOffloadFrom -xor $hasOffloadTo) {
    Write-Host '[ERROR] Both -OffloadFrom and -OffloadTo must be provided together.' -ForegroundColor Red
    exit 1
}

$targetPaths = New-Object 'System.Collections.Generic.List[string]'

if ($hasOffloadFrom -and $hasOffloadTo) {
    $offloadedPath = Invoke-CardOffload -SourcePath $OffloadFrom -DestinationRoot $OffloadTo
    if ([string]::IsNullOrWhiteSpace($offloadedPath)) {
        exit 1
    }
    [void]$targetPaths.Add($offloadedPath)
}

if ($null -ne $Paths -and $Paths.Count -gt 0) {
    foreach ($p in $Paths) {
        $clean = ConvertTo-CleanPath -InputPath $p
        if (-not [string]::IsNullOrWhiteSpace($clean)) {
            [void]$targetPaths.Add($clean)
        }
    }
}

if ($targetPaths.Count -eq 0) {
    $selectedFolder = Select-FolderViaDialog
    if ([string]::IsNullOrWhiteSpace($selectedFolder)) {
        Write-Host '[INFO] Folder selection cancelled.' -ForegroundColor Yellow
        exit 0
    }
    [void]$targetPaths.Add($selectedFolder)
}

$contentsDirs = @(Find-P2ContentsDirectories -InputPaths $targetPaths.ToArray())
if ($contentsDirs.Count -eq 0) {
    Write-Host '[WARN] No valid P2 CONTENTS folders found under the selected path(s).' -ForegroundColor Yellow
    exit 1
}

$totalSyncedClips = 0
$processedValidCards = 0
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

foreach ($contentsDir in $contentsDirs) {
    $clipDir = Get-SubdirectoryCaseInsensitive -ParentPath $contentsDir -TargetName 'CLIP'
    $videoDir = Get-SubdirectoryCaseInsensitive -ParentPath $contentsDir -TargetName 'VIDEO'

    if ($null -eq $clipDir -or $null -eq $videoDir) {
        Write-Host "[WARN] Skipping '$contentsDir': missing required CLIP or VIDEO subfolder." -ForegroundColor Yellow
        continue
    }

    $processedValidCards++
    $cardRoot = Split-Path -Path $contentsDir -Parent
    $sceneName = Get-SceneNameFromCardRoot -CardRootPath $cardRoot

    $audioDir = Get-SubdirectoryCaseInsensitive -ParentPath $contentsDir -TargetName 'AUDIO'
    $iconDir = Get-SubdirectoryCaseInsensitive -ParentPath $contentsDir -TargetName 'ICON'
    $voiceDir = Get-SubdirectoryCaseInsensitive -ParentPath $contentsDir -TargetName 'VOICE'
    $proxyDir = Get-SubdirectoryCaseInsensitive -ParentPath $contentsDir -TargetName 'PROXY'

    $videoFiles = @(Get-ChildItem -LiteralPath $videoDir -File -ErrorAction SilentlyContinue)
    $audioFiles = if ($null -ne $audioDir) { @(Get-ChildItem -LiteralPath $audioDir -File -ErrorAction SilentlyContinue) } else { @() }
    $iconFiles = if ($null -ne $iconDir) { @(Get-ChildItem -LiteralPath $iconDir -File -ErrorAction SilentlyContinue) } else { @() }
    $voiceFiles = if ($null -ne $voiceDir) { @(Get-ChildItem -LiteralPath $voiceDir -File -ErrorAction SilentlyContinue) } else { @() }
    $proxyFiles = if ($null -ne $proxyDir) { @(Get-ChildItem -LiteralPath $proxyDir -File -ErrorAction SilentlyContinue) } else { @() }

    $xmlFiles = @(Get-ChildItem -LiteralPath $clipDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -ieq '.xml' })
    if ($xmlFiles.Count -eq 0) {
        Write-Host "[WARN] No XML sidecars found in '$clipDir'; skipping card '$cardRoot'." -ForegroundColor Yellow
        continue
    }

    Write-Host ''
    Write-Host "=== Syncing P2 Card: $cardRoot ===" -ForegroundColor Cyan

    $clipEntries = New-Object 'System.Collections.Generic.List[object]'

    foreach ($xmlFile in $xmlFiles) {
        $clipId = [System.IO.Path]::GetFileNameWithoutExtension($xmlFile.Name)

        $matchedVideo = $null
        $expectedVideoName = "$clipId.mxf"
        foreach ($vf in $videoFiles) {
            if ($vf.Name -ieq $expectedVideoName) {
                $matchedVideo = $vf
                break
            }
        }

        if ($null -eq $matchedVideo) {
            Write-Host "[WARN] Video MXF missing for XML '$($xmlFile.Name)' in '$videoDir'; skipping." -ForegroundColor Yellow
            continue
        }

        $xmlDoc = New-Object System.Xml.XmlDocument
        $rawCreationDate = ''
        $userClipName = ''
        $startTimecode = ''
        $globalClipId = ''

        try {
            $xmlDoc.Load($xmlFile.FullName)
            $rawCreationDate = Get-XmlLocalTagText -XmlDoc $xmlDoc -XPath "//*[local-name()='CreationDate']"
            $userClipName = Get-XmlLocalTagText -XmlDoc $xmlDoc -XPath "//*[local-name()='UserClipName']"
            $startTimecode = Get-XmlLocalTagText -XmlDoc $xmlDoc -XPath "//*[local-name()='Video']/*[local-name()='StartTimecode']"
            if ([string]::IsNullOrWhiteSpace($startTimecode)) {
                $startTimecode = Get-XmlLocalTagText -XmlDoc $xmlDoc -XPath "//*[local-name()='StartTimecode']"
            }
            $globalClipId = Get-XmlLocalTagText -XmlDoc $xmlDoc -XPath "//*[local-name()='GlobalClipID']"
        }
        catch {
            Write-Host "[WARN] Failed to parse XML '$($xmlFile.FullName)': $($_.Exception.Message). Falling back to XML file LastWriteTime." -ForegroundColor Yellow
        }

        $parsedDto = [DateTimeOffset]::MinValue
        $parseOk = $false
        if (-not [string]::IsNullOrWhiteSpace($rawCreationDate)) {
            $parseOk = [DateTimeOffset]::TryParse(
                $rawCreationDate,
                [System.Globalization.CultureInfo]::InvariantCulture,
                [System.Globalization.DateTimeStyles]::RoundtripKind,
                [ref]$parsedDto
            )
        }

        if (-not $parseOk) {
            $parsedDto = New-Object System.DateTimeOffset($xmlFile.LastWriteTime)
            if ([string]::IsNullOrWhiteSpace($rawCreationDate)) {
                $rawCreationDate = $parsedDto.ToString('yyyy-MM-ddTHH:mm:sszzz', [System.Globalization.CultureInfo]::InvariantCulture)
            }
            Write-Host "[WARN] Missing or unparseable CreationDate in '$($xmlFile.Name)'; using XML LastWriteTime ($rawCreationDate)." -ForegroundColor Yellow
        }

        $counter = Get-NumericCounter -UserClipName $userClipName -ClipId $clipId
        $sortCounter = if ($null -ne $counter) { [long]$counter } else { [long]::MaxValue }

        $entry = [PSCustomObject]@{
            ClipID             = $clipId
            XmlFile            = $xmlFile
            VideoFile          = $matchedVideo
            VideoFileName      = $matchedVideo.Name
            UserClipName       = $userClipName
            StartTimecode      = $startTimecode
            GlobalClipID       = $globalClipId
            RawCreationDate    = $rawCreationDate
            CreationDateOffset = $parsedDto
            CreationUtcTicks   = $parsedDto.UtcTicks
            Counter            = $counter
            SortCounter        = $sortCounter
        }

        [void]$clipEntries.Add($entry)
    }

    if ($clipEntries.Count -eq 0) {
        Write-Host "[WARN] No syncable video clips found in '$cardRoot'." -ForegroundColor Yellow
        continue
    }

    $sortedClips = @(
        $clipEntries | Sort-Object -Property @(
            @{ Expression = { $_.CreationUtcTicks }; Ascending = $true },
            @{ Expression = { $_.SortCounter }; Ascending = $true },
            @{ Expression = { $_.ClipID }; Ascending = $true }
        )
    )

    $csvLines = New-Object 'System.Collections.Generic.List[string]'
    [void]$csvLines.Add('File Name,Clip Name,Shot,Scene,Take,Comments,Start TC')

    for ($i = 0; $i -lt $sortedClips.Count; $i++) {
        $idx = $i + 1
        $clip = $sortedClips[$i]

        $offsetMs = [double]($idx * 10)
        $targetUtc = $clip.CreationDateOffset.UtcDateTime.AddMilliseconds($offsetMs)
        $displayTime = $clip.CreationDateOffset.ToLocalTime().AddMilliseconds($offsetMs).ToString('yyyy-MM-dd HH:mm:ss.fff')

        # 1. VIDEO\<ClipID>.MXF
        Set-FileTimestampSafe -FileInfo $clip.VideoFile -TargetUtc $targetUtc

        # 2. CLIP\<ClipID>.XML
        Set-FileTimestampSafe -FileInfo $clip.XmlFile -TargetUtc $targetUtc

        # 3. AUDIO\<ClipID>*.MXF
        foreach ($af in $audioFiles) {
            if ($af.Name -ilike "$($clip.ClipID)*.mxf") {
                Set-FileTimestampSafe -FileInfo $af -TargetUtc $targetUtc
            }
        }

        # 4. ICON, VOICE, PROXY matching files
        foreach ($icf in $iconFiles) {
            if ($icf.Name -ilike "$($clip.ClipID)*") {
                Set-FileTimestampSafe -FileInfo $icf -TargetUtc $targetUtc
            }
        }
        foreach ($vf in $voiceFiles) {
            if ($vf.Name -ilike "$($clip.ClipID)*") {
                Set-FileTimestampSafe -FileInfo $vf -TargetUtc $targetUtc
            }
        }
        foreach ($pf in $proxyFiles) {
            if ($pf.Name -ilike "$($clip.ClipID)*") {
                Set-FileTimestampSafe -FileInfo $pf -TargetUtc $targetUtc
            }
        }

        $displayUserClipName = if (-not [string]::IsNullOrWhiteSpace($clip.UserClipName)) { $clip.UserClipName } else { '(none)' }
        Write-Host ('[{0:D3}] {1} | UserClipName: {2} | Synced Time: {3}' -f $idx, $clip.VideoFileName, $displayUserClipName, $displayTime)

        $shotValue = if (-not [string]::IsNullOrWhiteSpace($clip.UserClipName)) {
            $clip.UserClipName
        }
        else {
            'Clip_{0:D4}' -f $idx
        }
        $clipNameValue = "$shotValue ($($clip.VideoFileName))"
        $takeValue = if ($null -ne $clip.Counter) { "$($clip.Counter)" } else { "$idx" }
        $commentsValue = "UserClipName: $shotValue | Recorded: $($clip.RawCreationDate)"
        $startTcValue = if ($null -ne $clip.StartTimecode) { $clip.StartTimecode } else { '' }

        $rowFields = @(
            (Format-CsvField -Value $clip.VideoFileName),
            (Format-CsvField -Value $clipNameValue),
            (Format-CsvField -Value $shotValue),
            (Format-CsvField -Value $sceneName),
            (Format-CsvField -Value $takeValue),
            (Format-CsvField -Value $commentsValue),
            (Format-CsvField -Value $startTcValue)
        )
        [void]$csvLines.Add(($rowFields -join ','))

        $totalSyncedClips++
    }

    $csvPath = Join-Path -Path $cardRoot -ChildPath 'davinci_metadata_import.csv'
    [System.IO.File]::WriteAllLines($csvPath, $csvLines.ToArray(), $utf8NoBom)
    Write-Host "[INFO] Generated DaVinci Resolve metadata CSV: '$csvPath'" -ForegroundColor Green
}

if ($processedValidCards -eq 0) {
    Write-Host '[WARN] No valid P2 cards containing both CLIP and VIDEO folders were processed.' -ForegroundColor Yellow
    exit 1
}

Write-Host ''
Write-Host "[SUCCESS] Total P2 video clips synced chronologically: $totalSyncedClips" -ForegroundColor Green
exit 0
