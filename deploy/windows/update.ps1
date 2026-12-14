[CmdletBinding()]
param(
  [string]$InstallDir = 'C:\NewsPortal',
  [string]$ServiceName = 'NewsApi',
  [string]$BackupDir = '',
  [string]$MongoToolsDir = '',
  [switch]$SkipBackup,
  [switch]$SkipPrerequisites,
  [switch]$NonInteractive
)

$ErrorActionPreference = 'Stop'
$script:LogFile = Join-Path $env:TEMP 'NewsPortal-update.log'
Remove-Item -LiteralPath $script:LogFile -Force -ErrorAction SilentlyContinue

function Write-Log {
  param([string]$Message)
  Add-Content -LiteralPath $script:LogFile -Value "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $Message"
}

function Write-Step {
  param([string]$Message)
  Write-Host "`n==> $Message" -ForegroundColor Cyan
  Write-Log $Message
}

function Write-Ok {
  param([string]$Message)
  Write-Host "    OK  $Message" -ForegroundColor Green
  Write-Log "OK: $Message"
}

function Write-Warn {
  param([string]$Message)
  Write-Host "    !   $Message" -ForegroundColor Yellow
  Write-Log "WARN: $Message"
}

function Write-Fail {
  param([string]$Message)
  Write-Host "    ERROR: $Message" -ForegroundColor Red
  Write-Log "ERROR: $Message"
}

function Test-Administrator {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = New-Object Security.Principal.WindowsPrincipal($identity)
  return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Read-DefaultPrompt {
  param([string]$Prompt, [string]$Default)
  $value = Read-Host "$Prompt [$Default]"
  if ([string]::IsNullOrWhiteSpace($value)) { return $Default }
  return $value.Trim()
}

function Read-EnvFile {
  param([string]$Path)
  $map = @{}
  if (Test-Path -LiteralPath $Path) {
    foreach ($line in Get-Content -LiteralPath $Path) {
      if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
        $map[$Matches[1]] = $Matches[2].Trim().Trim('"').Trim("'")
      }
    }
  }
  return $map
}

function Get-DefaultBackupDir {
  if (Test-Path 'D:\') { return 'D:\Backups\News' }
  return 'C:\Backups\News'
}

function Find-MongoToolsBin {
  $candidates = @(
    $MongoToolsDir,
    'C:\ProgramData\NewsPortal\tools\bin',
    'C:\ProgramData\NewsPortal\tools\mongodb-database-tools\bin'
  )
  foreach ($candidate in $candidates) {
    if ([string]::IsNullOrWhiteSpace($candidate)) { continue }
    if (Test-Path (Join-Path $candidate 'mongodump.exe')) { return $candidate }
  }

  $command = Get-Command mongodump -ErrorAction SilentlyContinue
  if ($command) { return (Split-Path $command.Source -Parent) }

  $found = Get-ChildItem 'C:\Program Files\MongoDB\Tools' -Filter 'mongodump.exe' `
    -Recurse -ErrorAction SilentlyContinue |
    Select-Object -First 1
  if ($found) { return $found.DirectoryName }

  $found = Get-ChildItem 'C:\ProgramData\NewsPortal\tools' -Filter 'mongodump.exe' `
    -Recurse -ErrorAction SilentlyContinue |
    Select-Object -First 1
  if ($found) { return $found.DirectoryName }

  return $null
}

function Ensure-MongoTools {
  $bin = Find-MongoToolsBin
  if ($bin) { return $bin }

  if ($SkipPrerequisites) {
    throw 'mongodump.exe was not found. Install MongoDB Database Tools, or use -SkipBackup after making your own backup.'
  }

  Write-Step 'Downloading MongoDB Database Tools for backups'
  $url = 'https://fastdl.mongodb.org/tools/db/mongodb-database-tools-windows-x86_64-100.13.0.zip'
  $zip = Join-Path $env:TEMP 'mongodb-database-tools.zip'
  Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing

  $extract = 'C:\ProgramData\NewsPortal\tools\mongodb-database-tools'
  Remove-Item -LiteralPath $extract -Recurse -Force -ErrorAction SilentlyContinue
  Expand-Archive -LiteralPath $zip -DestinationPath $extract -Force

  $source = Get-ChildItem -LiteralPath $extract -Filter 'mongodump.exe' -Recurse |
    Select-Object -First 1
  if (-not $source) { throw 'MongoDB Database Tools were downloaded but mongodump.exe was not found.' }

  $target = 'C:\ProgramData\NewsPortal\tools\bin'
  New-Item -ItemType Directory -Force -Path $target | Out-Null
  Copy-Item -Path (Join-Path $source.DirectoryName '*') -Destination $target -Recurse -Force
  Write-Ok "MongoDB Database Tools installed in $target."
  return $target
}

function Invoke-DbBackup {
  param([string]$ToolsBin)
  $backupScript = Join-Path $PSScriptRoot 'deploy\backup.ps1'
  if (-not (Test-Path -LiteralPath $backupScript)) {
    throw "Backup script not found: $backupScript"
  }

  $started = Get-Date
  $arguments = @(
    '-NoProfile', '-ExecutionPolicy', 'Bypass',
    '-File', $backupScript,
    '-AppDir', $ApiDir,
    '-BackupDir', $BackupDir
  )
  if ($ToolsBin) {
    $arguments += @('-MongoToolsDir', $ToolsBin)
  }

  & powershell.exe @arguments
  if ($LASTEXITCODE -ne 0) {
    throw "Database backup failed. Nothing was changed. See $BackupDir\backup.log."
  }

  $dbArchive = Get-ChildItem -LiteralPath $BackupDir -Filter 'news-db-*.gzip' -File |
    Where-Object { $_.LastWriteTime -ge $started.AddSeconds(-2) } |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1
  $uploadsArchive = Get-ChildItem -LiteralPath $BackupDir -Filter 'news-uploads-*.zip' -File |
    Where-Object { $_.LastWriteTime -ge $started.AddSeconds(-2) } |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1

  if (-not $dbArchive) {
    throw "MongoDB backup completed but the archive was not found in $BackupDir."
  }

  return [pscustomobject]@{
    Database = $dbArchive.FullName
    Uploads = if ($uploadsArchive) { $uploadsArchive.FullName } else { $null }
  }
}

function Backup-Code {
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $staging = Join-Path $env:TEMP "news-code-backup-$stamp"
  $zip = Join-Path $BackupDir "release-before-update-$stamp.zip"
  Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
  New-Item -ItemType Directory -Force -Path (Join-Path $staging 'api'), (Join-Path $staging 'client') | Out-Null

  & robocopy $ApiDir (Join-Path $staging 'api') /E /XD uploads logs /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "Could not back up the API files (robocopy $LASTEXITCODE)." }

  & robocopy $ClientDir (Join-Path $staging 'client') /E /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "Could not back up the client files (robocopy $LASTEXITCODE)." }

  foreach ($file in @('setup.ps1', 'setup.bat', 'update.ps1', 'update.bat', 'INSTALL.md', 'DEPLOYMENT.md', 'VERSION.txt', 'CREDENTIALS.txt')) {
    $path = Join-Path $InstallDir $file
    if (Test-Path -LiteralPath $path) {
      Copy-Item -LiteralPath $path -Destination (Join-Path $staging $file) -Force
    }
  }
  $deploy = Join-Path $InstallDir 'deploy'
  if (Test-Path -LiteralPath $deploy) {
    Copy-Item -LiteralPath $deploy -Destination (Join-Path $staging 'deploy') -Recurse -Force
  }

  Compress-Archive -Path (Join-Path $staging '*') -DestinationPath $zip -Force
  Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
  return $zip
}

function Copy-Update {
  Write-Step "Copying new application files to $InstallDir"
  & robocopy (Join-Path $PSScriptRoot 'api') $ApiDir /E /XF .env CREDENTIALS.txt /XD uploads logs /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "Could not copy API files (robocopy $LASTEXITCODE)." }

  & robocopy (Join-Path $PSScriptRoot 'client') $ClientDir /E /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "Could not copy client files (robocopy $LASTEXITCODE)." }

  foreach ($file in @('setup.ps1', 'setup.bat', 'update.ps1', 'update.bat', 'INSTALL.md', 'DEPLOYMENT.md', 'VERSION.txt')) {
    $path = Join-Path $PSScriptRoot $file
    if (Test-Path -LiteralPath $path) {
      Copy-Item -LiteralPath $path -Destination (Join-Path $InstallDir $file) -Force
    }
  }
  $deploy = Join-Path $PSScriptRoot 'deploy'
  if (Test-Path -LiteralPath $deploy) {
    Copy-Item -LiteralPath $deploy -Destination (Join-Path $InstallDir 'deploy') -Recurse -Force
  }
  Write-Ok 'Application files copied.'
}

function Ensure-NodeModules {
  $sourceHasModules = Test-Path (Join-Path $PSScriptRoot 'api\node_modules\mongoose')
  $targetHasModules = Test-Path (Join-Path $ApiDir 'node_modules\mongoose')
  if ($sourceHasModules -and $targetHasModules) { return }
  Write-Step 'Installing production Node.js dependencies'
  $npm = Get-Command npm.cmd -ErrorAction SilentlyContinue
  if (-not $npm) { $npm = Get-Command npm -ErrorAction SilentlyContinue }
  if (-not $npm) { throw 'npm was not found. Use a release that includes api\node_modules.' }

  Push-Location $ApiDir
  try {
    & $npm.Source ci --omit=dev
    if ($LASTEXITCODE -ne 0) { throw 'npm ci failed.' }
  }
  finally {
    Pop-Location
  }
}

function Wait-Health {
  param([int]$PortNumber, [int]$Seconds = 45)
  $deadline = (Get-Date).AddSeconds($Seconds)
  while ((Get-Date) -lt $deadline) {
    try {
      $health = Invoke-RestMethod -Uri "http://127.0.0.1:$PortNumber/api/health" -TimeoutSec 5
      if ($health.success) { return $health }
    }
    catch { }
    Start-Sleep -Seconds 2
  }
  throw "API did not become healthy on port $PortNumber."
}

$dbBackup = $null
$codeBackup = $null
$serviceStopped = $false

try {
  Write-Log 'News Portal update started.'
  if (-not (Test-Administrator)) {
    throw 'Run update.bat as Administrator (right-click -> Run as administrator).'
  }

  $sourceDir = $PSScriptRoot
  if (-not (Test-Path (Join-Path $sourceDir 'api\dist\index.js'))) {
    throw 'update.ps1 must be in the extracted new release folder. Run update.bat from there.'
  }
  if (-not (Test-Path (Join-Path $sourceDir 'client\dist\news-portal\browser\index.html'))) {
    throw 'The new release does not contain the client build.'
  }

  if (-not $NonInteractive) {
    $InstallDir = Read-DefaultPrompt 'Install folder of the running site' $InstallDir
    if (-not $BackupDir) { $BackupDir = Get-DefaultBackupDir }
    $BackupDir = Read-DefaultPrompt 'Backup folder' $BackupDir

    Write-Host ''
    Write-Host 'This will:'
    Write-Host "  1. Back up the database, uploads and current code to $BackupDir"
    Write-Host "  2. Stop $ServiceName"
    Write-Host "  3. Copy the new api/client files to $InstallDir"
    Write-Host '  4. Run database migrations without resetting the admin password'
    Write-Host "  5. Start $ServiceName and check health"
    Write-Host ''
    $confirm = Read-Host 'Type UPDATE to continue (anything else cancels)'
    if ($confirm -ne 'UPDATE') { throw 'Update cancelled.' }
  }

  $InstallDir = [System.IO.Path]::GetFullPath($InstallDir.Trim())
  $ApiDir = Join-Path $InstallDir 'api'
  $ClientDir = Join-Path $InstallDir 'client'
  $envPath = Join-Path $ApiDir '.env'

  if (-not (Test-Path -LiteralPath $envPath)) {
    throw "No existing installation found at $InstallDir. Run setup.bat first."
  }
  if ($BackupDir) { $BackupDir = [System.IO.Path]::GetFullPath($BackupDir.Trim()) }
  else { $BackupDir = Get-DefaultBackupDir }
  New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null

  $service = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
  if (-not $service) {
    throw "Windows service $ServiceName was not found. Run setup.bat first."
  }

  $envValues = Read-EnvFile $envPath
  $port = 4000
  if ($envValues['PORT'] -match '^\d+$') { $port = [int]$envValues['PORT'] }
  $publicUrl = $envValues['PUBLIC_URL']
  if (-not $publicUrl) { $publicUrl = "http://localhost:$port" }

  if (-not $SkipBackup) {
    Write-Step 'Backing up database and uploads'
    $toolsBin = Ensure-MongoTools
    $dbBackup = Invoke-DbBackup -ToolsBin $toolsBin
    Write-Ok "Database backup: $($dbBackup.Database)"
    if ($dbBackup.Uploads) { Write-Ok "Uploads backup: $($dbBackup.Uploads)" }
  }
  else {
    Write-Warn 'Database backup skipped (-SkipBackup). Make sure you have a manual backup.'
  }

  Write-Step 'Backing up current application code'
  $codeBackup = Backup-Code
  Write-Ok "Code backup: $codeBackup"

  if ($service.Status -eq 'Running') {
    Write-Step "Stopping $ServiceName"
    Stop-Service -Name $ServiceName -Force
    $service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
    $serviceStopped = $true
    Write-Ok 'Service stopped.'
  }

  Copy-Update
  Ensure-NodeModules

  Write-Step 'Running database migrations and adding new default settings'
  Push-Location $ApiDir
  try {
    & (Get-Command node -ErrorAction Stop).Source 'dist\scripts\setup.js'
    if ($LASTEXITCODE -ne 0) { throw 'Database update failed.' }
  }
  finally {
    Pop-Location
  }
  Write-Ok 'Database updated.'

  Write-Step "Starting $ServiceName"
  Start-Service -Name $ServiceName
  $service = Get-Service -Name $ServiceName
  $service.WaitForStatus('Running', [TimeSpan]::FromSeconds(30))

  Write-Step 'Checking application health'
  $health = Wait-Health -PortNumber $port
  Write-Ok "API is healthy (uptime $([math]::Round($health.data.uptime, 1))s)."

  $version = 'unknown'
  $versionFile = Join-Path $sourceDir 'VERSION.txt'
  if (Test-Path -LiteralPath $versionFile) {
    $buildLine = Get-Content -LiteralPath $versionFile | Where-Object { $_ -match '^Built:' } | Select-Object -First 1
    if ($buildLine) { $version = $buildLine }
  }

  Copy-Item -LiteralPath $script:LogFile -Destination (Join-Path $InstallDir 'update.log') -Force -ErrorAction SilentlyContinue

  Write-Host ''
  Write-Host '============================================================' -ForegroundColor Green
  Write-Host ' Update completed successfully.' -ForegroundColor Green
  Write-Host '============================================================' -ForegroundColor Green
  Write-Host " Site:      $publicUrl"
  Write-Host " Service:   $ServiceName (running)"
  Write-Host " Version:   $version"
  Write-Host " Code backup: $codeBackup"
  if ($dbBackup) {
    Write-Host " DB backup:   $($dbBackup.Database)"
    if ($dbBackup.Uploads) { Write-Host " Uploads:     $($dbBackup.Uploads)" }
  }
  Write-Host ''
  Write-Host 'The panel admin password was not changed.' -ForegroundColor Cyan
  Write-Host 'Keep the code and database backups until the new version is verified.'
}
catch {
  Write-Fail $_.Exception.Message
  Write-Host ''
  Write-Host 'Update failed.' -ForegroundColor Red
  if ($serviceStopped) {
    Write-Host "The update stopped $ServiceName. Check its status before starting it again." -ForegroundColor Yellow
  }
  if ($codeBackup) { Write-Host "Code backup: $codeBackup" }
  if ($dbBackup) {
    Write-Host "Database backup: $($dbBackup.Database)"
    if ($dbBackup.Uploads) { Write-Host "Uploads backup: $($dbBackup.Uploads)" }
  }
  Write-Host "Log: $script:LogFile"
  Write-Host ''
  Write-Host 'Rollback outline:' -ForegroundColor Yellow
  Write-Host "  1. Stop-Service $ServiceName"
  Write-Host '  2. Extract the code backup and copy api/client back (keep .env, uploads, logs).'
  Write-Host '  3. Restore the database with deploy\restore.ps1 using the DB and uploads backups.'
  Write-Host "  4. Start-Service $ServiceName"
  if (Test-Path $InstallDir) {
    Copy-Item -LiteralPath $script:LogFile -Destination (Join-Path $InstallDir 'update.log') -Force -ErrorAction SilentlyContinue
  }
  exit 1
}
