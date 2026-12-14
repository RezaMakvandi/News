[CmdletBinding()]
param(
  [string]$InstallDir = 'C:\NewsPortal',
  [int]$Port = 4000,
  [string]$PublicUrl = '',
  [string]$AdminEmail = 'admin@example.com',
  [string]$AdminPassword = '',
  [string]$MongoUri = '',
  [string]$MongoAdminUser = 'siteAdmin',
  [string]$MongoAdminPassword = '',
  [string]$MongoAppPassword = '',
  [string]$ServiceName = 'NewsApi',
  [string]$MongoServiceName = 'MongoDB',
  [switch]$SkipPrerequisites,
  [switch]$SkipService,
  [switch]$SkipFirewall,
  [switch]$Force,
  [switch]$NonInteractive
)

$ErrorActionPreference = 'Stop'
$script:LogFile = Join-Path $env:TEMP 'NewsPortal-install.log'
Remove-Item -LiteralPath $script:LogFile -Force -ErrorAction SilentlyContinue

function Write-Log {
  param([string]$Message)
  $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $Message"
  Add-Content -LiteralPath $script:LogFile -Value $line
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

function New-Secret {
  param([int]$Bytes = 24)
  $buffer = New-Object byte[] $Bytes
  $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
  try {
    $rng.GetBytes($buffer)
  }
  finally {
    $rng.Dispose()
  }
  return [Convert]::ToBase64String($buffer).Replace('+', '-').Replace('/', '_').TrimEnd('=')
}

function Read-DefaultPrompt {
  param([string]$Prompt, [string]$Default)
  $value = Read-Host "$Prompt [$Default]"
  if ([string]::IsNullOrWhiteSpace($value)) { return $Default }
  return $value.Trim()
}

function Read-PlainPassword {
  param([string]$Prompt)
  $secure = Read-Host $Prompt -AsSecureString
  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try {
    return [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
  }
  finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
  }
}

function Test-Administrator {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = New-Object Security.Principal.WindowsPrincipal($identity)
  return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Refresh-Path {
  $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
  $user = [Environment]::GetEnvironmentVariable('Path', 'User')
  $env:Path = "$machine;$user"
}

function Wait-Port {
  param([int]$PortNumber, [int]$Seconds = 30)
  $deadline = (Get-Date).AddSeconds($Seconds)
  while ((Get-Date) -lt $deadline) {
    $client = New-Object Net.Sockets.TcpClient
    try {
      $client.Connect('127.0.0.1', $PortNumber)
      return $true
    }
    catch {
      Start-Sleep -Seconds 1
    }
    finally {
      $client.Close()
    }
  }
  return $false
}

function Get-DefaultPublicUrl {
  param([int]$PortNumber)
  $ip = $null
  try {
    $config = Get-NetIPConfiguration -ErrorAction SilentlyContinue |
      Where-Object { $_.IPv4DefaultGateway -ne $null -and $_.IPv4Address -ne $null } |
      Select-Object -First 1
    if ($config) { $ip = $config.IPv4Address.IPAddress }
  }
  catch { }
  if (-not $ip) { $ip = 'localhost' }
  return "http://$ip`:$PortNumber"
}

function Get-MongoConfigPath {
  $service = Get-CimInstance Win32_Service -Filter "Name='$MongoServiceName'" -ErrorAction SilentlyContinue
  if ($service -and $service.PathName -match '--config\s+(?:"([^"]+)"|(\S+))') {
    if ($Matches[1]) { return $Matches[1] }
    return $Matches[2]
  }
  $config = Get-ChildItem 'C:\Program Files\MongoDB\Server\*\bin\mongod.cfg' -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending |
    Select-Object -First 1
  if ($config) { return $config.FullName }
  return $null
}

function Enable-MongoAuthorization {
  param([string]$ConfigPath)
  if (-not $ConfigPath) { throw 'Could not find mongod.cfg.' }

  $backup = "$ConfigPath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
  Copy-Item -LiteralPath $ConfigPath -Destination $backup -Force
  Write-Log "MongoDB config backup: $backup"

  $lines = New-Object System.Collections.Generic.List[string]
  Get-Content -LiteralPath $ConfigPath | ForEach-Object { $lines.Add($_) }

  $securityIndex = -1
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^\s*security\s*:\s*$') { $securityIndex = $i; break }
  }

  if ($securityIndex -ge 0) {
    $authIndex = -1
    $j = $securityIndex + 1
    while ($j -lt $lines.Count -and ($lines[$j] -match '^\s+' -or $lines[$j].Trim() -eq '')) {
      if ($lines[$j] -match '^\s*authorization\s*:') { $authIndex = $j; break }
      $j++
    }
    if ($authIndex -ge 0) {
      $lines[$authIndex] = '  authorization: enabled'
    }
    else {
      $lines.Insert($securityIndex + 1, '  authorization: enabled')
    }
  }
  else {
    $lines.Add('')
    $lines.Add('security:')
    $lines.Add('  authorization: enabled')
  }

  [System.IO.File]::WriteAllLines($ConfigPath, $lines.ToArray())
  return $backup
}

function Invoke-MongoBootstrap {
  param([string]$Action, [hashtable]$Values = @{})
  $node = (Get-Command node -ErrorAction Stop).Source
  $helper = Join-Path $ApiDir 'dist\scripts\mongo-bootstrap.js'
  if (-not (Test-Path $helper)) {
    throw "MongoDB helper not found: $helper. Use a complete release built with build-release.ps1."
  }

  $saved = @{}
  foreach ($key in $Values.Keys) {
    $saved[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
    [Environment]::SetEnvironmentVariable($key, [string]$Values[$key], 'Process')
  }

  try {
    $output = & $node $helper $Action 2>&1
    $exitCode = $LASTEXITCODE
    $text = ($output | Out-String).Trim()
    if ($exitCode -ne 0) {
      throw "MongoDB helper '$Action' failed: $text"
    }
    return $text | ConvertFrom-Json
  }
  finally {
    foreach ($key in $Values.Keys) {
      [Environment]::SetEnvironmentVariable($key, $saved[$key], 'Process')
    }
  }
}

function Ensure-Node {
  Refresh-Path
  $node = Get-Command node -ErrorAction SilentlyContinue
  if ($node) { return $node.Source }

  if ($SkipPrerequisites) {
    throw 'Node.js is not installed. Install Node.js LTS and run setup again.'
  }
  if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    throw 'Node.js is not installed and winget is not available. Install Node.js LTS manually and run setup again.'
  }

  Write-Step 'Installing Node.js LTS'
  & winget install --id OpenJS.NodeJS.LTS --exact --silent --accept-package-agreements --accept-source-agreements
  if ($LASTEXITCODE -ne 0) {
    throw 'Node.js installation failed. Install Node.js LTS manually and run setup again.'
  }
  Refresh-Path
  $node = Get-Command node -ErrorAction SilentlyContinue
  if (-not $node) {
    throw 'Node.js was installed but is not on PATH yet. Restart the server and run setup again.'
  }
  Write-Ok "Node.js installed: $($node.Source)"
  return $node.Source
}

function Ensure-Nssm {
  $nssm = Get-Command nssm -ErrorAction SilentlyContinue
  if ($nssm) { return $nssm.Source }

  $candidates = @(
    "$env:ProgramFiles\NSSM\nssm.exe",
    "$env:ProgramFiles\nssm\nssm.exe",
    'C:\ProgramData\chocolatey\bin\nssm.exe'
  )
  foreach ($candidate in $candidates) {
    if (Test-Path $candidate) { return $candidate }
  }

  if ($SkipPrerequisites) {
    throw 'NSSM is not installed. Install NSSM and run setup again.'
  }

  if (Get-Command winget -ErrorAction SilentlyContinue) {
    Write-Step 'Installing NSSM'
    & winget install --id NSSM.NSSM --exact --silent --accept-package-agreements --accept-source-agreements
    Refresh-Path
    foreach ($candidate in $candidates) {
      if (Test-Path $candidate) { return $candidate }
    }
    $nssm = Get-Command nssm -ErrorAction SilentlyContinue
    if ($nssm) { return $nssm.Source }
  }

  if (Get-Command choco -ErrorAction SilentlyContinue) {
    Write-Step 'Installing NSSM with Chocolatey'
    & choco install nssm -y --no-progress
    $candidate = 'C:\ProgramData\chocolatey\bin\nssm.exe'
    if (Test-Path $candidate) { return $candidate }
  }

  Write-Step 'Downloading NSSM'
  $tools = 'C:\ProgramData\NewsPortal\tools'
  New-Item -ItemType Directory -Force -Path $tools | Out-Null
  $zip = Join-Path $env:TEMP 'nssm-2.24.zip'
  Invoke-WebRequest -Uri 'https://nssm.cc/release/nssm-2.24.zip' -OutFile $zip -UseBasicParsing
  $extract = Join-Path $tools 'nssm-download'
  Remove-Item -LiteralPath $extract -Recurse -Force -ErrorAction SilentlyContinue
  Expand-Archive -LiteralPath $zip -DestinationPath $extract -Force
  $exe = Get-ChildItem -LiteralPath $extract -Filter nssm.exe -Recurse |
    Where-Object { $_.FullName -match '\\win64\\' } |
    Select-Object -First 1
  if (-not $exe) { throw 'NSSM was downloaded but nssm.exe was not found.' }
  $target = Join-Path $tools 'nssm.exe'
  Copy-Item -LiteralPath $exe.FullName -Destination $target -Force
  return $target
}

function Ensure-MongoDB {
  $service = Get-Service -Name $MongoServiceName -ErrorAction SilentlyContinue
  if (-not $service) {
    if ($SkipPrerequisites) {
      throw "MongoDB is not installed. Install MongoDB 8.0 Community Server and run setup again."
    }
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
      throw 'MongoDB is not installed and winget is not available. Install MongoDB 8.0 Community Server manually and run setup again.'
    }
    Write-Step 'Installing MongoDB 8.0 Community Server'
    & winget install --id MongoDB.Server --version 8.0.23 --exact --silent --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0) {
      throw 'MongoDB installation failed. Install MongoDB 8.0 Community Server manually and run setup again.'
    }
    Start-Sleep -Seconds 5
    $service = Get-Service -Name $MongoServiceName -ErrorAction SilentlyContinue
    if (-not $service) {
      throw 'MongoDB service was not found after installation. Reboot and run setup again.'
    }
    Write-Ok 'MongoDB installed.'
  }

  if ($service.Status -ne 'Running') {
    Write-Step "Starting $MongoServiceName"
    Start-Service -Name $MongoServiceName
    $service.WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
  }
  if (-not (Wait-Port 27017 30)) {
    throw 'MongoDB is not listening on 127.0.0.1:27017.'
  }
  Write-Ok 'MongoDB is running.'
}

function Copy-Release {
  param([string]$Source, [string]$Target)
  $sourceFull = [System.IO.Path]::GetFullPath($Source)
  $targetFull = [System.IO.Path]::GetFullPath($Target)
  if ($sourceFull.TrimEnd('\') -ieq $targetFull.TrimEnd('\')) {
    return
  }
  if ($targetFull.StartsWith($sourceFull.TrimEnd('\') + '\')) {
    throw 'The install folder cannot be inside the extracted release folder.'
  }

  Write-Step "Copying application to $targetFull"
  New-Item -ItemType Directory -Force -Path $targetFull | Out-Null

  & robocopy (Join-Path $sourceFull 'api') (Join-Path $targetFull 'api') /E /XF .env CREDENTIALS.txt /XD uploads logs /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "Failed to copy api files (robocopy $LASTEXITCODE)." }

  & robocopy (Join-Path $sourceFull 'client') (Join-Path $targetFull 'client') /E /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "Failed to copy client files (robocopy $LASTEXITCODE)." }

  foreach ($file in @('setup.ps1', 'setup.bat', 'INSTALL.md', 'DEPLOYMENT.md', 'VERSION.txt')) {
    $path = Join-Path $sourceFull $file
    if (Test-Path $path) { Copy-Item -LiteralPath $path -Destination (Join-Path $targetFull $file) -Force }
  }
  $deploy = Join-Path $sourceFull 'deploy'
  if (Test-Path $deploy) {
    Copy-Item -LiteralPath $deploy -Destination (Join-Path $targetFull 'deploy') -Recurse -Force
  }
  Write-Ok 'Files copied.'
}

function Read-EnvFile {
  param([string]$Path)
  $map = @{}
  if (Test-Path $Path) {
    foreach ($line in Get-Content -LiteralPath $Path) {
      if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
        $map[$Matches[1]] = $Matches[2].Trim().Trim('"').Trim("'")
      }
    }
  }
  return $map
}

function Install-ApiService {
  param([string]$NssmPath, [string]$NodeExe)
  $service = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
  if ($service) {
    Write-Step "Updating existing service $ServiceName"
    if ($service.Status -eq 'Running') {
      Stop-Service -Name $ServiceName -Force
      $service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
    }
    & $NssmPath remove $ServiceName confirm | Out-Null
    Start-Sleep -Seconds 2
  }

  $listener = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($listener) {
    throw "Port $Port is already in use by PID $($listener.OwningProcess). Choose another port or stop that process."
  }

  Write-Step "Installing Windows service $ServiceName"
  $logs = Join-Path $ApiDir 'logs'
  New-Item -ItemType Directory -Force -Path $logs | Out-Null
  $stdout = Join-Path $logs 'api.out.log'
  $stderr = Join-Path $logs 'api.err.log'

  & $NssmPath install $ServiceName $NodeExe (Join-Path $ApiDir 'dist\index.js')
  & $NssmPath set $ServiceName AppDirectory $ApiDir
  & $NssmPath set $ServiceName AppStdout $stdout
  & $NssmPath set $ServiceName AppStderr $stderr
  & $NssmPath set $ServiceName AppRotateFiles 1
  & $NssmPath set $ServiceName AppRotateOnline 1
  & $NssmPath set $ServiceName AppRotateBytes 10485760
  & $NssmPath set $ServiceName AppExit Default Restart
  & $NssmPath set $ServiceName AppRestartDelay 5000
  & $NssmPath set $ServiceName Start SERVICE_AUTO_START

  $mongoService = Get-Service -Name $MongoServiceName -ErrorAction SilentlyContinue
  $isLocalMongo = $MongoUri -match '127\.0\.0\.1:27017|localhost:27017'
  if ($mongoService -and $isLocalMongo) {
    & sc.exe config $ServiceName depend= $MongoServiceName | Out-Null
  }

  & $NssmPath start $ServiceName
  Start-Sleep -Seconds 4
  $service = Get-Service -Name $ServiceName -ErrorAction Stop
  if ($service.Status -ne 'Running') {
    throw "Service $ServiceName did not start. Check $stderr."
  }
  Write-Ok "Service $ServiceName started."
}

function Wait-Health {
  param([int]$PortNumber, [int]$Seconds = 40)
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

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
try {
  Write-Log 'News Portal setup started.'
  if (-not (Test-Administrator)) {
    throw 'Run setup.bat as Administrator (right-click -> Run as administrator).'
  }

  $sourceDir = $PSScriptRoot
  if (-not (Test-Path (Join-Path $sourceDir 'api\package.json'))) {
    throw 'setup.ps1 must be in the extracted release folder (next to api and client). Run setup.bat from there.'
  }

  $targetEnvPath = Join-Path $InstallDir 'api\.env'
  $initialEnv = Read-EnvFile $targetEnvPath
  if (-not $PSBoundParameters.ContainsKey('Port') -and $initialEnv['PORT']) {
    $Port = [int]$initialEnv['PORT']
  }
  if (-not $PSBoundParameters.ContainsKey('PublicUrl') -and $initialEnv['PUBLIC_URL']) {
    $PublicUrl = $initialEnv['PUBLIC_URL']
  }
  if (-not $PSBoundParameters.ContainsKey('AdminEmail') -and $initialEnv['BOOTSTRAP_ADMIN_EMAIL']) {
    $AdminEmail = $initialEnv['BOOTSTRAP_ADMIN_EMAIL']
  }
  if (-not $PublicUrl) { $PublicUrl = Get-DefaultPublicUrl -Port $Port }

  if (-not $NonInteractive) {
    $InstallDir = Read-DefaultPrompt 'Install folder' $InstallDir
    $Port = [int](Read-DefaultPrompt 'HTTP port' ([string]$Port))
    if (-not $PSBoundParameters.ContainsKey('PublicUrl') -and [string]::IsNullOrWhiteSpace($initialEnv['PUBLIC_URL'])) {
      $PublicUrl = Get-DefaultPublicUrl -Port $Port
    }
    $PublicUrl = Read-DefaultPrompt 'Public URL (users open this)' $PublicUrl
    $AdminEmail = Read-DefaultPrompt 'Admin email' $AdminEmail
  }

  $InstallDir = [System.IO.Path]::GetFullPath($InstallDir.Trim())
  $PublicUrl = $PublicUrl.Trim().TrimEnd('/')
  if ($PublicUrl -notmatch '^https?://') {
    throw 'Public URL must start with http:// or https://.'
  }
  if ($AdminEmail -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') {
    throw 'Admin email is not valid.'
  }
  $Port = [int]$Port
  if ($Port -lt 1 -or $Port -gt 65535) { throw 'Port must be between 1 and 65535.' }

  if (-not $SkipService) {
    $existingApi = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if ($existingApi -and $existingApi.Status -eq 'Running') {
      Write-Step "Stopping $ServiceName before update"
      Stop-Service -Name $ServiceName -Force
      $existingApi.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
      Write-Ok 'Service stopped.'
    }
  }

  Write-Step "Preparing $InstallDir"
  Copy-Release -Source $sourceDir -Target $InstallDir
  $ApiDir = Join-Path $InstallDir 'api'
  $ClientDir = Join-Path $InstallDir 'client'
  $envPath = Join-Path $ApiDir '.env'
  $logsDir = Join-Path $ApiDir 'logs'
  $uploadsDir = Join-Path $ApiDir 'uploads'
  New-Item -ItemType Directory -Force -Path $logsDir, $uploadsDir | Out-Null

  if (-not (Test-Path (Join-Path $ClientDir 'dist\news-portal\browser\index.html'))) {
    throw 'Client build not found in client\dist\news-portal\browser. Use a complete release.'
  }
  if (-not (Test-Path (Join-Path $ApiDir 'dist\index.js'))) {
    throw 'API build not found in api\dist. Use a complete release.'
  }

  $nodeExe = Ensure-Node
  $nssmPath = $null
  if (-not $SkipService) { $nssmPath = Ensure-Nssm }

  if (-not (Test-Path (Join-Path $ApiDir 'node_modules\mongoose'))) {
    Write-Step 'Installing production Node.js dependencies'
    $npm = Get-Command npm.cmd -ErrorAction SilentlyContinue
    if (-not $npm) { $npm = Get-Command npm -ErrorAction SilentlyContinue }
    if (-not $npm) {
      throw 'npm was not found. Install Node.js or use a release that includes api\node_modules.'
    }
    Push-Location $ApiDir
    try {
      & $npm.Source ci --omit=dev
      if ($LASTEXITCODE -ne 0) { throw 'npm ci failed. Use a release that includes node_modules or install dependencies manually.' }
    }
    finally {
      Pop-Location
    }
    Write-Ok 'Dependencies installed.'
  }

  $existing = Read-EnvFile $envPath
  if (Test-Path $envPath) {
    $backup = "$envPath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item -LiteralPath $envPath -Destination $backup -Force
    Write-Log "Environment backup: $backup"
  }

  $jwtSecret = $existing['JWT_SECRET']
  if ($Force -or [string]::IsNullOrWhiteSpace($jwtSecret) -or
      $jwtSecret -match '^CHANGE_ME' -or $jwtSecret.Length -lt 32) {
    $jwtSecret = New-Secret 48
  }

  $panelPassword = $AdminPassword
  if ([string]::IsNullOrWhiteSpace($panelPassword)) {
    $panelPassword = $existing['BOOTSTRAP_ADMIN_PASSWORD']
  }
  if ($Force -or [string]::IsNullOrWhiteSpace($panelPassword) -or
      $panelPassword -match '^CHANGE_ME' -or $panelPassword.Length -lt 8) {
    $panelPassword = New-Secret 18
  }

  $existingMongo = $existing['MONGODB_URI']
  if (-not $MongoUri -and $existingMongo -and $existingMongo -notmatch 'CHANGE_ME') {
    if ($NonInteractive) {
      $MongoUri = $existingMongo
    }
    else {
      $useExisting = Read-DefaultPrompt 'Existing MongoDB connection found. Use it? (Y/n)' 'Y'
      if ($useExisting -notmatch '^[nN]') { $MongoUri = $existingMongo }
    }
  }
  if (-not $MongoUri -and -not $NonInteractive) {
    $dbChoice = Read-Host 'Database: [1] Install/configure local MongoDB (recommended)  [2] Use an existing MongoDB URI  [1]'
    if ($dbChoice.Trim() -eq '2') {
      $MongoUri = (Read-Host 'Paste MongoDB URI (mongodb://user:pass@host:27017/db)').Trim()
    }
  }

  $generatedMongoAdminPassword = $null
  $useLocalMongo = $false
  $mongoReady = $false

  if ($MongoUri) {
    try {
      Write-Step 'Checking MongoDB connection'
      $null = Invoke-MongoBootstrap 'verify' @{ MONGODB_URI = $MongoUri }
      Write-Ok 'MongoDB connection works.'
      $useLocalMongo = $MongoUri -match '127\.0\.0\.1:27017|localhost:27017'
      $mongoReady = $true
    }
    catch {
      Write-Warn "MongoDB connection failed: $($_.Exception.Message)"
      if ($NonInteractive) { throw }
      $MongoUri = ''
    }
  }

  if (-not $mongoReady) {
    Ensure-MongoDB
    $useLocalMongo = $true
    $probe = Invoke-MongoBootstrap 'probe'
    $hasUsers = ($probe.adminUserCount + $probe.appUserCount) -gt 0

    if (-not $probe.authEnabled -and -not $hasUsers) {
      Write-Step 'Creating MongoDB users and enabling authentication'
      if ($MongoAdminPassword) { $mongoAdminPassword = $MongoAdminPassword }
      else { $mongoAdminPassword = New-Secret 18 }
      if ($MongoAppPassword) { $mongoAppPassword = $MongoAppPassword }
      else { $mongoAppPassword = New-Secret 18 }
      $localAdminUser = $MongoAdminUser
      if ([string]::IsNullOrWhiteSpace($localAdminUser)) { $localAdminUser = 'siteAdmin' }

      $null = Invoke-MongoBootstrap 'create-local-users' @{
        MONGO_ADMIN_USER = $localAdminUser
        MONGO_ADMIN_PASSWORD = $mongoAdminPassword
        MONGO_APP_USER = 'news_app'
        MONGO_APP_PASSWORD = $mongoAppPassword
        MONGO_APP_DB = 'zoomit'
      }

      $config = Get-MongoConfigPath
      $configBackup = Enable-MongoAuthorization -ConfigPath $config
      try {
        Restart-Service -Name $MongoServiceName -Force
        Start-Sleep -Seconds 2
        if (-not (Wait-Port 27017 30)) { throw 'MongoDB did not come back after enabling authentication.' }
        $probeAfter = Invoke-MongoBootstrap 'probe'
        if (-not $probeAfter.authEnabled) { throw 'MongoDB authentication did not activate.' }
      }
      catch {
        Copy-Item -LiteralPath $configBackup -Destination $config -Force
        Restart-Service -Name $MongoServiceName -Force -ErrorAction SilentlyContinue
        throw "Could not enable MongoDB authentication. The config was restored. Error: $($_.Exception.Message)"
      }

      $MongoAdminUser = $localAdminUser
      $MongoUri = "mongodb://news_app:$([uri]::EscapeDataString($mongoAppPassword))@127.0.0.1:27017/zoomit"
      $null = Invoke-MongoBootstrap 'verify' @{ MONGODB_URI = $MongoUri }
      $generatedMongoAdminPassword = $mongoAdminPassword
      Write-Ok 'MongoDB authentication enabled.'
    }
    else {
      Write-Warn 'MongoDB already has users or authentication enabled.'
      if ($NonInteractive) {
        throw 'MongoDB is already secured. Pass -MongoUri "mongodb://news_app:...@127.0.0.1:27017/zoomit" and run setup again.'
      }

      $uriInput = Read-Host 'Paste existing MONGODB_URI, or press Enter to use MongoDB admin credentials'
      if (-not [string]::IsNullOrWhiteSpace($uriInput)) {
        $MongoUri = $uriInput.Trim()
        $null = Invoke-MongoBootstrap 'verify' @{ MONGODB_URI = $MongoUri }
      }
      else {
        $adminUser = Read-DefaultPrompt 'MongoDB admin username' $MongoAdminUser
        $MongoAdminUser = $adminUser
        if (-not $MongoAdminPassword) { $MongoAdminPassword = Read-PlainPassword 'MongoDB admin password' }
        if ($MongoAppPassword) { $mongoAppPassword = $MongoAppPassword } else { $mongoAppPassword = New-Secret 18 }
        $null = Invoke-MongoBootstrap 'ensure-app-user' @{
          MONGO_ADMIN_USER = $adminUser
          MONGO_ADMIN_PASSWORD = $MongoAdminPassword
          MONGO_APP_USER = 'news_app'
          MONGO_APP_PASSWORD = $mongoAppPassword
          MONGO_APP_DB = 'zoomit'
        }
        $MongoUri = "mongodb://news_app:$([uri]::EscapeDataString($mongoAppPassword))@127.0.0.1:27017/zoomit"
        $null = Invoke-MongoBootstrap 'verify' @{ MONGODB_URI = $MongoUri }
        $generatedMongoAdminPassword = $MongoAdminPassword
      }
      Write-Ok 'MongoDB connection verified.'
    }
  }

  Write-Step 'Writing environment configuration'
  $envLines = @(
    'NODE_ENV=production',
    "PORT=$Port",
    "MONGODB_URI=$MongoUri",
    "JWT_SECRET=$jwtSecret",
    'JWT_EXPIRES_IN=7d',
    "CORS_ORIGIN=$PublicUrl",
    "PUBLIC_URL=$PublicUrl",
    'TRUST_PROXY=0',
    'BOOTSTRAP_ADMIN_NAME=Site Admin',
    "BOOTSTRAP_ADMIN_EMAIL=$AdminEmail",
    "BOOTSTRAP_ADMIN_PASSWORD=$panelPassword",
    'SHOP_ENABLED=true',
    'ZARINPAL_SANDBOX=true'
  )
  [System.IO.File]::WriteAllLines($envPath, [string[]]$envLines)
  Write-Ok "Environment written to $envPath"

  Write-Step 'Creating database, indexes and admin account'
  Push-Location $ApiDir
  try {
    & $nodeExe 'dist\scripts\setup.js' '--reset-admin-password'
    if ($LASTEXITCODE -ne 0) { throw 'Database setup failed. Check the output above.' }
  }
  finally {
    Pop-Location
  }
  Write-Ok 'Database ready.'

  if (-not $SkipService) {
    Install-ApiService -NssmPath $nssmPath -NodeExe $nodeExe
  }
  else {
    Write-Warn 'Service installation skipped. Start the API manually with: node dist\index.js'
  }

  if (-not $SkipFirewall -and -not $SkipService) {
    try {
      $ruleName = "News Portal (TCP $Port)"
      $rule = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
      if (-not $rule) {
        Write-Step "Opening Windows Firewall port $Port"
        New-NetFirewallRule -DisplayName $ruleName -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow | Out-Null
        Write-Ok "Firewall rule created: $ruleName"
      }
    }
    catch {
      Write-Warn "Firewall rule was not created: $($_.Exception.Message). Open TCP port $Port manually."
    }
  }

  if (-not $SkipService) {
    Write-Step 'Checking application health'
    $health = Wait-Health -PortNumber $Port
    Write-Ok "API is healthy (uptime $([math]::Round($health.data.uptime, 1))s)."
  }

  $credentialsPath = Join-Path $InstallDir 'CREDENTIALS.txt'
  $credentialLines = @(
    'NEWS PORTAL - LOCAL CREDENTIALS',
    'Delete this file after saving the values, and rotate the passwords before production.',
    '',
    "Site URL:        $PublicUrl",
    "Admin panel:     $PublicUrl/login",
    "Admin email:     $AdminEmail",
    "Admin password:  $panelPassword",
    '',
    "Install folder:  $InstallDir",
    "Service name:    $ServiceName",
    "HTTP port:       $Port",
    '',
    'MongoDB connection: stored in api\.env'
  )
  if ($generatedMongoAdminPassword) {
    $credentialLines += ''
    $credentialLines += 'MongoDB admin:'
    $credentialLines += "  Username: $MongoAdminUser"
    $credentialLines += "  Password: $generatedMongoAdminPassword"
    $credentialLines += "  URI:      mongodb://${MongoAdminUser}:$([uri]::EscapeDataString($generatedMongoAdminPassword))@127.0.0.1:27017/admin"
  }
  [System.IO.File]::WriteAllLines($credentialsPath, [string[]]$credentialLines)

  Copy-Item -LiteralPath $script:LogFile -Destination (Join-Path $InstallDir 'install.log') -Force

  $headline = ' News Portal is installed and running.'
  if ($SkipService) { $headline = ' News Portal files and database are ready.' }

  Write-Host ''
  Write-Host '============================================================' -ForegroundColor Green
  Write-Host $headline -ForegroundColor Green
  Write-Host '============================================================' -ForegroundColor Green
  Write-Host " Site:      $PublicUrl"
  Write-Host " Login:     $PublicUrl/login"
  Write-Host " Email:     $AdminEmail"
  Write-Host " Password:  see $credentialsPath"
  if (-not $SkipService) {
    Write-Host " Service:   $ServiceName (automatic)"
  }
  Write-Host " Install:   $InstallDir"
  Write-Host " Log:       $(Join-Path $InstallDir 'install.log')"
  Write-Host ''
  Write-Host 'Open the site, log in, and add your content.' -ForegroundColor Cyan
}
catch {
  Write-Fail $_.Exception.Message
  Write-Host "`nInstallation failed. Full log: $script:LogFile" -ForegroundColor Red
  if (Test-Path $InstallDir) {
    Copy-Item -LiteralPath $script:LogFile -Destination (Join-Path $InstallDir 'install.log') -Force -ErrorAction SilentlyContinue
  }
  exit 1
}
