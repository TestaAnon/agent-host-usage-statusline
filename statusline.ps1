# Grok Build status line. Reads session JSON on stdin.
# Weekly percent comes from `agent-host usage`, which reads the plan limit
# from the background service and does not start a model turn.
# Session dollars come from a recorded price: the status payload, or
# costUsdTicks in the session ledger. Token counts are not priced here.
$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false

$raw = [Console]::In.ReadToEnd()
if ([string]::IsNullOrWhiteSpace($raw)) { exit 0 }

function Write-StatusLine([string]$line) {
    $width = 0
    if ($env:COLUMNS -match '^\d+$') { $width = [int]$env:COLUMNS }
    if ($width -gt $line.Length) {
        $line = (' ' * ($width - $line.Length)) + $line
    }
    [Console]::Out.WriteLine($line)
}

try {
    $payload = $raw | ConvertFrom-Json
} catch {
    Write-StatusLine 'Weekly n/a  |  Session n/a'
    exit 0
}

$cachePath = Join-Path $env:USERPROFILE '.grok\statusline-usage-cache.json'
$agentHost = Join-Path $env:USERPROFILE '.grok\bin\agent-host.exe'

function Read-UsageCache {
    if (-not (Test-Path -LiteralPath $cachePath)) { return $null }
    try {
        return Get-Content -LiteralPath $cachePath -Raw | ConvertFrom-Json
    } catch {
        return $null
    }
}

function Write-UsageCache($usedPercent, $period, $sessions) {
    $dir = Split-Path -Parent $cachePath
    if (-not (Test-Path -LiteralPath $dir)) { return }
    if ($null -eq $sessions) {
        $existing = Read-UsageCache
        if ($existing) { $sessions = $existing.sessions }
    }
    $obj = @{
        usedPercent = $usedPercent
        period      = $period
    }
    if ($sessions) { $obj.sessions = @($sessions) }
    $tmp = "$cachePath.tmp"
    $obj | ConvertTo-Json -Compress -Depth 4 | Set-Content -LiteralPath $tmp -Encoding ascii
    Move-Item -LiteralPath $tmp -Destination $cachePath -Force
}

function Update-UsageCache {
    if (-not (Test-Path -LiteralPath $agentHost)) { return Read-UsageCache }
    $json = & $agentHost usage --json 2>$null | Out-String
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($json)) {
        return Read-UsageCache
    }
    try {
        $usage = $json | ConvertFrom-Json
    } catch {
        return Read-UsageCache
    }
    if ($null -eq $usage.usedPercent) { return Read-UsageCache }
    $period = 'weekly'
    if ($usage.period) { $period = [string]$usage.period }
    Write-UsageCache $usage.usedPercent $period
    return Read-UsageCache
}

$turnRunning = $false
if ($null -ne $payload.turn -and $null -ne $payload.turn.started_at_ms) {
    $turnRunning = $true
}

$cached = Read-UsageCache
$trigger = [string]$payload.trigger
# During a turn the row re-runs continuously. Those runs read the cache.
# A finished turn, an idle state change, a missing cache, or the timer refreshes it.
if ($trigger -eq 'refresh_interval' -or -not $turnRunning -or $null -eq $cached) {
    $cached = Update-UsageCache
}

function Format-Percent([double]$pct) {
    $text = $pct.ToString('0.##', [Globalization.CultureInfo]::InvariantCulture)
    return "$text%"
}

$pctText = 'n/a'
if ($null -ne $cached -and $null -ne $cached.usedPercent) {
    $pctText = Format-Percent ([double]$cached.usedPercent)
}

$periodLabel = 'Weekly'
if ($null -ne $cached -and $cached.period -and [string]$cached.period -ne 'weekly') {
    $periodLabel = [string]$cached.period
}

function Format-Usd([double]$usd) {
    if ($usd -eq 0) { return '$0.00' }
    $text = if ([Math]::Abs($usd) -ge 1) { '0.00' } else { '0.0000' }
    return '$' + $usd.ToString($text, [Globalization.CultureInfo]::InvariantCulture)
}

function Get-RememberedUsd($cache, $id) {
    if ($null -eq $cache -or $null -eq $cache.sessions -or [string]::IsNullOrWhiteSpace([string]$id)) {
        return $null
    }
    foreach ($row in @($cache.sessions)) {
        if ([string]$row.id -eq [string]$id -and $null -ne $row.usd) {
            return [double]$row.usd
        }
    }
    return $null
}

function Remember-SessionCost($id, [double]$usd) {
    $existing = Read-UsageCache
    $rows = @()
    if ($existing -and $existing.sessions) {
        $rows = @($existing.sessions | Where-Object { [string]$_.id -ne [string]$id })
    }
    $rows += @{ id = [string]$id; usd = $usd }
    if ($rows.Count -gt 20) { $rows = @($rows | Select-Object -Last 20) }
    $percent = $null
    $period = 'weekly'
    if ($existing) {
        $percent = $existing.usedPercent
        if ($existing.period) { $period = [string]$existing.period }
    }
    Write-UsageCache $percent $period $rows
}

function Get-RecordedLedgerUsd($usage) {
    if ($null -eq $usage -or $null -eq $usage.session) { return $null }
    if ($null -eq $usage.session.costUsdTicks) { return $null }
    return [double]$usage.session.costUsdTicks / 10000000000.0
}

$costText = 'n/a'
$recordedUsd = $null
if ($null -ne $payload.cost -and $null -ne $payload.cost.total_cost_usd) {
    $recordedUsd = [double]$payload.cost.total_cost_usd
} elseif ($payload.session_id) {
    $usagePath = Join-Path $env:USERPROFILE ".grok\agent-host\sessions\$($payload.session_id)\usage.json"
    if (Test-Path -LiteralPath $usagePath) {
        try {
            $ledger = Get-Content -LiteralPath $usagePath -Raw | ConvertFrom-Json
            $recordedUsd = Get-RecordedLedgerUsd $ledger
        } catch {
            $recordedUsd = Get-RememberedUsd $cached $payload.session_id
        }
    }
}
if ($null -ne $recordedUsd) {
    $costText = Format-Usd $recordedUsd
    $previousUsd = Get-RememberedUsd $cached $payload.session_id
    $changed = $null -eq $previousUsd -or [Math]::Abs($previousUsd - $recordedUsd) -ge 0.0000001
    if ($payload.session_id -and $changed) { Remember-SessionCost $payload.session_id $recordedUsd }
}

Write-StatusLine ("{0} {1}  |  Session {2}" -f $periodLabel, $pctText, $costText)
exit 0
