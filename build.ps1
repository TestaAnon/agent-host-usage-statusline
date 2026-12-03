$ErrorActionPreference = 'Stop'
$destDir = Join-Path $env:USERPROFILE '.grok'
New-Item -ItemType Directory -Force -Path $destDir | Out-Null
Copy-Item -Force (Join-Path $PSScriptRoot 'statusline.ps1') (Join-Path $destDir 'statusline.ps1')

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) {
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
& $csc /nologo /optimize "/out:$(Join-Path $destDir 'statusline.exe')" (Join-Path $PSScriptRoot 'statusline.cs')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Write-Host "Installed statusline.ps1 and statusline.exe in $destDir"
