# Shared helpers for ZAPRET GUI. No WPF, service changes, or network requests.
# build-exe.ps1 inlines this file into the compiled EXE so an update
# stays a single ZapretGUI.exe for people who already installed it.

function Get-ZapretEnginePath {
    param([string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { return }
    foreach ($relativePath in @('bin\winws2.exe', 'bin\winws.exe', 'winws2.exe', 'winws.exe')) {
        $path = Join-Path $Root $relativePath
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    }
}

function Test-ZapretEnginePathOwner {
    param([string]$Path, [string]$Root)
    if ([string]::IsNullOrWhiteSpace($Path) -or [string]::IsNullOrWhiteSpace($Root)) { return $false }
    return $Path.StartsWith($Root.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)
}

function Get-StrategyBats {
    param([string]$Root)
    if (-not $Root -or -not (Test-Path -LiteralPath $Root -PathType Container)) { return }
    Get-ChildItem -LiteralPath $Root -File -Filter '*.bat' -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Name -notmatch '^(service|zapret-gui)' -and
            (Select-String -LiteralPath $_.FullName -Pattern '\bwinws2?\.exe\b' -Quiet -ErrorAction SilentlyContinue)
        } |
        Sort-Object { [regex]::Replace($_.Name, '(\d+)', { param($m) $m.Value.PadLeft(8, '0') }) }
}

function Find-ZapretInTree {
    param([string]$Root, [int]$Depth)
    if (Get-ZapretEnginePath $Root) { return $Root }
    if ($Depth -le 0) { return }
    foreach ($dir in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
        $hit = Find-ZapretInTree -Root $dir.FullName -Depth ($Depth - 1)
        if ($hit) { return $hit }
    }
}

function Get-OwnedZapretProcess {
    param([string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { return }
    Get-CimInstance Win32_Process -Filter "Name = 'winws.exe' OR Name = 'winws2.exe'" -ErrorAction SilentlyContinue |
        Where-Object { Test-ZapretEnginePathOwner -Path $_.ExecutablePath -Root $Root }
}

function Stop-OwnedWinws {
    param([string]$Root)
    Get-OwnedZapretProcess $Root |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Wait-OwnedWinws {
    param([string]$Root, [int]$TimeoutMs, $Sync)
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($timer.ElapsedMilliseconds -lt $TimeoutMs) {
        if ($Sync.Cancel) { return $false }
        if (Get-OwnedZapretProcess $Root) {
            Start-Sleep -Milliseconds 400
            return (-not $Sync.Cancel)
        }
        Start-Sleep -Milliseconds 200
    }
    return $false
}

function Compare-ZapretVersion {
    param([string]$A, [string]$B)
    $na = ($A -replace '[^0-9.].*$', '')
    $nb = ($B -replace '[^0-9.].*$', '')
    try { return ([version]$na).CompareTo([version]$nb) } catch { return [string]::CompareOrdinal($A, $B) }
}

function Select-GuiUpdateAsset {
    param([string[]]$Names)
    foreach ($name in $Names) {
        if ($name -eq 'ZapretGUI.exe') { return $name }
    }
    foreach ($name in $Names) {
        if ($name -match '^ZapretGUI-.*\.exe$') { return $name }
    }
    return $null
}

function Get-GuiUpdateHashFromSums {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $fallback = ''
    foreach ($line in ($Text -split "`n")) {
        $line = $line.TrimEnd("`r").Trim()
        if ($line -match '^([0-9a-fA-F]{64})\s+ZapretGUI\.exe\s*$') {
            return $Matches[1].ToLowerInvariant()
        }
        if (-not $fallback -and $line -match '^([0-9a-fA-F]{64})\s+ZapretGUI-.*\.exe\s*$') {
            $fallback = $Matches[1].ToLowerInvariant()
        }
    }
    return $fallback
}

function Select-BestStrategy {
    param($Scores)
    $best = $null
    $bestOk = 0
    if (-not $Scores) { return $null }
    foreach ($row in $Scores) {
        $ok = 0
        $name = ''
        if ($row -is [System.Collections.IDictionary]) {
            $ok = [int]$row['Ok']
            $name = [string]$row['Name']
        } else {
            $ok = [int]$row.Ok
            $name = [string]$row.Name
        }
        if ($ok -gt $bestOk -and -not [string]::IsNullOrWhiteSpace($name)) {
            $bestOk = $ok
            $best = $name
        }
    }
    if ($bestOk -le 0) { return $null }
    return $best
}

function ConvertTo-HostName {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return $null }
    $value = $Raw.Trim()
    $value = $value -replace '^\^', ''
    $value = $value -replace '^[a-zA-Z][a-zA-Z0-9+.-]*://', ''
    $value = $value -replace '^[^@/]+@', ''
    $value = ($value -split '[/?#]', 2)[0]
    $value = $value.Trim().TrimEnd('.')
    if ($value -match '^\[.+' ) { return $null }
    if ($value -match '^([^:]+):\d+$') { $value = $Matches[1] }
    $value = $value.Trim().ToLowerInvariant()
    if ($value.StartsWith('www.')) { $value = $value.Substring(4) }
    if ($value -match '^\d{1,3}(\.\d{1,3}){3}$') { return $null }
    try {
        $idn = New-Object System.Globalization.IdnMapping
        $value = $idn.GetAscii($value)
    } catch { return $null }
    if ($value -notmatch '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$') {
        return $null
    }
    return $value
}
