# 开发期单目标构建：按用途只编一个 exe，统一用 ReleaseFast。
# TS 流程/策略脚本支持热重载，改脚本无需反复重编 exe；改 Zig/C 代码才重新构建。
param(
  [Parameter(Mandatory = $true)]
  [ValidateSet('mcp', 'server', 'assets', 'perf', 'release')]
  [string]$Target,
  [switch]$Watch,
  [switch]$Llvm,
  [string]$Zig = 'D:\APP\zig-x86_64-windows-0.17.1\zig.exe'
)

Set-Location (Join-Path $PSScriptRoot '..')

$step = switch ($Target) {
  'mcp'     { 'dev-mcp' }
  'server'  { 'dev-server' }
  'assets'  { 'dev-assets' }
  'perf'    { 'dev-perf' }
  'release' { 'install' }
}
$optimize = 'ReleaseFast'
$buildArgs = @('build', $step, "-Doptimize=$optimize")
if ($Llvm -and $Target -in @('mcp', 'server')) { $buildArgs += '-Ddev_llvm=true' }
if ($Watch) { $buildArgs += '--watch' }

$sw = [Diagnostics.Stopwatch]::StartNew()
& $Zig @buildArgs
$code = $LASTEXITCODE
$sw.Stop()

if ($code -eq 0) {
  "[$Target] $step ($optimize) OK in $([math]::Round($sw.Elapsed.TotalSeconds, 2))s"
  if ($Target -in @('mcp', 'server')) {
    '  注意：单目标构建会覆盖 zig-out\bin 下的同名 exe（同为 ReleaseFast）；Lua 任务改动走 zig build build-lua -- <task>（step 边界热重载），无需重编 exe。'
  }
}
exit $code
