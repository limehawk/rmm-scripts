$ErrorActionPreference = 'Stop'

<#
██╗     ██╗███╗   ███╗███████╗██╗  ██╗ █████╗ ██╗    ██╗██╗  ██╗
██║     ██║████╗ ████║██╔════╝██║  ██║██╔══██╗██║    ██║██║ ██╔╝
██║     ██║██╔████╔██║█████╗  ███████║███████║██║ █╗ ██║█████╔╝
██║     ██║██║╚██╔╝██║██╔══╝  ██╔══██║██╔══██║██║███╗██║██╔═██╗
███████╗██║██║ ╚═╝ ██║███████╗██║  ██║██║  ██║╚███╔███╔╝██║  ██╗
╚══════╝╚═╝╚═╝     ╚═╝╚══════╝╚═╝  ╚═╝╚═╝  ╚═╝ ╚══╝╚══╝ ╚═╝  ╚═╝
================================================================================
 SCRIPT   : Restic Backup Install                                        v2.1.0
 AUTHOR   : Limehawk.io
 DATE     : December 2026
 USAGE    : .\restic_backup_install.ps1
================================================================================
 FILE     : restic_backup_install.ps1
 DESCRIPTION : Installs Restic and schedules a daily backup to a USB drive, B2 or S3
--------------------------------------------------------------------------------
 README
--------------------------------------------------------------------------------
 PURPOSE

   Sets up a daily file backup on any Windows computer. The backup goes to an
   external drive, Backblaze B2 or S3-compatible storage. Per-client settings
   come from Level custom fields, so the same script works for every client.
   It is safe to run again: it keeps the existing backup and its history.

 DATA SOURCES & PRIORITY

   - Level custom fields (device value wins over group, then organization)
   - Restic release from GitHub (SHA256-verified)

 REQUIRED INPUTS

   Level custom fields:
     - cf_restic_destination : Where the backup goes. One of:
                                 drive:My Passport   (the drive's name in Windows)
                                 b2:bucket-name
                                 s3:https://endpoint/bucket-name
     - cf_restic_password    : Backup password, 12 characters or more. Save it
                               in 1Password FIRST. Without it the backup cannot
                               be opened.

   Cloud destinations only:
     - cf_restic_key_id      : B2 keyID, or S3 access key ID
     - cf_restic_key_secret  : B2 applicationKey, or S3 secret access key

   Optional:
     - cf_restic_folders     : Folders to back up, separated by semicolons.
                               Default is every user's folder (C:\Users\*).

 SETTINGS

     - Schedule  : Daily at 12:00 local time, or when the computer is next on
     - Retention : 14 daily, 8 weekly, 12 monthly versions
     - Excludes  : AppData, ntuser files, temp files, desktop.ini, Thumbs.db

 BEHAVIOR

   The script performs the following actions in order:
   1. Validates the settings
   2. Creates C:\ProgramData\Limehawk\Restic, locked to SYSTEM + Administrators
   3. Downloads Restic and checks its SHA256
   4. Opens the existing backup, or creates a new one if there is none
   5. Saves the settings and the daily backup script
   6. Creates the scheduled task, which runs hidden as SYSTEM
   7. Runs the first backup and waits up to 20 minutes for the result
   8. Counts OneDrive files that are online only, because those are not backed up

   Each daily run backs up, removes old versions, checks the stored data and
   updates Restic. Open files are included through a Windows shadow copy. If some
   files cannot be read, the rest is still saved and the alert gives the count.

   The log shows where each backup was saved. A drive is recognized by the ID of
   the backup on it, so a changed drive letter is fine, and a different drive that
   also holds a Restic backup is never used.

 PREREQUISITES

   - Windows 10/11 or Windows Server 2016+, 64-bit
   - Runs as SYSTEM from Level
   - For a drive destination, the drive is connected and has a name
   - Run it with the Level automation "Install Restic Backup". That also adds the
     RESTIC tag, which turns on the alerts. If you run the script by itself, add
     the tag by hand

 SECURITY NOTES

   - No secrets in logs
   - Password and cloud keys are stored on the device, readable only by SYSTEM
     and Administrators
   - Mark the password and key custom fields admin-only in Level

 ENDPOINTS

   - https://github.com/restic/restic/releases - Restic download and updates
   - Backblaze B2 or the S3 endpoint (cloud destinations only)

 EXIT CODES

   0 = Success, or the first backup is still running after 20 minutes
   1 = Failure (validation, download, destination or first backup)

 EXAMPLE RUN

   [INFO] INPUT VALIDATION
   ==============================================================
     Destination : drive:My Passport
     Folders : C:\Users\*

   [RUN] INSTALL RESTIC
   ==============================================================
     restic 0.20.0 compiled with go1.27.4 on windows/amd64

   [RUN] OPEN BACKUP DESTINATION
   ==============================================================
     Repository : E:\restic_backup
     Created a new backup

   [RUN] SCHEDULE
   ==============================================================
     Task : Limehawk Restic Backup
     Runs : Daily at 12:00

   [RUN] FIRST BACKUP
   ==============================================================
     2026-12-16 17:25:05 BACKUP-OK saved to E:\restic_backup (My Passport)
     2026-12-16 17:25:10 CHECK-OK backup storage verified

   [OK] FINAL STATUS
   ==============================================================
     Result : SUCCESS

   [OK] SCRIPT COMPLETED
   ==============================================================

--------------------------------------------------------------------------------
 CHANGELOG
--------------------------------------------------------------------------------
 2026-12-16 v2.1.0 Daily run only uses the backup it was set up with, and logs
                   where it saved. Documents the Level automation
 2026-12-16 v2.0.0 Renamed from restic_b2_backup_install. Adds external drive and
                   S3 destinations, Level custom fields, OneDrive folders, open
                   files, storage checks and automatic Restic updates
 2026-03-01 v1.3.2 Resolve glob patterns in backup paths before passing to restic
 2026-03-01 v1.3.1 Fix ErrorActionPreference breaking restic init on new repos
 2026-03-01 v1.3.0 Switch from GitHub download to winget install, bump timeout to 30m
 2026-03-01 v1.2.0 Rename variables to match B2 console labels (keyID, applicationKey)
 2026-03-01 v1.1.0 Add SuperOps runtime variables for B2 credentials
 2026-03-01 v1.0.0 Initial release
================================================================================
#>

# ==== HARDCODED INPUTS (MANDATORY) ====

# --- Level custom fields (filled in by Level before the script runs) ---
$destination = @'
{{cf_restic_destination}}
'@
$repoPassword = @'
{{cf_restic_password}}
'@
$cloudKeyId = @'
{{cf_restic_key_id}}
'@
$cloudKeySecret = @'
{{cf_restic_key_secret}}
'@
$folderList = @'
{{cf_restic_folders}}
'@

# --- Restic release to install. The daily run keeps it up to date after that,
#     so this only needs a bump when an old release can no longer update itself. ---
$resticVersion = '0.20.0'
$resticSha256  = 'bba9061c3dce081701ab353ec8cb73a78be73b71a538aad560f2d1067602b7fe'

# --- Schedule and time limits ---
$backupTime      = '12:00'
$firstRunMinutes = 20
$resticSeconds   = 120

Set-StrictMode -Version Latest

# ==== STATE ====
$errorOccurred = $false
$errorText     = ""

# ==== DERIVED VALUES ====
$installDir = 'C:\ProgramData\Limehawk\Restic'
$resticExe  = "$installDir\restic.exe"
$configFile = "$installDir\config.json"
$logFile    = "$installDir\Logs\backup.log"
$taskName   = 'Limehawk Restic Backup'
$folderName = 'restic_backup'

# A field that does not exist in Level arrives as its own placeholder text
function Get-Field([string]$value) {
    $value = $value.Trim()
    if ($value -match '^\{\{.*\}\}$') { return '' }
    return $value
}
$destination    = Get-Field $destination
$repoPassword   = Get-Field $repoPassword
$cloudKeyId     = Get-Field $cloudKeyId
$cloudKeySecret = Get-Field $cloudKeySecret
$folderList     = Get-Field $folderList
if (-not $folderList) { $folderList = 'C:\Users\*' }
$folders = @($folderList -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })

function Write-Section([string]$label, [string]$name) {
    Write-Host ""
    Write-Host "[$label] $name"
    Write-Host "=============================================================="
}

# Restic retries a wrong cloud key for up to 15 minutes, so every call has a limit
function Invoke-Restic([string[]]$resticArgs) {
    $outFile = "$installDir\restic_out.tmp"
    $errFile = "$installDir\restic_err.tmp"
    $process = Start-Process $resticExe -ArgumentList $resticArgs -NoNewWindow -PassThru -RedirectStandardOutput $outFile -RedirectStandardError $errFile
    $null = $process.Handle   # without this, ExitCode is empty in PowerShell 5.1
    $finished = $process.WaitForExit($resticSeconds * 1000)
    if (-not $finished) { $process.Kill(); $process.WaitForExit() }
    $lines = @(Get-Content $outFile, $errFile | Where-Object { $_ } | Select-Object -Last 3)
    Remove-Item $outFile, $errFile -Force -ErrorAction SilentlyContinue
    # The Level console drops text in angle brackets
    $text = ($lines -join "`n  ") -replace '[<>]', ''
    $code = if ($finished) { $process.ExitCode } else { -1 }
    if (-not $finished) { $text = "No answer after $resticSeconds seconds. Last message:`n  $text" }
    return [pscustomobject]@{ Code = $code; Text = $text }
}

# ==== VALIDATION ====
if ($destination -notmatch '^(drive:.+|b2:[^:/]+.*|s3:https?://.+/.+)$') {
    $errorOccurred = $true
    $errorText += "- cf_restic_destination must be drive:NAME, b2:BUCKET or s3:https://ENDPOINT/BUCKET.`n"
}
if ($repoPassword.Length -lt 12) {
    $errorOccurred = $true
    $errorText += "- cf_restic_password is missing or shorter than 12 characters. Save it in 1Password first.`n"
}
if ($destination -match '^(b2|s3):' -and (-not $cloudKeyId -or -not $cloudKeySecret)) {
    $errorOccurred = $true
    $errorText += "- cf_restic_key_id and cf_restic_key_secret are required for cloud destinations.`n"
}
if (@($folders | Where-Object { $_ -notmatch '^[A-Za-z]:\\' }).Count -gt 0) {
    $errorOccurred = $true
    $errorText += "- cf_restic_folders must be full paths such as C:\Users\*, separated by semicolons.`n"
}
if ($errorOccurred) {
    Write-Section 'ERROR' 'ERROR OCCURRED'
    Write-Host $errorText
    Write-Section 'ERROR' 'SCRIPT COMPLETED'
    exit 1
}

Write-Section 'INFO' 'INPUT VALIDATION'
Write-Host "  Destination : $destination"
Write-Host "  Folders : $($folders -join '; ')"

# ==== DAILY BACKUP SCRIPT (written to the device) ====
$backupScript = @'
# Limehawk daily Restic backup. Written by restic_backup_install.ps1.
$d = 'C:\ProgramData\Limehawk\Restic'; $exe = "$d\restic.exe"; $log = "$d\Logs\backup.log"
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch {}
function Log($level, $message) { Add-Content $log ("{0} {1} {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $level, $message) -Encoding UTF8 }
function LogTail($lines, $count) { $lines | Where-Object { $_ } | Select-Object -Last $count | ForEach-Object { Log 'INFO' $_ } }
if ((Test-Path $log) -and (Get-Item $log).Length -gt 5MB) { Move-Item $log "$log.old" -Force }

$c = Get-Content "$d\config.json" -Raw | ConvertFrom-Json
$env:RESTIC_PASSWORD_FILE = "$d\password.txt"; $env:RESTIC_CACHE_DIR = "$d\cache"
$isDrive = $c.repository -like 'drive:*'
if ($isDrive) {
    # The drive letter can change, so find the drive by the ID of the backup on it
    $folder = $c.repository.Substring(6); $repo = $null
    foreach ($v in Get-Volume | Where-Object DriveLetter) {
        $try = "$($v.DriveLetter):\$folder"
        if (-not (Test-Path "$try\config")) { continue }
        $id = "$(& $exe -r $try cat config 2>$null)" -replace '(?s)^.*"id":\s*"([0-9a-f]+)".*$', '$1'
        if ($id -eq $c.repositoryId) { $repo = $try; $where = "$try ($($v.FileSystemLabel))"; break }
    }
    if (-not $repo) { Log 'BACKUP-FAILED' 'the backup drive is not connected'; exit 1 }
} else {
    $repo = $c.repository; $where = $repo
    $env:B2_ACCOUNT_ID = $c.keyId; $env:B2_ACCOUNT_KEY = $c.keySecret
    $env:AWS_ACCESS_KEY_ID = $c.keyId; $env:AWS_SECRET_ACCESS_KEY = $c.keySecret
}
$env:RESTIC_REPOSITORY = $repo

# Wildcards are resolved on every run, so new user accounts are picked up
$paths = @($c.folders | ForEach-Object { Get-Item $_ -ErrorAction SilentlyContinue } | Where-Object { $_.FullName -ne 'C:\Users\Public' } | ForEach-Object { $_.FullName })
if (-not $paths) { Log 'BACKUP-FAILED' 'none of the folders to back up exist'; exit 1 }

& $exe unlock *>$null
$out = & $exe backup @paths --host $c.host --tag daily --use-fs-snapshot --exclude-cloud-files --exclude 'C:\Users\*\AppData' --exclude 'C:\Users\*\ntuser*' --exclude desktop.ini --exclude Thumbs.db --exclude '*.tmp' --exclude '~$*' 2>&1 | ForEach-Object { "$_" }
$rc = $LASTEXITCODE; LogTail $out 25
# Exit code 3 means the backup was saved, but some files could not be read
$partial = $rc -eq 3; $unread = @($out -match '^error: ').Count
if ($rc -notin 0, 3) { Log 'BACKUP-FAILED' "restic backup exit code $rc"; exit 1 }
Log 'BACKUP-OK' "saved to $where"; Set-Content "$d\last-success.txt" (Get-Date -Format o)

$out = & $exe forget --host $c.host --tag daily --group-by host --keep-daily 14 --keep-weekly 8 --keep-monthly 12 --prune 2>&1 | ForEach-Object { "$_" }
if ($LASTEXITCODE -ne 0) { LogTail $out 10; Log 'CLEANUP-FAILED' 'old versions were not removed' }

# Reading data back is free on a drive but billed as a download in the cloud
$checkArgs = @('check'); if ($isDrive) { $checkArgs += '--read-data-subset=5%' }
$out = & $exe @checkArgs 2>&1 | ForEach-Object { "$_" }
if ($LASTEXITCODE -ne 0) { LogTail $out 10; Log 'CHECK-FAILED' 'the stored backup has errors'; exit 1 }
Log 'CHECK-OK' 'backup storage verified'

# Restic checks its publisher's signature before it replaces itself
$out = & $exe self-update 2>&1 | ForEach-Object { "$_" }; $rc = $LASTEXITCODE
Log $(if ($rc) { 'UPDATE-FAILED' } else { 'UPDATE-OK' }) ($out | Select-Object -Last 1)

# Logged last, because the status script reads the last BACKUP or CHECK line
if ($partial) { Log 'BACKUP-FAILED' "backup saved, but files that could not be read: $unread"; exit 1 }
exit 0
'@

try {
    # ==== INSTALL RESTIC ====
    Write-Section 'RUN' 'INSTALL RESTIC'

    # Files here run as SYSTEM, and any user can create folders in ProgramData,
    # so stop if a user account made this folder before we did
    foreach ($dir in (Split-Path $installDir), $installDir) {
        if (-not (Test-Path $dir)) { continue }
        $ownerSid = (Get-Acl $dir).GetOwner([Security.Principal.SecurityIdentifier]).Value
        if ($ownerSid -notin 'S-1-5-18', 'S-1-5-32-544') {
            throw "$dir belongs to a user account, not to Administrators. Look at what is in it, then remove it and run this again."
        }
    }
    New-Item "$installDir\Logs", "$installDir\cache" -ItemType Directory -Force | Out-Null
    & icacls.exe $installDir /setowner '*S-1-5-32-544' /T /C /Q | Out-Null
    & icacls.exe $installDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not lock $installDir" }
    & icacls.exe "$installDir\*" /reset /T /C /Q | Out-Null
    $openRules = @((Get-Acl $installDir).Access | Where-Object {
        $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value -notin 'S-1-5-18', 'S-1-5-32-544' })
    if ($openRules.Count -gt 0) { throw "$installDir is still open to other accounts" }

    if (-not (Test-Path $resticExe) -or (Invoke-Restic @('version')).Code -ne 0) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        $name = "restic_${resticVersion}_windows_amd64"
        $zip  = "$installDir\restic.zip"
        Invoke-WebRequest "https://github.com/restic/restic/releases/download/v$resticVersion/$name.zip" -OutFile $zip -UseBasicParsing
        if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $resticSha256) {
            Remove-Item $zip -Force
            throw 'The Restic download does not match its expected SHA256'
        }
        Expand-Archive $zip $installDir -Force
        Move-Item "$installDir\$name.exe" $resticExe -Force
        Remove-Item $zip -Force
    }
    Write-Host "  $((Invoke-Restic @('version')).Text)"

    # ==== OPEN BACKUP DESTINATION ====
    Write-Section 'RUN' 'OPEN BACKUP DESTINATION'

    # Keep the original computer name, so a rename does not start a new backup
    $hostLabel = $env:COMPUTERNAME
    $repoValue = ''
    if (Test-Path $configFile) {
        $old = Get-Content $configFile -Raw | ConvertFrom-Json
        $hostLabel = $old.host
        if ($old.destination -eq $destination) { $repoValue = $old.repository }
    }

    if ($destination -like 'drive:*') {
        $label  = $destination.Substring(6).Trim()
        $volume = @(Get-Volume | Where-Object { $_.DriveLetter -and $_.FileSystemLabel -eq $label -and "$($_.DriveLetter):" -ne $env:SystemDrive })
        if ($volume.Count -ne 1) { throw "Found $($volume.Count) connected drives named '$label'. Exactly one is needed." }
        $repoValue = "drive:$folderName"
        $repo      = "$($volume[0].DriveLetter):\$folderName"
    } else {
        if (-not $repoValue) {
            $base = $destination.TrimEnd('/')
            # B2 separates the bucket from the path with a colon
            $join = if ($base -match '^b2:[^:]+$') { ':' } else { '/' }
            $repoValue = "$base$join$hostLabel"
        }
        $repo = $repoValue
        $env:B2_ACCOUNT_ID = $cloudKeyId;     $env:B2_ACCOUNT_KEY = $cloudKeySecret
        $env:AWS_ACCESS_KEY_ID = $cloudKeyId; $env:AWS_SECRET_ACCESS_KEY = $cloudKeySecret
    }
    Write-Host "  Repository : $repo"
    $env:RESTIC_REPOSITORY = $repo
    $env:RESTIC_PASSWORD   = $repoPassword
    $env:RESTIC_CACHE_DIR  = "$installDir\cache"

    # Exit code 10 means there is no backup here yet, 12 means a wrong password
    $open = Invoke-Restic @('cat', 'config')
    if ($open.Code -eq 10) {
        $init = Invoke-Restic @('init')
        if ($init.Code -ne 0) { throw "Could not create the backup: $($init.Text)" }
        Write-Host "  Created a new backup"
    } elseif ($open.Code -eq 12) {
        throw 'A backup already exists here, and cf_restic_password does not open it. Nothing was changed.'
    } elseif ($open.Code -ne 0) {
        throw "Could not open the destination: $($open.Text)"
    } else {
        Write-Host "  Opened the existing backup"
    }
    if ((Invoke-Restic @('cat', 'config')).Text -notmatch '"id":\s*"([0-9a-f]+)"') { throw 'Could not read the ID of the backup' }
    $repoId = $Matches[1]

    # ==== SCHEDULE ====
    Write-Section 'RUN' 'SCHEDULE'
    $utf8 = New-Object Text.UTF8Encoding $false
    $config = [ordered]@{
        destination = $destination; repository = $repoValue; repositoryId = $repoId
        host = $hostLabel
        folders = $folders; keyId = $cloudKeyId; keySecret = $cloudKeySecret
    }
    [IO.File]::WriteAllText("$installDir\password.txt", $repoPassword, $utf8)
    [IO.File]::WriteAllText($configFile, ($config | ConvertTo-Json), $utf8)
    [IO.File]::WriteAllText("$installDir\backup.ps1", $backupScript, $utf8)

    $action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$installDir\backup.ps1`""
    $trigger   = New-ScheduledTaskTrigger -Daily -At $backupTime
    $principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Days 3)
    Register-ScheduledTask -TaskName $taskName -Description 'Daily file backup managed by Limehawk' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    Write-Host "  Task : $taskName"
    Write-Host "  Runs : Daily at $backupTime"

    # ==== FIRST BACKUP ====
    Write-Section 'RUN' 'FIRST BACKUP'
    $started  = Get-Date
    $deadline = $started.AddMinutes($firstRunMinutes)
    Start-ScheduledTask -TaskName $taskName
    do { Start-Sleep -Seconds 5 } while ((Get-ScheduledTask -TaskName $taskName).State -eq 'Running' -and (Get-Date) -lt $deadline)

    $stillRunning = (Get-ScheduledTask -TaskName $taskName).State -eq 'Running'
    $results = @()
    if (Test-Path $logFile) {
        $stamp   = $started.ToString('yyyy-MM-dd HH:mm:ss')
        $results = @(Get-Content $logFile -Encoding UTF8 | Where-Object { $_.Length -ge 19 -and $_.Substring(0, 19) -ge $stamp })
    }
    $results | ForEach-Object { Write-Host "  $_" }
    if ($stillRunning) {
        Write-Host "  [WARN] Still running after $firstRunMinutes minutes. It continues in the background."
    } elseif (-not ($results -match ' BACKUP-OK ') -or ($results -match ' (BACKUP|CHECK)-FAILED ')) {
        throw 'Restic is installed and scheduled, but the first backup had a problem. The lines above show it.'
    }

    # ==== ONEDRIVE ====
    # 0x400000 (recall on data access) is the same mark Restic uses to skip a file
    $onlineOnly = @(Get-ChildItem 'C:\Users\*\OneDrive*' -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object { [int]$_.Attributes -band 0x400000 }).Count
    if ($onlineOnly -gt 0) {
        Write-Section 'WARN' 'ONEDRIVE'
        Write-Host "  Online-only files NOT in the backup : $onlineOnly"
        Write-Host "  Set OneDrive to 'Always keep on this device' to include them."
    }
} catch {
    Write-Section 'ERROR' 'ERROR OCCURRED'
    Write-Host "  $($_.Exception.Message)"
    Write-Section 'ERROR' 'SCRIPT COMPLETED'
    exit 1
}

Write-Section 'OK' 'FINAL STATUS'
Write-Host "  Result : SUCCESS"
Write-Host "  Alerts : Need the RESTIC tag in Level (the Install Restic Backup automation adds it)"
Write-Section 'OK' 'SCRIPT COMPLETED'
exit 0
