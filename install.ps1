#Requires -Version 5.1
<#
.SYNOPSIS
  Lumira One-Click Installer & Docker Stack Manager for Windows (Chinese + English, stacked lines)
.EXAMPLE
  .\install.ps1
  .\install.ps1 status
  .\install.ps1 stop
  .\install.ps1 restart
  .\install.ps1 logs
#>
param(
  [Parameter(Position = 0)]
  [string]$Action = "start",
  [Parameter(Position = 1, ValueFromRemainingArguments = $true)]
  [string[]]$ExtraArgs
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$Line = "================================================================"
$RepoUrl = if ($env:LUMIRA_REPO_URL) { $env:LUMIRA_REPO_URL } else { "https://github.com/johntao2004/lumira-next.git" }
$RepoBranch = if ($env:LUMIRA_BRANCH) { $env:LUMIRA_BRANCH } else { "main" }
$InstallDir = if ($env:LUMIRA_INSTALL_DIR) { $env:LUMIRA_INSTALL_DIR } else { ".\lumira-next" }
$StartTime = Get-Date

function Write-Banner([string]$Zh, [string]$En) {
  Write-Host ""
  Write-Host $Line -ForegroundColor Cyan
  Write-Host "  $Zh" -ForegroundColor Cyan
  Write-Host "  $En" -ForegroundColor DarkCyan
  Write-Host $Line -ForegroundColor Cyan
}

function Write-Step([string]$Num, [string]$Zh, [string]$En) {
  Write-Host "[$Num] " -NoNewline -ForegroundColor Blue
  Write-Host $Zh -ForegroundColor White
  Write-Host "      $En" -ForegroundColor DarkGray
}

function Write-Ok([string]$Zh, [string]$En) {
  Write-Host "  [OK] $Zh" -ForegroundColor Green
  Write-Host "       $En" -ForegroundColor DarkGray
}

function Write-Info([string]$Zh, [string]$En) {
  Write-Host "  -> $Zh" -ForegroundColor Yellow
  Write-Host "     $En" -ForegroundColor DarkGray
}

function Write-Dim([string]$Zh, [string]$En) {
  Write-Host "     $Zh" -ForegroundColor DarkGray
  Write-Host "     $En" -ForegroundColor DarkGray
}

function Fail([string]$Zh, [string]$En) {
  Write-Host ""
  Write-Host "[ERROR] $Zh" -ForegroundColor Red
  Write-Host "        $En" -ForegroundColor Red
  exit 1
}

function Elapsed-Sec([datetime]$Since) {
  return "{0}s" -f [int]((Get-Date) - $Since).TotalSeconds
}

function Show-LogTail([string]$LogFile, [int]$Lines = 30) {
  if (Test-Path $LogFile) {
    Write-Host ""
    Write-Host "--- 日志末尾 ($Lines 行): $LogFile ---" -ForegroundColor Red
    Write-Host "--- Last $Lines lines of $LogFile ---" -ForegroundColor Red
    Get-Content -Path $LogFile -Tail $Lines -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_ }
    Write-Host "----------------------------------------" -ForegroundColor Red
  }
}

function Run-QuietAllowFail([string]$Zh, [string]$En, [string]$LogFile, [string]$Exe, [string[]]$Arguments) {
  $dir = Split-Path -Parent $LogFile
  if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  Write-Info "$Zh..." "$En..."
  $stepStart = Get-Date
  $errFile = "$LogFile.err"
  $proc = Start-Process -FilePath $Exe -ArgumentList $Arguments -NoNewWindow -PassThru `
    -RedirectStandardOutput $LogFile -RedirectStandardError $errFile
  $ticks = 0
  while (-not $proc.HasExited) {
    Start-Sleep -Seconds 2
    $ticks += 2
    if ($ticks % 16 -eq 0) {
      Write-Dim "...仍在执行中，已耗时 ${ticks}s" "...Still working (${ticks}s)"
    }
  }
  if (Test-Path $errFile) {
    Get-Content -Path $errFile -ErrorAction SilentlyContinue | Add-Content -Path $LogFile -Encoding UTF8
    Remove-Item -Path $errFile -Force -ErrorAction SilentlyContinue
  }
  if ($proc.ExitCode -eq 0) {
    $used = Elapsed-Sec $stepStart
    Write-Ok "${Zh}完成 ($used)" "${En} done ($used)"
    return $true
  }
  return $false
}

function Run-Quiet([string]$Zh, [string]$En, [string]$LogFile, [string]$Exe, [string[]]$Arguments) {
  $ok = Run-QuietAllowFail $Zh $En $LogFile $Exe $Arguments
  if (-not $ok) {
    Show-LogTail -LogFile $LogFile -Lines 30
    Fail "${Zh}失败，完整日志: $LogFile" "${En} failed. Full log: $LogFile"
  }
}

function Refresh-Path {
  $machinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
  $userPath = [System.Environment]::GetEnvironmentVariable("Path", "User")
  $env:Path = "$machinePath;$userPath"
}

function Ensure-Docker([string]$LogFile) {
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    if (Get-Command winget -ErrorAction SilentlyContinue) {
      Run-Quiet "未检测到 Git，正在通过 winget 自动安装" "Git not found; installing via winget" $LogFile `
        "winget" @("install", "--id", "Git.Git", "-e", "--silent", "--accept-package-agreements", "--accept-source-agreements")
      Refresh-Path
    } else {
      Fail "未检测到 Git，请安装 Git for Windows 后重试" "Git not found; install Git for Windows and re-run."
    }
  }

  if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    if (Get-Command winget -ErrorAction SilentlyContinue) {
      Run-Quiet "未检测到 Docker，正在通过 winget 自动安装 Docker Desktop" "Docker not found; installing Docker Desktop via winget" $LogFile `
        "winget" @("install", "--id", "Docker.DockerDesktop", "-e", "--silent", "--accept-package-agreements", "--accept-source-agreements")
      Refresh-Path
    } else {
      Fail "未检测到 Docker Desktop，请先安装 Docker Desktop for Windows 后重试" "Docker Desktop not found; install Docker Desktop and re-run."
    }
  }

  & docker info *> $null
  if ($LASTEXITCODE -ne 0) {
    Write-Info "正在启动 Docker Desktop，等待引擎就绪..." "Starting Docker Desktop and waiting for engine..."
    $desktopExe = Join-Path $env:ProgramFiles "Docker\Docker\Docker Desktop.exe"
    if (Test-Path $desktopExe) {
      Start-Process -FilePath $desktopExe | Out-Null
    }
    $waited = 0
    while ($waited -lt 90) {
      Start-Sleep -Seconds 2
      $waited += 2
      & docker info *> $null
      if ($LASTEXITCODE -eq 0) { break }
    }
    & docker info *> $null
    if ($LASTEXITCODE -ne 0) {
      Fail "等待 Docker Desktop 启动超时，请确认已打开 Docker Desktop 后重试" "Timed out waiting for Docker Desktop."
    }
  }

  & docker compose version *> $null
  if ($LASTEXITCODE -ne 0) {
    Fail "未检测到 Docker Compose v2，请升级 Docker Desktop 后重试" "Docker Compose v2 is required."
  }
}

function Resolve-ProjectDir([string]$LogFile) {
  if (Test-Path (Join-Path (Get-Location) "deploy\compose.yml")) {
    $dir = (Get-Location).Path
    Write-Ok "使用当前项目目录: $dir" "Using current directory: $dir"
    return $dir
  }
  if (Test-Path (Join-Path $InstallDir "deploy\compose.yml")) {
    $dir = (Resolve-Path $InstallDir).Path
    Write-Ok "已检测到安装目录: $dir" "Using existing directory: $dir"
    return $dir
  }
  Run-Quiet "正在拉取 Lumira 源码 ($RepoBranch)" "Cloning Lumira repository ($RepoBranch)" $LogFile `
    "git" @("clone", "--branch", $RepoBranch, "--depth", "1", $RepoUrl, $InstallDir)
  return (Resolve-Path $InstallDir).Path
}

function New-RandomHex([int]$Bytes) {
  $buf = New-Object byte[] $Bytes
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  $rng.GetBytes($buf)
  $rng.Dispose()
  return ([System.BitConverter]::ToString($buf) -replace "-", "").ToLowerInvariant()
}

function New-RandomBase64([int]$Bytes) {
  $buf = New-Object byte[] $Bytes
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  $rng.GetBytes($buf)
  $rng.Dispose()
  return [System.Convert]::ToBase64String($buf)
}

function ConvertTo-UInt32Ip([string]$Ip) {
  $parts = $Ip.Split('.')
  return ([uint32]$parts[0] -shl 24) -bor ([uint32]$parts[1] -shl 16) -bor ([uint32]$parts[2] -shl 8) -bor ([uint32]$parts[3])
}

function Test-CidrOverlap([string]$Cidr1, [string]$Cidr2) {
  if ($Cidr1 -notmatch '^\d+\.\d+\.\d+\.\d+/\d+$' -or $Cidr2 -notmatch '^\d+\.\d+\.\d+\.\d+/\d+$') { return $false }
  $p1 = $Cidr1.Split('/'); $p2 = $Cidr2.Split('/')
  $minMask = [Math]::Min([int]$p1[1], [int]$p2[1])
  [uint32]$mask = if ($minMask -eq 0) { 0 } else { [uint32]::MaxValue -shl (32 - $minMask) }
  return ((ConvertTo-UInt32Ip $p1[0]) -band $mask) -eq ((ConvertTo-UInt32Ip $p2[0]) -band $mask)
}

function Set-EnvValue([string]$EnvFile, [string]$Key, [string]$Value) {
  $existing = @()
  if (Test-Path $EnvFile) {
    $existing = Get-Content -Path $EnvFile | Where-Object { $_ -notmatch "^$([regex]::Escape($Key))=" }
  }
  $existing += "$Key=$Value"
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllText($EnvFile, ($existing -join "`n") + "`n", $utf8NoBom)
}

function Ensure-ProxySubnet([string]$EnvFile) {
  $currentSubnet = Read-EnvValue $EnvFile "LUMIRA_PROXY_SUBNET" "172.30.78.0/24"
  $existingSubnets = @()
  $netIds = (& docker network ls -q 2>$null)
  if ($netIds) {
    $inspectLines = & docker network inspect --format '{{.Name}}|{{range .IPAM.Config}}{{.Subnet}} {{end}}' @netIds 2>$null
    foreach ($entry in $inspectLines) {
      $pair = $entry.Split('|', 2)
      if ($pair.Length -lt 2 -or $pair[0] -eq "lumira-next_proxy") { continue }
      foreach ($sub in ($pair[1] -split '\s+')) {
        if ($sub -match '^\d+\.\d+\.\d+\.\d+/\d+$') { $existingSubnets += $sub }
      }
    }
  }
  $conflict = $false
  foreach ($sub in $existingSubnets) {
    if (Test-CidrOverlap $currentSubnet $sub) { $conflict = $true; break }
  }
  if (-not $conflict) { return }

  $candidates = @("10.178.78","10.178.79","10.179.78","10.180.78","10.89.78","10.89.79","192.168.178","192.168.179","192.168.180")
  foreach ($prefix in $candidates) {
    $cand = "$prefix.0/24"
    $hit = $false
    foreach ($sub in $existingSubnets) {
      if (Test-CidrOverlap $cand $sub) { $hit = $true; break }
    }
    if (-not $hit) {
      Set-EnvValue $EnvFile "LUMIRA_PROXY_SUBNET" "$prefix.0/24"
      Set-EnvValue $EnvFile "LUMIRA_PROXY_POOL" "$prefix.128/25"
      Set-EnvValue $EnvFile "LUMIRA_EDGE_ADDRESS" "$prefix.2"
      Write-Info `
        "检测到网段 $currentSubnet 与本机已有 Docker 网络冲突，已自动切换至 $prefix.0/24" `
        "Subnet $currentSubnet overlapped an existing Docker network; switched to $prefix.0/24"
      return
    }
  }
  Fail "未找到空闲的 Docker 子网，请在 deploy\.env 中手动设置 LUMIRA_PROXY_SUBNET" "No free Docker subnet found; set LUMIRA_PROXY_SUBNET in deploy\.env."
}

function Ensure-EnvFile([string]$ProjectDir) {
  $envFile = Join-Path $ProjectDir "deploy\.env"
  if (Test-Path $envFile) {
    Write-Ok "保留已有密钥配置: deploy\.env" "Keeping existing configuration: deploy\.env"
    Ensure-ProxySubnet $envFile
    return
  }

  $bindHost = if ($env:LUMIRA_BIND_HOST) { $env:LUMIRA_BIND_HOST } else { "127.0.0.1" }
  $httpPort = if ($env:LUMIRA_HTTP_PORT) { $env:LUMIRA_HTTP_PORT } else { "8010" }
  $cookieSecure = if ($env:LUMIRA_COOKIE_SECURE) { $env:LUMIRA_COOKIE_SECURE } else { "false" }

  $lines = @(
    "# Auto-generated by Lumira One-Click Installer (keep private)",
    "LUMIRA_BIND_HOST=$bindHost",
    "LUMIRA_HTTP_PORT=$httpPort",
    "LUMIRA_COOKIE_SECURE=$cookieSecure",
    "LUMIRA_DB_BOOTSTRAP_PASSWORD=$(New-RandomHex 20)",
    "LUMIRA_DB_PASSWORD=$(New-RandomHex 20)",
    "LUMIRA_DB_MIGRATION_PASSWORD=$(New-RandomHex 20)",
    "LUMIRA_SECRET_KEYS=primary=$(New-RandomBase64 32)",
    "LUMIRA_SECRET_ACTIVE_KEY=primary",
    "LUMIRA_BOOTSTRAP_PASSWORD=Lumira!$(New-RandomHex 8)",
    "LUMIRA_OFFICE_WORKER_TOKEN=$(New-RandomHex 48)"
  )
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllText($envFile, ($lines -join "`n") + "`n", $utf8NoBom)
  Write-Ok "已自动生成全套随机安全密钥: deploy\.env" "Generated all security keys: deploy\.env"
  Ensure-ProxySubnet $envFile
}

function Read-EnvValue([string]$EnvFile, [string]$Key, [string]$Fallback = "") {
  if (-not (Test-Path $EnvFile)) { return $Fallback }
  $match = Get-Content -Path $EnvFile | Where-Object { $_ -match "^$([regex]::Escape($Key))=" } | Select-Object -Last 1
  if ($match) {
    $val = $match.Substring($Key.Length + 1).Trim()
    if ($val) { return $val }
  }
  return $Fallback
}

function Wait-ForReady([string]$Port) {
  $url = "http://127.0.0.1:$Port/user/login"
  $timeoutSec = 180
  $waited = 0
  Write-Info "等待控制台与后端接口就绪 ($url)..." "Waiting for web console & backend ($url)..."
  while ($waited -lt $timeoutSec) {
    try {
      $resp = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop
      if ($resp.StatusCode -eq 200) {
        Write-Ok "全部服务健康就绪 (${waited}s)" "All services healthy (${waited}s)"
        return
      }
    } catch {}
    Start-Sleep -Seconds 2
    $waited += 2
    if ($waited % 20 -eq 0) {
      Write-Dim "...后端正在初始化数据库基线与插件 (${waited}s)" "...Backend initializing schema & plugins (${waited}s)"
    }
  }
  Fail "等待服务就绪超时 ($url)，请运行 '.\install.ps1 logs' 查看日志" "Readiness timeout ($url); run '.\install.ps1 logs'."
}

function Test-PortInUse([int]$Port) {
  try {
    $client = New-Object System.Net.Sockets.TcpClient
    $iar = $client.BeginConnect("127.0.0.1", $Port, $null, $null)
    $ok = $iar.AsyncWaitHandle.WaitOne(300, $false)
    if ($ok -and $client.Connected) { $client.Close(); return $true }
    $client.Close()
    return $false
  } catch { return $false }
}

function Test-AllImagesExist {
  foreach ($img in @("lumira-database:18.6","lumira-next-office-worker","lumira-next-server","lumira-next-web","lumira-next-edge")) {
    & docker image inspect $img *> $null
    if ($LASTEXITCODE -ne 0) { return $false }
  }
  return $true
}

function Get-SourceRev([string]$ProjectDir) {
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return "" }
  $inside = (& git -C $ProjectDir rev-parse --is-inside-work-tree 2>$null)
  if ($LASTEXITCODE -ne 0 -or $inside -ne "true") { return "" }
  $hashes = (& git -C $ProjectDir rev-parse HEAD:backend HEAD:plugins HEAD:apps HEAD:deploy 2>$null)
  if ($LASTEXITCODE -ne 0) { return "" }
  return ($hashes -join "-")
}

function Test-ImagesMatchSource([string]$ProjectDir) {
  $cur = Get-SourceRev $ProjectDir
  if (-not $cur) { return $true }
  $revFile = Join-Path $ProjectDir ".runtime\docker-build-rev"
  if (-not (Test-Path $revFile)) { return $false }
  return ((Get-Content -Path $revFile -Raw -ErrorAction SilentlyContinue).Trim() -eq $cur)
}

function Test-StackHealthy([string]$ComposeFile, [string]$EnvFile, [string]$Port) {
  $running = (& docker compose -f $ComposeFile --env-file $EnvFile ps --status running --services 2>$null)
  $matched = @($running | Where-Object { $_ -in @("database","office-worker","server","web","edge") })
  if ($matched.Count -lt 5) { return $false }
  try {
    $resp = Invoke-WebRequest -Uri "http://127.0.0.1:$Port/user/login" -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop
    return $resp.StatusCode -eq 200
  } catch { return $false }
}

function Ensure-HttpPortAvailable([string]$ComposeFile, [string]$EnvFile) {
  $port = [int](Read-EnvValue $EnvFile "LUMIRA_HTTP_PORT" "8010")
  $running = (& docker compose -f $ComposeFile --env-file $EnvFile ps --status running --services 2>$null)
  if ($running -contains "edge") { return }
  if (-not (Test-PortInUse $port)) { return }
  foreach ($cand in @(8011,8012,8013,8014,8015,8016,8017,8018,8019,8020,8080,8081)) {
    if (-not (Test-PortInUse $cand)) {
      Set-EnvValue $EnvFile "LUMIRA_HTTP_PORT" "$cand"
      Write-Info "检测到端口 $port 被其他程序占用，已自动切换至空闲端口 $cand" "Port $port is occupied; automatically switched to $cand"
      return
    }
  }
}

# Handle management subcommands
if ($Action -notin @("start", "up")) {
  $projectDir = $null
  if (Test-Path (Join-Path (Get-Location) "deploy\compose.yml")) {
    $projectDir = (Get-Location).Path
  } elseif (Test-Path (Join-Path $InstallDir "deploy\compose.yml")) {
    $projectDir = (Resolve-Path $InstallDir).Path
  } else {
    Fail "未找到 deploy\compose.yml，请先进入项目目录或运行一键安装" "deploy\compose.yml not found."
  }

  $composeFile = Join-Path $projectDir "deploy\compose.yml"
  $envFile = Join-Path $projectDir "deploy\.env"
  $portVal = Read-EnvValue $envFile "LUMIRA_HTTP_PORT" "8010"

  switch ($Action) {
    { $_ -in @("stop", "down") } {
      Write-Info "正在停止 Lumira Docker 服务..." "Stopping Lumira Docker services..."
      & docker compose -f $composeFile --env-file $envFile stop
      Write-Ok "Lumira 容器已全部停止（数据库与文件数据卷已保留）" "All Lumira containers stopped (data volumes preserved)."
      exit 0
    }
    "status" {
      Write-Banner "Lumira 运行状态" "Lumira Service Status"
      & docker compose -f $composeFile --env-file $envFile ps
      Write-Host ""
      Write-Host "  访问地址: " -NoNewline; Write-Host "http://127.0.0.1:$portVal/user/login" -ForegroundColor Cyan
      Write-Host "  Access  : http://127.0.0.1:$portVal/user/login" -ForegroundColor DarkGray
      Write-Host ""
      exit 0
    }
    "logs" {
      & docker compose -f $composeFile --env-file $envFile logs -f --tail=100 @ExtraArgs
      exit 0
    }
    "restart" {
      Write-Info "正在重启 Lumira 服务..." "Restarting Lumira services..."
      & docker compose -f $composeFile --env-file $envFile restart
      Wait-ForReady $portVal
      Write-Ok "重启完成: http://127.0.0.1:$portVal/user/login" "Restart complete: http://127.0.0.1:$portVal/user/login"
      exit 0
    }
    { $_ -in @("clean", "clean-all", "reset", "reset-all") } {
      Write-Banner "彻底清空 Lumira 所有服务与数据" "Removing All Lumira Services & Data"
      Write-Info "正在删除所有 Lumira 容器、网络与数据卷..." "Removing all Lumira containers, networks & volumes..."
      if (Test-Path $envFile) {
        & docker compose -f $composeFile --env-file $envFile down -v --remove-orphans *> $null
      }
      & docker rm -f lumira-next-edge-1 lumira-next-web-1 lumira-next-server-1 lumira-next-office-worker-1 lumira-next-database-1 *> $null
      & docker volume rm -f lumira-next_postgres_data lumira-next_files_data *> $null
      & docker network rm lumira-next_proxy lumira-next_default lumira-next_office-internal *> $null
      if ($Action -in @("reset-all", "clean-all")) {
        Write-Info "正在删除 5 个本地 Lumira 镜像..." "Removing all 5 local Lumira images..."
        & docker rmi -f lumira-database:18.6 lumira-next-office-worker lumira-next-server lumira-next-web lumira-next-edge *> $null
      }
      Remove-Item -Path $envFile, (Join-Path $projectDir ".runtime\docker-install.log"), (Join-Path $projectDir ".runtime\docker-build-rev") -Force -ErrorAction SilentlyContinue
      Write-Ok "已彻底清空所有 Lumira 容器、网络、数据卷与密钥配置（未自动重启）" "All Lumira containers, networks, volumes & keys removed (not restarted)"
      Write-Info "如需重新安装启动，请运行: .\install.ps1" "To install & start fresh, run: .\install.ps1"
      exit 0
    }
    default {
      Fail "未知命令: $Action（支持: start | stop | restart | status | logs | clean | clean-all）" "Unknown action: $Action (supported: start | stop | restart | status | logs | clean | clean-all)"
    }
  }
}

# Main one-click install & start flow
$BootstrapLog = Join-Path $env:TEMP "lumira-install.log"
Set-Content -Path $BootstrapLog -Value "" -Encoding UTF8

Write-Banner "Lumira 一键安装与启动 (Windows $env:PROCESSOR_ARCHITECTURE)" "Lumira One-Click Installer (Windows $env:PROCESSOR_ARCHITECTURE)"

Write-Step "1/5" "检测系统环境（缺什么自动补什么）..." "Detecting environment & installing prerequisites..."
Ensure-Docker $BootstrapLog
Write-Ok "Docker 与 Docker Compose v2 就绪" "Docker & Compose v2 ready"

Write-Step "2/5" "准备项目代码..." "Preparing Lumira repository..."
$ProjectDir = Resolve-ProjectDir $BootstrapLog

$RuntimeDir = Join-Path $ProjectDir ".runtime"
if (-not (Test-Path $RuntimeDir)) { New-Item -ItemType Directory -Path $RuntimeDir -Force | Out-Null }
$InstallLog = Join-Path $RuntimeDir "docker-install.log"
Set-Content -Path $InstallLog -Value "" -Encoding UTF8

Write-Step "3/5" "校验安全密钥与网络端口..." "Checking security keys, subnet & port..."
Ensure-EnvFile $ProjectDir

$ComposeFile = Join-Path $ProjectDir "deploy\compose.yml"
$EnvFile = Join-Path $ProjectDir "deploy\.env"
$HttpPort = Read-EnvValue $EnvFile "LUMIRA_HTTP_PORT" "8010"

if ($env:LUMIRA_REBUILD -ne "1" -and (Test-StackHealthy $ComposeFile $EnvFile $HttpPort)) {
  Write-Step "4/5" "检查服务状态..." "Checking running services..."
  Write-Ok "全部 5 个服务已在健康运行，跳过重建与重启" "All 5 services are already running & healthy; skipped rebuild"
  Write-Step "5/5" "健康检查..." "Health check..."
  Write-Ok "控制台与接口响应正常" "Console & API responding normally"
} else {
  Ensure-HttpPortAvailable $ComposeFile $EnvFile
  $HttpPort = Read-EnvValue $EnvFile "LUMIRA_HTTP_PORT" "8010"

  Write-Step "4/5" "启动全部 5 个容器服务..." "Starting all 5 Docker services..."
  Write-Host "  服务顺序 (Startup order):" -ForegroundColor DarkGray
  Write-Host "    1. database      (PostgreSQL 18.6 数据库)" -ForegroundColor DarkGray
  Write-Host "    2. office-worker (LibreOffice 无网隔离文档预览)" -ForegroundColor DarkGray
  Write-Host "    3. server        (Spring Boot / Java 25 后端 API + 15 个核心插件)" -ForegroundColor DarkGray
  Write-Host "    4. web           (Umi 前端静态应用)" -ForegroundColor DarkGray
  Write-Host "    5. edge          (Caddy 统一入口网关)" -ForegroundColor DarkGray

  $BuildFlag = "--build"
  $BuildZh = "首次构建并启动全部 5 个容器（仅首次约 3–6 分钟，后续启动仅需数秒）"
  $BuildEn = "First-time build & start of all 5 containers (~3–6 min first run; seconds thereafter)"
  if ($env:LUMIRA_NO_BUILD -eq "1") {
    $BuildFlag = "--no-build"
    $BuildZh = "跳过编译，直接启动全部 5 个容器"
    $BuildEn = "Skipping build; starting all 5 containers"
  } elseif ($env:LUMIRA_REBUILD -ne "1" -and (Test-AllImagesExist) -and (Test-ImagesMatchSource $ProjectDir)) {
    $BuildFlag = "--no-build"
    $BuildZh = "检测到 5 个镜像与当前源码一致，跳过编译直接启动"
    $BuildEn = "All 5 images match current source; skipping build and starting"
  } elseif (Test-AllImagesExist) {
    $BuildZh = "检测到源码已更新，正在增量重编并启动全部 5 个容器"
    $BuildEn = "Source updated; incrementally rebuilding and starting all 5 containers"
  }

  function Sync-DbRoles {
    $sql = @"
\getenv app_password LUMIRA_DB_PASSWORD
\getenv migration_password LUMIRA_DB_MIGRATION_PASSWORD
SELECT format(
  CASE WHEN EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'lumira_migrator')
       THEN 'ALTER ROLE lumira_migrator LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L'
       ELSE 'CREATE ROLE lumira_migrator LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L'
  END, :'migration_password') \gexec
SELECT format(
  CASE WHEN EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'lumira_next')
       THEN 'ALTER ROLE lumira_next LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L'
       ELSE 'CREATE ROLE lumira_next LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L'
  END, :'app_password') \gexec
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
ALTER SCHEMA public OWNER TO lumira_migrator;
GRANT USAGE ON SCHEMA public TO lumira_next;
GRANT CONNECT, TEMPORARY ON DATABASE lumira_next TO lumira_next, lumira_migrator;
ALTER DEFAULT PRIVILEGES FOR ROLE lumira_migrator IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO lumira_next;
ALTER DEFAULT PRIVILEGES FOR ROLE lumira_migrator IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO lumira_next;
"@
    $sql | & docker compose -f $ComposeFile --env-file $EnvFile exec -T database psql -v ON_ERROR_STOP=1 -U lumira_bootstrap -d lumira_next *> $null
    if ($LASTEXITCODE -eq 0) {
      Write-Ok "数据库业务角色与密钥已同步 (lumira_migrator / lumira_next)" "Database roles & passwords synced (lumira_migrator / lumira_next)"
    }
  }

  $dbReady = Run-QuietAllowFail "启动数据库并校验角色权限" "Starting database & syncing roles" $InstallLog `
    "docker" @("compose", "-f", $ComposeFile, "--env-file", $EnvFile, "up", "-d", "--wait", $BuildFlag, "database")
  if ($dbReady) {
    Sync-DbRoles
    Ensure-ProxySubnet $EnvFile
  }

  $started = Run-QuietAllowFail $BuildZh $BuildEn $InstallLog `
    "docker" @("compose", "-f", $ComposeFile, "--env-file", $EnvFile, "up", "-d", "--remove-orphans", $BuildFlag)
  if (-not $started) {
    Write-Info `
      "检测到启动异常，正在自动清理冲突网络与残留容器（保留数据卷）并重试..." `
      "Issue detected; auto-healing stale networks/containers (preserving data) and retrying..."
    & docker compose -f $ComposeFile --env-file $EnvFile down --remove-orphans *> $null
    Ensure-HttpPortAvailable $ComposeFile $EnvFile
    $HttpPort = Read-EnvValue $EnvFile "LUMIRA_HTTP_PORT" "8010"
    & docker compose -f $ComposeFile --env-file $EnvFile up -d --wait $BuildFlag database *> $null
    Sync-DbRoles
    Ensure-ProxySubnet $EnvFile
    $healed = Run-QuietAllowFail "正在自动修复并重新启动全部 5 个容器" "Auto-healing and restarting all 5 containers" $InstallLog `
      "docker" @("compose", "-f", $ComposeFile, "--env-file", $EnvFile, "up", "-d", "--remove-orphans", $BuildFlag)
    if (-not $healed) {
      Show-LogTail -LogFile $InstallLog -Lines 30
      Write-Host ""
      Write-Host "--- 容器状态诊断 / Container Status ---" -ForegroundColor Red
      & docker compose -f $ComposeFile --env-file $EnvFile ps -a
      foreach ($svc in @("server","database","office-worker","web","edge")) {
        $cid = (& docker compose -f $ComposeFile --env-file $EnvFile ps -q $svc 2>$null | Select-Object -First 1)
        if (-not $cid) { continue }
        $st = (& docker inspect --format '{{.State.Status}}' $cid 2>$null)
        $hl = (& docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{end}}' $cid 2>$null)
        $rc = [int](& docker inspect --format '{{.RestartCount}}' $cid 2>$null)
        if ($st -ne "running" -or $rc -gt 0 -or ($hl -and $hl -ne "healthy")) {
          Write-Host ""
          Write-Host "--- 异常服务日志 ($svc`: status=$st health=$hl restarts=$rc) ---" -ForegroundColor Red
          & docker compose -f $ComposeFile --env-file $EnvFile logs --no-color --tail=80 $svc
        }
      }
      Fail "容器启动失败，请根据上方异常服务日志排查，完整日志: $InstallLog" "Container startup failed; see failing service logs above. Full log: $InstallLog"
    }
  }

  $curRev = Get-SourceRev $ProjectDir
  if ($curRev) {
    Set-Content -Path (Join-Path $RuntimeDir "docker-build-rev") -Value $curRev -NoNewline -Encoding UTF8
  }

  Write-Step "5/5" "等待服务健康就绪..." "Waiting for services to become healthy..."
  Wait-ForReady $HttpPort
}

$AdminPass = Read-EnvValue $EnvFile "LUMIRA_BOOTSTRAP_PASSWORD" ""
$TotalTime = Elapsed-Sec $StartTime

Write-Banner "Lumira 部署并启动成功 ($TotalTime)" "Lumira is Ready ($TotalTime)"
Write-Host "  访问地址 : " -NoNewline
Write-Host "http://127.0.0.1:$HttpPort/user/login" -NoNewline -ForegroundColor Cyan
Write-Host "  (端口: $HttpPort)" -ForegroundColor Green
Write-Host "  Local URL: http://127.0.0.1:$HttpPort/user/login  (Port: $HttpPort)" -ForegroundColor DarkGray
Write-Host "  初始账号 : " -NoNewline; Write-Host "admin" -ForegroundColor Yellow
Write-Host "  Username : admin" -ForegroundColor DarkGray
if ($AdminPass) {
  Write-Host "  初始密码 : " -NoNewline; Write-Host $AdminPass -NoNewline -ForegroundColor Yellow; Write-Host "  (首次登录需改密)" -ForegroundColor DarkGray
  Write-Host "  Password : $AdminPass  (must change on first login)" -ForegroundColor DarkGray
}
Write-Host ""
Write-Host "  密钥配置 (Config) : $EnvFile" -ForegroundColor DarkGray
Write-Host "  安装日志 (Log)    : $InstallLog" -ForegroundColor DarkGray
Write-Host ""
Write-Host "  查看状态 : " -NoNewline; Write-Host ".\install.ps1 status" -ForegroundColor Cyan
Write-Host "  停止服务 : " -NoNewline; Write-Host ".\install.ps1 stop" -ForegroundColor Cyan
Write-Host "  重启服务 : " -NoNewline; Write-Host ".\install.ps1 restart" -ForegroundColor Cyan
Write-Host "  查看日志 : " -NoNewline; Write-Host ".\install.ps1 logs" -ForegroundColor Cyan
Write-Host "  Commands : status | stop | restart | logs" -ForegroundColor DarkGray
Write-Host $Line -ForegroundColor Cyan
Write-Host ""
