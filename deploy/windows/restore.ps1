[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)]
  [string]$DbArchive,

  [string]$UploadsArchive = "",

  [string]$AppDir = "C:\inetpub\news\api",
  [string]$ServiceName = "NewsApi",
  [string]$MongoToolsDir = "",
  [switch]$Force
)

$ErrorActionPreference = "Stop"

if (-not $Force) {
  throw "Restore is destructive. Stop the site, verify the archive, then re-run with -Force."
}
if (-not (Test-Path $DbArchive)) {
  throw "Database archive not found: $DbArchive"
}
if ($UploadsArchive -and -not (Test-Path $UploadsArchive)) {
  throw "Uploads archive not found: $UploadsArchive"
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

$service = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
$serviceWasRunning = $null -ne $service -and $service.Status -eq "Running"

try {
  if ($serviceWasRunning) {
    Write-Host "Stopping service $ServiceName..."
    Stop-Service -Name $ServiceName -Force
    $service.WaitForStatus("Stopped", [TimeSpan]::FromSeconds(30))
  }

  $mongorestore = Find-MongoTool "mongorestore"
  $uri = Get-MongoUri

  Write-Host "Restoring database from $DbArchive ..."
  & $mongorestore "--uri=$uri" "--archive=$DbArchive" "--gzip" "--drop"
  if ($LASTEXITCODE -ne 0) {
    throw "mongorestore failed with exit code $LASTEXITCODE"
  }

  if ($UploadsArchive) {
    $uploadsDir = Join-Path $AppDir "uploads"
    New-Item -ItemType Directory -Force -Path $uploadsDir | Out-Null
    Write-Host "Replacing uploads from $UploadsArchive ..."
    Get-ChildItem -LiteralPath $uploadsDir -Force | Remove-Item -Recurse -Force
    Expand-Archive -Path $UploadsArchive -DestinationPath $uploadsDir -Force
  }

  Write-Host "Restore completed." -ForegroundColor Green
}
finally {
  if ($serviceWasRunning) {
    Write-Host "Starting service $ServiceName..."
    Start-Service -Name $ServiceName
  }
}

Start-Sleep -Seconds 3
try {
  $health = Invoke-RestMethod -Uri "http://127.0.0.1:4000/api/health" -TimeoutSec 15
  if ($health.success) {
    Write-Host "Health check passed." -ForegroundColor Green
  }
  else {
    Write-Warning "Health endpoint responded, but success was not true."
  }
}
catch {
  Write-Warning "Health check failed: $($_.Exception.Message)"
}
