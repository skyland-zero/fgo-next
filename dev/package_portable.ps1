param(
  [string]$OutDir = (Join-Path $PSScriptRoot '..\dist\automation-portable'),
  [switch]$Build
)

# 便携安装目录打包脚本：
#   pwsh -NoProfile -File dev/package_portable.ps1 [-Build]
# 产出目录自带 exe/DLL + 运行资源（games/fgo、assets/ocr），运行时配置/数据/日志默认写 exe 同目录。
# 注意：games/fgo/features/*.bin 不在 git 中（需先用 automation-build-features 生成）；缺失时脚本仅告警。

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$binDir = Join-Path $root 'zig-out\bin'

if ($Build) {
  & zig build -Doptimize=ReleaseFast
  if ($LASTEXITCODE -ne 0) { throw 'zig build failed' }
}

$requiredExes = @('automation-server.exe', 'automation-mcp.exe')
foreach ($name in $requiredExes) {
  $p = Join-Path $binDir $name
  if (-not (Test-Path $p)) { throw "missing $p; run 'zig build -Doptimize=ReleaseFast' first" }
}

if (Test-Path $OutDir) { Remove-Item -Recurse -Force $OutDir }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$binaries = @(
  'automation-server.exe',
  'automation-mcp.exe',
  'automation_stb.dll',
  'flow_lua.dll',
  'automation_opencv_shim.dll'
)
foreach ($name in $binaries) {
  $src = Join-Path $binDir $name
  if (Test-Path $src) {
    Copy-Item -Force $src (Join-Path $OutDir $name)
  } elseif ($name -in $requiredExes) {
    throw "missing binary $src"
  } else {
    Write-Warning "optional binary not found: $src"
  }
}

function Copy-Rel([string]$rel) {
  $src = Join-Path $root $rel
  if (-not (Test-Path $src)) { Write-Warning "resource not found: $src"; return }
  $dst = Join-Path $OutDir $rel
  $parent = Split-Path -Parent $dst
  if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
  Copy-Item -Recurse -Force $src $dst
}

# 运行所需资源（不打包 dev-only 的 games/fgo/assets 源图与 tools 源码）。
Copy-Rel 'games\fgo\game.json'
Copy-Rel 'games\fgo\tables'
Copy-Rel 'games\fgo\templates'
Copy-Rel 'games\fgo\cards'
Copy-Rel 'games\fgo\features'
Copy-Rel 'assets\ocr'
if (Test-Path (Join-Path $root '.agents\skills')) { Copy-Rel '.agents\skills' }

# Lua 任务只打包运行期产物 dist/<task>.{lua,json}（meta.lua 已构建进 json）。
$gameSrc = Join-Path $root 'games\fgo'
foreach ($taskDir in Get-ChildItem $gameSrc -Directory) {
  if (-not (Test-Path (Join-Path $taskDir.FullName 'meta.lua'))) { continue }
  $dist = Join-Path $taskDir.FullName 'dist'
  if (-not (Test-Path $dist)) { throw "missing Lua task build output: $dist（先运行 zig build build-lua -- all）" }
  $dst = Join-Path $OutDir ("games\fgo\" + $taskDir.Name + '\dist')
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
  Copy-Item -Recurse -Force $dist $dst
}
$battleDist = Join-Path $gameSrc 'battle\dist'
if (-not (Test-Path (Join-Path $battleDist 'battle.lua'))) { throw "missing Lua battle build output: $battleDist（先运行 zig build build-lua -- all）" }
$battleDst = Join-Path $OutDir 'games\fgo\battle\dist'
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $battleDst) | Out-Null
Copy-Item -Recurse -Force $battleDist $battleDst

$packs = @(Get-ChildItem -Path (Join-Path $OutDir 'games\fgo\features') -Filter '*.bin' -File -ErrorAction SilentlyContinue)
if ($packs.Count -eq 0) {
  Write-Warning 'games/fgo/features 下没有 .bin 特征/资源包；请先运行 zig build build-features build-asset-packs 并生成包文件'
}

Write-Host "portable bundle ready: $OutDir"
Write-Host 'run automation-server.exe / automation-mcp.exe from this directory; runtime JSON/logs/debug stay here.'
