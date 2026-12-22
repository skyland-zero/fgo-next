# 一键在当前终端启动开发期前端 / 后端（不弹新终端窗口）。
# 用法：
#   pwsh -NoProfile -File start.ps1                 # 后端（后台隐藏进程）+ 前端（当前终端）
#   pwsh -NoProfile -File start.ps1 -BackendOnly    # 只在当前终端前台启动后端
#   pwsh -NoProfile -File start.ps1 -FrontendOnly   # 只在当前终端前台启动前端
#   pwsh -NoProfile -File start.ps1 -Build          # 先编 server 再启动
# 后端默认 127.0.0.1:60715（与 UI 默认地址一致）；若该地址已有后端在运行则直接复用。
# 默认模式下前端退出（或 Ctrl+C）时，会停掉本次由脚本启动的后端；复用已有后端时不会停它。
param(
  [string]$Addr = '127.0.0.1:60715',
  [string]$Token = '',
  [string]$Game = 'games/fgo',
  [switch]$Build,
  [switch]$BackendOnly,
  [switch]$FrontendOnly,
  [switch]$NoPerfMonitor
)

$ErrorActionPreference = 'Stop'

if ($BackendOnly -and $FrontendOnly) {
  throw '不能同时指定 -BackendOnly 与 -FrontendOnly'
}

$root = (Resolve-Path $PSScriptRoot).Path
$uiDir = Join-Path $root 'ui'
$serverExe = Join-Path $root 'zig-out\bin\automation-server.exe'
$devbuild = Join-Path $root 'dev\devbuild.ps1'

function Test-BackendRunning([string]$addr) {
  try {
    $resp = Invoke-WebRequest -UseBasicParsing -Uri "http://$addr/api/version" -TimeoutSec 1
    return $resp.StatusCode -eq 200
  } catch {
    return $false
  }
}

function Quote-WinArg([string]$value) {
  if ($value -notmatch '[\s"]') { return $value }
  return '"' + ($value -replace '"', '\"') + '"'
}

function Get-ServerArguments {
  $list = @('-addr', $Addr, '-game', $Game)
  if ($Token) { $list += @('-token', $Token) }
  if ($NoPerfMonitor) { $list += '-no-perf-monitor' }
  return $list
}

function Ensure-BackendBuilt {
  if ($Build -or -not (Test-Path $serverExe)) {
    Write-Host '[build] 构建后端 automation-server (ReleaseFast)...'
    & $devbuild -Target server
    if ($LASTEXITCODE -ne 0) { throw "后端构建失败 (exit $LASTEXITCODE)" }
  }
  if (-not (Test-Path $serverExe)) { throw "后端不存在: $serverExe" }
}

# flow.js / strategies/dist 为 TS 编译产物（不入库）：缺失时用 bun 自动构建，已存在则每次启动增量刷新（<1s）。
function Ensure-TsArtifacts {
  $bun = Get-Command bun -ErrorAction SilentlyContinue
  $flowJsOk = @(Get-ChildItem (Join-Path $root 'games\fgo\flows') -Recurse -Filter 'flow.js' -File -ErrorAction SilentlyContinue).Count -gt 0
  $distOk = Test-Path (Join-Path $root 'games\fgo\strategies\dist\manifest.json')
  if (-not $bun) {
    if (-not ($flowJsOk -and $distOk)) {
      throw '缺少 flow.js / strategies/dist 编译产物，且未找到 bun；请先安装 Bun 后运行 bun dev/build_flows.ts 与 bun games/fgo/tools/build_strategies.ts'
    }
    Write-Host '[ts] 未找到 bun，复用已有编译产物' -ForegroundColor Yellow
    return
  }
  Write-Host '[ts] 构建 flows / strategies 编译产物...'
  Push-Location $root
  try {
    & bun dev/build_flows.ts
    if ($LASTEXITCODE -ne 0) { throw "bun dev/build_flows.ts 失败 (exit $LASTEXITCODE)" }
    & bun games/fgo/tools/build_strategies.ts
    if ($LASTEXITCODE -ne 0) { throw "bun games/fgo/tools/build_strategies.ts 失败 (exit $LASTEXITCODE)" }
  } finally {
    Pop-Location
  }
}

function Resolve-Nsh {
  $nshCmd = Get-Command nsh -ErrorAction SilentlyContinue
  if (-not $nshCmd) { throw '未找到 nsh 命令，请先安装 NSH 并确认在 PATH 中' }
  if (-not (Test-Path (Join-Path $uiDir 'App.tsx'))) { throw "前端目录不完整: $uiDir" }
  return $nshCmd.Source
}

function Start-BackendHidden {
  $logDir = Join-Path $root 'zig-out\bin\logs'
  New-Item -ItemType Directory -Force -Path $logDir | Out-Null
  $outLog = Join-Path $logDir 'server-console.out.log'
  $errLog = Join-Path $logDir 'server-console.err.log'
  $argLine = (Get-ServerArguments | ForEach-Object { Quote-WinArg $_ }) -join ' '
  $proc = Start-Process -FilePath $serverExe -ArgumentList $argLine -WorkingDirectory $root `
    -WindowStyle Hidden -PassThru -RedirectStandardOutput $outLog -RedirectStandardError $errLog
  return @{ Proc = $proc; OutLog = $outLog; ErrLog = $errLog }
}

$needBackend = -not $FrontendOnly
$needFrontend = -not $BackendOnly
if ($needBackend) { Ensure-TsArtifacts }

# 只启动后端：直接在当前终端前台运行，日志可见，Ctrl+C 结束。
if ($BackendOnly) {
  if (Test-BackendRunning $Addr) {
    Write-Host "[backend] 检测到已有后端在运行，直接复用: http://$Addr"
    exit 0
  }
  Ensure-BackendBuilt
  Write-Host "[backend] 当前终端启动: http://$Addr"
  $serverArgs = Get-ServerArguments
  & $serverExe @serverArgs
  exit $LASTEXITCODE
}

$backendProc = $null
$backendLogs = $null
$exitCode = 0

try {
  if ($needBackend) {
    if (Test-BackendRunning $Addr) {
      Write-Host "[backend] 检测到已有后端在运行，直接复用: http://$Addr"
    } else {
      Ensure-BackendBuilt
      $started = Start-BackendHidden
      $backendProc = $started.Proc
      $backendLogs = $started
      Write-Host "[backend] 已在后台启动 (PID $($backendProc.Id)): http://$Addr"
      Write-Host "          控制台日志: $($backendLogs.OutLog) / $($backendLogs.ErrLog)"
      $ready = $false
      for ($i = 0; $i -lt 50; $i++) {
        Start-Sleep -Milliseconds 200
        if (Test-BackendRunning $Addr) { $ready = $true; break }
        if ($backendProc.HasExited) { break }
      }
      if (-not $ready) {
        Write-Host '[backend] 未能就绪，stderr 尾部：' -ForegroundColor Yellow
        if (Test-Path $backendLogs.ErrLog) { Get-Content $backendLogs.ErrLog -Tail 20 | ForEach-Object { Write-Host $_ } }
        throw "后端未响应 http://$Addr/api/version（端口被占用时 server 会顺延端口，请检查日志）"
      }
    }
  }

  if ($needFrontend) {
    $nshExe = Resolve-Nsh
    Push-Location $uiDir
    try {
      Write-Host "[frontend] 当前终端启动: nsh run . (cwd=$uiDir)"
      & $nshExe run .
      $exitCode = $LASTEXITCODE
    } finally {
      Pop-Location
    }
  }
} finally {
  if ($backendProc -and -not $backendProc.HasExited) {
    Write-Host "[backend] 停止本次启动的后端进程 (PID $($backendProc.Id))"
    Stop-Process -Id $backendProc.Id -Force -ErrorAction SilentlyContinue
  }
}

exit $exitCode
