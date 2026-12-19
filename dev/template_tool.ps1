param([Parameter(ValueFromRemainingArguments = $true)][string[]]$ToolArgs)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root "zig-out\bin\template_tool.exe"
if (-not (Test-Path $exe)) {
  Push-Location $root
  try {
    zig build-exe dev/template_tool.zig -O ReleaseFast -femit-bin=zig-out/bin/template_tool2
    Copy-Item "zig-out/bin/template_tool2" $exe -Force
  } finally { Pop-Location }
}
Push-Location $root
try { & $exe @ToolArgs; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE } } finally { Pop-Location }
