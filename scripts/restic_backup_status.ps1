$ErrorActionPreference = 'Stop'

<#
██╗     ██╗███╗   ███╗███████╗██╗  ██╗ █████╗ ██╗    ██╗██╗  ██╗
██║     ██║████╗ ████║██╔════╝██║  ██║██╔══██╗██║    ██║██║ ██╔╝
██║     ██║██╔████╔██║█████╗  ███████║███████║██║ █╗ ██║█████╔╝
██║     ██║██║╚██╔╝██║██╔══╝  ██╔══██║██╔══██║██║███╗██║██╔═██╗
███████╗██║██║ ╚═╝ ██║███████╗██║  ██║██║  ██║╚███╔███╔╝██║  ██╗
╚══════╝╚═╝╚═╝     ╚═╝╚══════╝╚═╝  ╚═╝╚═╝  ╚═╝ ╚══╝╚══╝ ╚═╝  ╚═╝
================================================================================
 SCRIPT   : Restic Backup Status                                         v1.1.0
 AUTHOR   : Limehawk.io
 DATE     : December 2026
 USAGE    : .\restic_backup_status.ps1
================================================================================
 FILE     : restic_backup_status.ps1
 DESCRIPTION : Reports whether the Restic backup is OK, FAILED or STALE
--------------------------------------------------------------------------------
 README
--------------------------------------------------------------------------------
 PURPOSE

   Tells a Level script monitor whether the backup set up by
   restic_backup_install.ps1 is healthy. It only reads two small files and
   never runs a backup.

 DATA SOURCES & PRIORITY

   - C:\ProgramData\Limehawk\Restic\Logs\backup.log (last result)
   - C:\ProgramData\Limehawk\Restic\last-success.txt (time of last good backup)

 REQUIRED INPUTS

   None

 SETTINGS

     - Stale after : 48 hours without a good backup

 BEHAVIOR

   Prints one line. The Level policy "Restic Backup" alerts when it contains
   FAILED (warning) or STALE (critical). There are no section headers, because the
   monitor compares the whole output.

 PREREQUISITES

   - Runs as SYSTEM from a Level script monitor
   - The device has the RESTIC tag

 SECURITY NOTES

   - No secrets in logs
   - Read-only

 ENDPOINTS

   - Not applicable

 EXIT CODES

   0 = Status printed
   1 = Failure (the status could not be read)

 EXAMPLE RUN

   OK: last good backup 2026-12-16T17:25:05-05:00, saved to E:\restic_backup (My Passport)

--------------------------------------------------------------------------------
 CHANGELOG
--------------------------------------------------------------------------------
 2026-12-16 v1.1.0 Shows where the last good backup was saved
 2026-12-16 v1.0.0 Initial release
================================================================================
#>

# ==== HARDCODED INPUTS ====
$installDir = 'C:\ProgramData\Limehawk\Restic'
$staleHours = 48

Set-StrictMode -Version Latest

$problems    = @()
$lastSuccess = $null
$savedTo     = ''

if (Test-Path "$installDir\Logs\backup.log") {
    $last = Get-Content "$installDir\Logs\backup.log" |
        Select-String ' (BACKUP-OK|BACKUP-FAILED|CHECK-OK|CHECK-FAILED) ' | Select-Object -Last 1
    if ("$last" -match '(BACKUP|CHECK)-FAILED') { $problems += "FAILED: $last" }
    $saved = Get-Content "$installDir\Logs\backup.log" | Select-String ' BACKUP-OK (saved to .+)$' | Select-Object -Last 1
    if ($saved) { $savedTo = ", $($saved.Matches[0].Groups[1].Value)" }
}
if (Test-Path "$installDir\last-success.txt") {
    $lastSuccess = (Get-Content "$installDir\last-success.txt" -Raw).Trim()
}

if (-not $lastSuccess) {
    $problems += 'STALE: no successful backup recorded'
} elseif (((Get-Date) - [datetime]$lastSuccess).TotalHours -gt $staleHours) {
    $problems += "STALE: last good backup $lastSuccess"
}

if ($problems.Count -gt 0) { Write-Host ($problems -join ' | ') }
else { Write-Host "OK: last good backup $lastSuccess$savedTo" }
exit 0
