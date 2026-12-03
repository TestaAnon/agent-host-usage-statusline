# Grok Build status line. Reads session JSON on stdin.
# Weekly percent comes from `agent-host usage`, which reads the plan limit
# from the background service and does not start a model turn.
# Session dollars come from the stdin payload. A missing cost stays unknown.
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

function Write-UsageCache($usedPercent, $period) {
    $dir = Split-Path -Parent $cachePath
    if (-not (Test-Path -LiteralPath $dir)) { return }
    $obj = @{
        usedPercent = $usedPercent
        period      = $period
    }
    $tmp = "$cachePath.tmp"
    $obj | ConvertTo-Json -Compress | Set-Content -LiteralPath $tmp -Encoding ascii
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

$pctText = 'n/a'
if ($null -ne $cached -and $null -ne $cached.usedPercent) {
    $pctText = ('{0:0.#}%' -f [double]$cached.usedPercent)
}

$periodLabel = 'Weekly'
if ($null -ne $cached -and $cached.period -and [string]$cached.period -ne 'weekly') {
    $periodLabel = [string]$cached.period
}

function Format-Usd([double]$usd, [bool]$estimated) {
    $text = if ($usd -eq 0) {
        '$0.00'
    } elseif ([Math]::Abs($usd) -ge 1) {
        '${0:0.00}' -f $usd
    } else {
        '${0:0.0000}' -f $usd
    }
    if ($estimated) { return "~$text" }
    return $text
}

# Published grok-4.7 short-context rates, USD per token. This agent-host
# ledger stores tokens and often omits costUsdTicks, so the row prices the
# tokens when the status payload has no dollar amount. Reasoning is billed
# with output. Cached input is priced apart from the other input tokens.
function Get-LedgerUsd($usage) {
    if ($null -eq $usage) { return $null }
    $parts = @()
    if ($usage.session) { $parts += $usage.session }
    if ($null -eq $parts[0] -and $usage.modelUsage) { $parts += $usage.modelUsage.PSObject.Properties.Value }
    $ticks = 0.0
    $hasTicks = $false
    $usd = 0.0
    foreach ($part in $parts) {
        if ($null -eq $part) { continue }
        if ($null -ne $part.costUsdTicks) {
            $hasTicks = $true
            $ticks += [double]$part.costUsdTicks
            continue
        }
        $input = [double]$part.inputTokens
        $cached = [double]$part.cachedReadTokens
        $created = [double]$part.cacheCreationTokens
        $uncached = $input - $cached - $created
        if ($uncached -lt 0) { $uncached = 0 }
        $usd += ($uncached * 2.0 + $created * 2.0 + $cached * 0.5 + ([double]$part.outputTokens + [double]$part.reasoningTokens) * 6.0) / 1000000.0
    }
    if ($hasTicks) { return @{ usd = ($ticks / 10000000000.0); estimated = $false } }
    if ($usd -gt 0 -or $parts.Count -gt 0) { return @{ usd = $usd; estimated = $true } }
    return $null
}

$costText = 'n/a'
if ($null -ne $payload.cost -and $null -ne $payload.cost.total_cost_usd) {
    $costText = Format-Usd ([double]$payload.cost.total_cost_usd) $false
} elseif ($payload.session_id) {
    $usagePath = Join-Path $env:USERPROFILE ".grok\agent-host\sessions\$($payload.session_id)\usage.json"
    if (Test-Path -LiteralPath $usagePath) {
        try {
            $ledger = Get-Content -LiteralPath $usagePath -Raw | ConvertFrom-Json
            $priced = Get-LedgerUsd $ledger
            if ($null -ne $priced) { $costText = Format-Usd ([double]$priced.usd) ([bool]$priced.estimated) }
        } catch { }
    }
}

Write-StatusLine ("{0} {1}  |  Session {2}" -f $periodLabel, $pctText, $costText)
exit 0
