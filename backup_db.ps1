# CJC Clinic - Automated MySQL Daily Backup Script
# Saves backups to C:\CJC_CLINIC_BACKUPS and keeps the last 30 days.

$ErrorActionPreference = 'Stop'

$root      = $PSScriptRoot
$backupDir = 'C:\CJC_CLINIC_BACKUPS'
$keepDays  = 30

New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
$logFile = Join-Path $backupDir 'backup.log'
$ts      = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'

# Locate XAMPP mysqldump.exe
$mysqldump = @(
    'C:\xampp\mysql\bin\mysqldump.exe',
    'D:\xampp\mysql\bin\mysqldump.exe'
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $mysqldump) {
    $msg = "[$ts] ERROR: mysqldump.exe not found in C:\xampp or D:\xampp."
    Add-Content -Path $logFile -Value $msg
    Write-Error $msg
    exit 1
}

# Read DB credentials from .env (matches backend/config/config.php)
$cfg = @{
    DB_HOST = '127.0.0.1'
    DB_NAME = 'cjc_clinic'
    DB_USER = 'root'
    DB_PASS = ''
}

$envPath = Join-Path $root '.env'
if (Test-Path $envPath) {
    foreach ($line in Get-Content -Path $envPath) {
        $trimmed = $line.Trim()
        if (-not $trimmed -or $trimmed.StartsWith('#')) { continue }
        $parts = $trimmed.Split('=', 2)
        if ($parts.Count -eq 2) {
            $key = $parts[0].Trim()
            $val = ($parts[1].Split('#', 2)[0]).Trim().Trim('"').Trim("'")
            if ($cfg.ContainsKey($key)) {
                $cfg[$key] = $val
            }
        }
    }
}

$outFile = Join-Path $backupDir "$($cfg.DB_NAME)_$ts.sql"

try {
    $env:MYSQL_PWD = $cfg.DB_PASS
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $errOutput = & $mysqldump `
        --single-transaction `
        --routines `
        --triggers `
        --hex-blob `
        -h $cfg.DB_HOST `
        -u $cfg.DB_USER `
        $cfg.DB_NAME `
        "--result-file=$outFile" 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = $prevPref
} finally {
    $env:MYSQL_PWD = ''
}

if ($exitCode -ne 0 -or -not (Test-Path $outFile) -or (Get-Item $outFile).Length -eq 0) {
    if (Test-Path $outFile) { Remove-Item $outFile -Force }
    $errText = ($errOutput | Out-String).Trim()
    $msg = "[$ts] ERROR: Backup failed (exit code $exitCode). $errText"
    Add-Content -Path $logFile -Value $msg
    Write-Error $msg
    exit 1
}

$sizeKB = [math]::Round((Get-Item $outFile).Length / 1KB, 1)
$okMsg  = "[$ts] OK: Created $outFile ($sizeKB KB)"
Add-Content -Path $logFile -Value $okMsg
Write-Host $okMsg

# Delete .sql backups older than $keepDays days
$cutoff = (Get-Date).AddDays(-$keepDays)
Get-ChildItem -Path $backupDir -Filter '*.sql' |
    Where-Object { $_.LastWriteTime -lt $cutoff } |
    Remove-Item -Force
