[CmdletBinding()]
param(
  [string]$AppDir = "C:\inetpub\news\api",
  [string]$BackupDir = "D:\Backups\News",
  [int]$KeepDays = 14,
  [string]$MongoToolsDir = ""
)

$ErrorActionPreference = "Stop"
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"

New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
$logFile = Join-Path $BackupDir "backup.log"

function Write-Log {
  param([string]$Message)
  $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $Message"
  Write-Host $line
  Add-Content -Path $logFile -Value $line
}

function Find-MongoTool {
  param([string]$Name)

  if ($MongoToolsDir) {
    $explicit = Join-Path $MongoToolsDir "$Name.exe"
    if (Test-Path $explicit) { return $explicit }
  }

  $command = Get-Command $Name -ErrorAction SilentlyContinue
  if ($null -ne $command) { return $command.Source }

  $roots = @(
    "C:\Program Files\MongoDB\Server",
    "C:\Program Files\MongoDB\Tools",
    "C:\ProgramData\NewsPortal\tools"
  )
  foreach ($root in $roots) {
    if (-not (Test-Path $root)) { continue }
    $found = Get-ChildItem -Path $root -Filter "$Name.exe" `
      -Recurse -ErrorAction SilentlyContinue |
      Sort-Object FullName -Descending |
      Select-Object -First 1
    if ($null -ne $found) { return $found.FullName }
  }

  throw "$Name.exe was not found. Install MongoDB Database Tools or pass -MongoToolsDir."
}

function Get-MongoUri {
  $envFile = Join-Path $AppDir ".env"
  if (-not (Test-Path $envFile)) {
    throw "Environment file not found: $envFile"
  }

  $uri = $null
  foreach ($line in Get-Content -LiteralPath $envFile) {
    if ($line -match '^\s*MONGODB_URI\s*=\s*(.*)\s*$') {
      $uri = $Matches[1].Trim().Trim('"').Trim("'")
    }
  }

  if ([string]::IsNullOrWhiteSpace($uri)) {
    throw "MONGODB_URI is empty in $envFile"
  }
  return $uri
}

try {
  Write-Log "Starting backup of $AppDir"

  $mongodump = Find-MongoTool "mongodump"
  $uri = Get-MongoUri

  $dbArchive = Join-Path $BackupDir "news-db-$stamp.gzip"
  Write-Log "Database -> $dbArchive"
  & $mongodump "--uri=$uri" "--archive=$dbArchive" "--gzip"
  if ($LASTEXITCODE -ne 0) {
    throw "mongodump failed with exit code $LASTEXITCODE"
  }

  $uploadsDir = Join-Path $AppDir "uploads"
  if (Test-Path $uploadsDir) {
    $files = Get-ChildItem -LiteralPath $uploadsDir -Recurse -File -ErrorAction SilentlyContinue
    if ($files) {
      $uploadsArchive = Join-Path $BackupDir "news-uploads-$stamp.zip"
      Write-Log "Uploads  -> $uploadsArchive"
      Compress-Archive -Path (Join-Path $uploadsDir "*") -DestinationPath $uploadsArchive -Force
    }
    else {
      Write-Log "Uploads folder is empty; skipped."
    }
  }
  else {
    Write-Log "Uploads folder not found; skipped."
  }

  $cutoff = (Get-Date).AddDays(-$KeepDays)
  $expired = Get-ChildItem -LiteralPath $BackupDir -File |
    Where-Object {
      $_.LastWriteTime -lt $cutoff -and
      ($_.Name -like "news-db-*" -or $_.Name -like "news-uploads-*")
    }

  foreach ($file in $expired) {
    Remove-Item -LiteralPath $file.FullName -Force
    Write-Log "Removed old backup: $($file.Name)"
  }

  Write-Log "Backup completed. Keeping $KeepDays days in $BackupDir"
  Write-Log "Remember: copy backups off this server, and back up .env separately."
}
catch {
  Write-Log "BACKUP FAILED: $($_.Exception.Message)"
  throw
}
