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

$costText = 'n/a'
if ($null -ne $payload.cost -and $null -ne $payload.cost.total_cost_usd) {
    $usd = [double]$payload.cost.total_cost_usd
    if ($usd -eq 0) {
        $costText = '$0.00'
    } elseif ([Math]::Abs($usd) -ge 1) {
        $costText = '${0:0.00}' -f $usd
    } else {
        $costText = '${0:0.0000}' -f $usd
    }
}

Write-StatusLine ("{0} {1}  |  Session {2}" -f $periodLabel, $pctText, $costText)
exit 0
