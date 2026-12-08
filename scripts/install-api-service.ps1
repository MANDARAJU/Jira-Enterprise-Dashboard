<#
.SYNOPSIS
  Runs the Jira Dashboard API (server/server.js) in the background at Windows startup.

.DESCRIPTION
  Registers a scheduled task "Jira Dashboard API" that starts at boot (before anyone logs in)
  as SYSTEM and runs scripts\run-api.cmd, which restarts the API if it exits.
  Logs: logs\api.log in the repository root.

  Run from an Administrator PowerShell:
    .\scripts\install-api-service.ps1             # install (or update) and start
    .\scripts\install-api-service.ps1 -Uninstall  # stop and remove

  Manage afterwards:
    Get-ScheduledTask   -TaskName "Jira Dashboard API"   # status
    Stop-ScheduledTask  -TaskName "Jira Dashboard API"   # stop
    Start-ScheduledTask -TaskName "Jira Dashboard API"   # start
#>
param(
  [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'
$TaskName = 'Jira Dashboard API'
$RepoRoot = Split-Path -Parent $PSScriptRoot
$Wrapper  = Join-Path $PSScriptRoot 'run-api.cmd'
$Port     = 3000

$principal = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw 'Run this script from an Administrator PowerShell.'
}

$existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue

if ($Uninstall) {
  if ($existing) {
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Host "Removed scheduled task '$TaskName'."
  } else {
    Write-Host "Scheduled task '$TaskName' is not installed."
  }
  return
}

if (-not (Test-Path (Join-Path $RepoRoot '.env'))) { throw ".env not found in $RepoRoot" }
if (-not (Get-Command node -ErrorAction SilentlyContinue)) { throw 'node.exe is not on the PATH.' }

if ($existing) { Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue; Start-Sleep -Seconds 2 }

# Another API instance (for example one started by hand in a terminal) would block the port.
$listener = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
if ($listener) {
  $proc = Get-Process -Id $listener.OwningProcess -ErrorAction SilentlyContinue
  throw "Port $Port is already in use by PID $($listener.OwningProcess) ($($proc.ProcessName)). Stop that server first (Ctrl+C in its window), then run this script again."
}

$action    = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\cmd.exe" -Argument "/c `"$Wrapper`"" -WorkingDirectory $RepoRoot
$trigger   = New-ScheduledTaskTrigger -AtStartup
$runAs     = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
               -StartWhenAvailable -ExecutionTimeLimit ([TimeSpan]::Zero) `
               -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -MultipleInstances IgnoreNew

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $runAs -Settings $settings `
  -Description 'Runs the Jira Enterprise Dashboard Express API (port 3000) at startup. Logs: logs\api.log' -Force | Out-Null
Write-Host "Registered scheduled task '$TaskName'."

Start-ScheduledTask -TaskName $TaskName

$healthy = $false
for ($i = 0; $i -lt 20 -and -not $healthy; $i++) {
  Start-Sleep -Seconds 1
  try { $healthy = (Invoke-RestMethod "http://localhost:$Port/api/health/ready" -TimeoutSec 3).status -eq 'ready' } catch { }
}

if ($healthy) {
  Write-Host "API is running: http://localhost:$Port/api/health/ready -> ready"
} else {
  Write-Warning "API did not report ready within 20 seconds. Check $RepoRoot\logs\api.log"
  exit 1
}
