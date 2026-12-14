[CmdletBinding()]
param(
  [string]$OutDir = "",
  [switch]$SkipInstall,
  [switch]$SkipTypecheck,
  [switch]$SkipNodeModules
)

$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
if ([string]::IsNullOrWhiteSpace($OutDir)) {
  $OutDir = Join-Path $repoRoot "release"
}
$outDir = [System.IO.Path]::GetFullPath($OutDir)

$serverDir = Join-Path $repoRoot "server"
$clientDir = Join-Path $repoRoot "client"

Write-Host "Repository : $repoRoot"
Write-Host "Output     : $outDir"

if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
  throw "Node.js is not installed or not on PATH."
}
if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
  throw "npm is not installed or not on PATH."
}

# ---------------------------------------------------------------------------
# Build the API
# ---------------------------------------------------------------------------
Push-Location $serverDir
try {
  if (-not $SkipInstall) {
    Write-Host "`n==> Installing server dependencies (npm ci)"
    npm ci
    if ($LASTEXITCODE -ne 0) { throw "npm ci failed in server/." }
  }

  if (-not $SkipTypecheck) {
    Write-Host "`n==> Typechecking server"
    npm run typecheck
    if ($LASTEXITCODE -ne 0) { throw "Server typecheck failed." }
  }

  Write-Host "`n==> Building server"
  npm run build
  if ($LASTEXITCODE -ne 0) { throw "Server build failed." }
}
finally {
  Pop-Location
}

# ---------------------------------------------------------------------------
# Build the Angular client
# ---------------------------------------------------------------------------
Push-Location $clientDir
try {
  if (-not $SkipInstall) {
    Write-Host "`n==> Installing client dependencies (npm ci)"
    npm ci
    if ($LASTEXITCODE -ne 0) { throw "npm ci failed in client/." }
  }

  Write-Host "`n==> Building client"
  npm run build
  if ($LASTEXITCODE -ne 0) { throw "Client build failed." }
}
finally {
  Pop-Location
}

$serverEntry = Join-Path $serverDir "dist\index.js"
$clientIndex = Join-Path $clientDir "dist\news-portal\browser\index.html"
if (-not (Test-Path $serverEntry)) { throw "Server build output not found: $serverEntry" }
if (-not (Test-Path $clientIndex)) { throw "Client build output not found: $clientIndex" }

# ---------------------------------------------------------------------------
# Assemble the release folder
#
#   release/
#     api/
#       dist/                               compiled Express API
#       node_modules/                       production dependencies
#       package.json, package-lock.json
#       .env.example                        production template
#       uploads/                            runtime uploads
#     client/
#       dist/news-portal/browser/           built Angular app
#     deploy/
#       backup.ps1, restore.ps1
#     setup.bat, setup.ps1                  one-click installer
#     update.bat, update.ps1                one-click updater
#     INSTALL.md, DEPLOYMENT.md
#     VERSION.txt
# ---------------------------------------------------------------------------
if (Test-Path $outDir) {
  Write-Host "`n==> Cleaning previous release at $outDir"
  Remove-Item -LiteralPath $outDir -Recurse -Force
}

$apiOut = Join-Path $outDir "api"
$clientOut = Join-Path $outDir "client"
$deployOut = Join-Path $outDir "deploy"
New-Item -ItemType Directory -Force -Path $apiOut, $clientOut, $deployOut | Out-Null

Write-Host "`n==> Copying server build"
Copy-Item -Path (Join-Path $serverDir "dist") -Destination (Join-Path $apiOut "dist") -Recurse -Force
Copy-Item -Path (Join-Path $serverDir "package.json") -Destination $apiOut -Force
Copy-Item -Path (Join-Path $serverDir "package-lock.json") -Destination $apiOut -Force
Copy-Item -Path (Join-Path $serverDir ".env.production.example") -Destination (Join-Path $apiOut ".env.example") -Force
New-Item -ItemType Directory -Force -Path (Join-Path $apiOut "uploads") | Out-Null
Set-Content -Path (Join-Path $apiOut "uploads\.gitkeep") -Value ""

if (-not $SkipNodeModules) {
  Write-Host "==> Installing production Node.js dependencies into release/api"
  Push-Location $apiOut
  try {
    npm ci --omit=dev
    if ($LASTEXITCODE -ne 0) { throw "npm ci --omit=dev failed in release/api." }
  }
  finally {
    Pop-Location
  }
  if (-not (Test-Path (Join-Path $apiOut "node_modules\mongoose"))) {
    throw "Production node_modules were not created in release/api."
  }
}

Write-Host "==> Copying client build"
Copy-Item -Path (Join-Path $clientDir "dist") -Destination $clientOut -Recurse -Force
Copy-Item -Path (Join-Path $repoRoot "deploy\iis\site.web.config") `
  -Destination (Join-Path $clientOut "dist\news-portal\browser\web.config") -Force

Write-Host "==> Copying deployment files"
Copy-Item -Path (Join-Path $repoRoot "INSTALL.md") -Destination $outDir -Force
Copy-Item -Path (Join-Path $repoRoot "DEPLOYMENT.md") -Destination $outDir -Force
Copy-Item -Path (Join-Path $PSScriptRoot "setup.ps1") -Destination $outDir -Force
Copy-Item -Path (Join-Path $PSScriptRoot "setup.bat") -Destination $outDir -Force
Copy-Item -Path (Join-Path $PSScriptRoot "update.ps1") -Destination $outDir -Force
Copy-Item -Path (Join-Path $PSScriptRoot "update.bat") -Destination $outDir -Force
Copy-Item -Path (Join-Path $PSScriptRoot "backup.ps1") -Destination $deployOut -Force
Copy-Item -Path (Join-Path $PSScriptRoot "restore.ps1") -Destination $deployOut -Force

$commit = "unknown"
if (Get-Command git -ErrorAction SilentlyContinue) {
  Push-Location $repoRoot
  try {
    $commit = (& git rev-parse --short HEAD 2>$null)
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($commit)) { $commit = "unknown" }
  }
  finally {
    Pop-Location
  }
}

@(
  "Built:  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
  "Commit: $commit"
  "Node:   $(node --version)"
  "npm:    $(npm --version)"
) | Set-Content -Path (Join-Path $outDir "VERSION.txt") -Encoding UTF8

$zipPath = "$outDir.zip"
if (Test-Path $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
Write-Host "`n==> Creating $zipPath"
Compress-Archive -Path (Join-Path $outDir "*") -DestinationPath $zipPath -Force

Write-Host ""
Write-Host "Release ready:" -ForegroundColor Green
Write-Host "  Folder: $outDir"
Write-Host "  Zip:    $zipPath"
Write-Host ""
Write-Host "Next: copy the zip to the customer server, extract it, and run setup.bat."
Write-Host "Read INSTALL.md for the simple installation steps."
