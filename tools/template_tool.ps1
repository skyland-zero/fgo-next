param([Parameter(ValueFromRemainingArguments = $true)][string[]]$ToolArgs)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root "zig-out\bin\template_tool.exe"
$src = Join-Path $root "tools\template_tool.zig"
if (-not (Test-Path $exe) -or (Get-Item $src).LastWriteTime -gt (Get-Item $exe).LastWriteTime) {
  Push-Location $root
  try {
    zig build-exe tools/template_tool.zig -O ReleaseFast -femit-bin=zig-out/bin/template_tool2
    Copy-Item "zig-out/bin/template_tool2" $exe -Force
  } finally { Pop-Location }
}
Push-Location $root
try { & $exe @ToolArgs; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE } } finally { Pop-Location }
