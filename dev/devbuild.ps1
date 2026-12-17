# 开发期增量构建：按用途只编一个 exe，默认用自研后端（Windows 上比 LLVM/LLD 快一个数量级）。
# 只有性能测试/发布才用 ReleaseFast；默认构建与 release 路径不受影响。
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
  'perf'    { 'perf-bench' }
  'release' { 'install' }
}
$optimize = if ($Target -in @('mcp', 'server', 'assets')) { 'Debug' } else { 'ReleaseFast' }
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
    '  注意：dev 构建会覆盖 zig-out\bin 下的同名 exe；需要 ReleaseFast 时用 -Target release/perf 重建。'
  }
}
exit $code
