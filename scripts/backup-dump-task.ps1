# Launcher for the weekly DukenyiWeeklyBackup scheduled task.
# Runs the encrypted dump and appends output to
# %LOCALAPPDATA%\Dukenyi\backup-dump.log
$ErrorActionPreference = "Continue"
Set-Location -LiteralPath (Join-Path $PSScriptRoot "..")
$log = Join-Path $env:LOCALAPPDATA "Dukenyi\backup-dump.log"
"--- $(Get-Date -Format o) ---" | Add-Content -LiteralPath $log
npm run backup:dump 2>&1 | Add-Content -LiteralPath $log
$exitCode = $LASTEXITCODE
if ($exitCode -ne 0) {
  "FAILED with exit code $exitCode at $(Get-Date -Format o)" | Add-Content -LiteralPath $log
}
exit $exitCode
