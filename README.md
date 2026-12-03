# Agent-host usage status line

A Grok Build status line for the `agent-host` terminal. It shows the weekly plan usage and the dollar cost of the session on screen, at the right edge of the bottom row.

Refreshing the row does not spend tokens. The weekly figure comes from `agent-host usage`, which reads the plan limit from the background service. The session cost comes from the JSON the status line already receives.

## What you see

```text
Weekly 5.5%  |  Session $0.0123
```

The session cost is `cost.total_cost_usd` when the status payload carries it. Otherwise the script reads `costUsdTicks` from `%USERPROFILE%\.grok\agent-host\sessions\<session-id>\usage.json` and divides by 10 billion. Token counts are not turned into dollars: a short-context price applied to the session total was anywhere from 20% low to about four times the recorded cost, because long-context and fast rates are chosen per request and the total does not record that choice. When neither source has a price, the row shows `Session n/a`. A failed read of the ledger keeps the last recorded amount for that session. Amounts under one dollar keep four decimal places. A weekly percentage below 0.05% keeps two decimal places, so it does not collapse to `0%`.

## Install

1. Install the [.NET Framework 4 compiler](https://learn.microsoft.com/dotnet/framework/), which is included with Windows 10 and later, and have `agent-host.exe` on the machine at `%USERPROFILE%\.grok\bin\agent-host.exe`.
2. From this directory, run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1
```

That copies `statusline.ps1` to `%USERPROFILE%\.grok\statusline.ps1` and compiles `statusline.exe` beside it.

3. Add this table to `%USERPROFILE%\.grok\config.toml`. Keep every other key. Use your own home path:

```toml
[ui.status_line]
type = "command"
command = 'C:\Users\You\.grok\statusline.exe'
refresh_interval = 30
```

4. Quit `agent-host` and open it again. The status-line table is read at startup. Later edits to `statusline.ps1` apply on the next refresh.

The command must be the path of `statusline.exe` alone. On Windows, a command line such as `powershell -File C:\Users\...` is started as a program name. That name contains a drive letter in the middle, and Windows rejects it with os error 123 (`The filename, directory name, or volume label syntax is incorrect`). `statusline.exe` is a normal program. It reads the session JSON and runs the PowerShell script.

## Alignment

The script prints one line. Grok Build sets `COLUMNS` to the width of the status row. The script inserts spaces on the left so the text ends on the right edge of that row. The model name on the far right of the screen belongs to the prompt row, above this line in the full layout.

## Refresh, without a model call

- Every run prints `cost.total_cost_usd` from the JSON on standard input.
- `agent-host usage --json` runs when the visible session is between turns, when the cache is missing, and on the 30-second timer (`trigger` is `refresh_interval`).
- While a turn is running, the row re-runs continuously and reads the cache, so those redraws do not start a new process on every frame.

A turn that ends in the session on screen refreshes the weekly percentage on that update. A turn that ends in another session shows up on the next timer tick. `usedPercent` is cached in `%USERPROFILE%\.grok\statusline-usage-cache.json`.

`agent-host.exe` and `grok.exe` are different programs. This row calls `agent-host.exe`. On the shell route, `grok usage` with no session id cannot read the plan limit.

## Check the script

```powershell
$env:COLUMNS = '80'
'{"trigger":"state","turn":{"started_at_ms":1},"cost":{"total_cost_usd":0.0123}}' |
  powershell -NoProfile -ExecutionPolicy Bypass -File .\statusline.ps1
```

The weekly percentage in that test comes from a live `agent-host usage --json` call only when the cache is empty. A run with `turn.started_at_ms` set reuses the cache.
