param(
  [string]$OutDir = (Join-Path $PSScriptRoot '..\dist\automation-portable'),
  [switch]$Build
)

# 便携安装目录打包脚本：
#   pwsh -NoProfile -File dev/package_portable.ps1 [-Build]
# 产出目录自带 exe/DLL + 运行资源（games/fgo、assets/ocr），运行时配置/数据/日志默认写 exe 同目录。
# 注意：games/fgo/features/*.bin 不在 git 中，需先用 build-features/build-asset-packs 生成；缺失时直接失败。
# 模板按运行期白名单打包：已被 bin 资源包覆盖的源图目录不再携带。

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
$gameSrc = Join-Path $root 'games\fgo'
Copy-Rel 'games\fgo\game.json'
Copy-Rel 'games\fgo\tables'
Copy-Rel 'assets\ocr'
if (Test-Path (Join-Path $root '.agents\skills')) { Copy-Rel '.agents\skills' }

# features 特征/资源包：跳过构建缓存与临时文件；必需 9 个包缺一即失败。
$featSrc = Join-Path $gameSrc 'features'
$featDst = Join-Path $OutDir 'games\fgo\features'
New-Item -ItemType Directory -Force -Path $featDst | Out-Null
if (Test-Path $featSrc) {
  Get-ChildItem $featSrc -File -Force | Where-Object {
    $_.Name -notin @('.cache.tsv', '.asset_cache.tsv', '.equip_cards_cache.tsv', '.gitignore') -and
    $_.Extension -ne '.tmp'
  } | ForEach-Object { Copy-Item -Force $_.FullName (Join-Path $featDst $_.Name) }
}
$requiredFeatureBins = @(
  'equipfaces_list_48x20.bin', 'equipfaces_cn_48x20.bin', 'narrow_figures_48x20.bin',
  'servant_face_coarse.bin', 'servant_eye_strip_68x28.bin',
  'servant_scan_fine.bin', 'servant_scan_coarse.bin',
  'catalog_images.bin', 'servant_cards_extra.bin'
)
foreach ($bin in $requiredFeatureBins) {
  if (-not (Test-Path (Join-Path $featDst $bin))) {
    throw "missing required feature/asset pack: games/fgo/features/$bin (run automation-build-features and automation-build-asset-packs)"
  }
}

# 运行期模板白名单：只打包实际运行所需静态模板原图；已被 bin 资源包覆盖的源目录不进入包内。
$tplSrc = Join-Path $gameSrc 'templates'
$tplDst = Join-Path $OutDir 'games\fgo\templates'
New-Item -ItemType Directory -Force -Path $tplDst | Out-Null
Get-ChildItem $tplSrc -File -Filter '*.png' | ForEach-Object {
  Copy-Item -Force $_.FullName (Join-Path $tplDst $_.Name)
}
$tplAllowedDirs = @(
  'archive', 'battle', 'bond_fill', 'ce_filter', 'chaldea_gate', 'class', 'class125', 'class75',
  'class95', 'cn', 'craft_essence', 'enhance', 'equip_exp', 'equip_ui', 'formation', 'free_quest', 'giftbox', 'grand',
  'inventory', 'login', 'lottery', 'mail', 'main_story', 'map', 'mission', 'mystic_codes',
  'popup', 'rankup', 'scrollbar', 'servant', 'settle', 'shop', 'stock', 'story', 'summon', 'support', 'tree'
)
foreach ($d in $tplAllowedDirs) {
  $srcDir = Join-Path $tplSrc $d
  if (-not (Test-Path $srcDir)) { throw "missing runtime template dir: games/fgo/templates/$d" }
  $dstDir = Join-Path $tplDst $d
  if ($d -eq 'map') {
    # map/atlas/*.png 已迁入 catalog_images.bin（map_atlas/<stem>）。
    New-Item -ItemType Directory -Force -Path $dstDir | Out-Null
    Get-ChildItem $srcDir -Force | Where-Object { $_.Name -ne 'atlas' } | ForEach-Object {
      Copy-Item -Recurse -Force $_.FullName (Join-Path $dstDir $_.Name)
    }
  } else {
    Copy-Item -Recurse -Force $srcDir $dstDir
  }
}
# EquipFaces 只保留类别筛选项；list 原图已无损打包进 catalog_images.bin（equip_list/<stem>），team 源图无引用。
$equipFacesDst = Join-Path $tplDst 'EquipFaces'
New-Item -ItemType Directory -Force -Path $equipFacesDst | Out-Null
Copy-Item -Recurse -Force (Join-Path $tplSrc 'EquipFaces\礼装类别筛选项') (Join-Path $equipFacesDst '礼装类别筛选项')

$forbiddenShippedPaths = @(
  'games\fgo\cards',
  'games\fgo\templates\EquipFaces\list',
  'games\fgo\templates\EquipFaces\team',
  'games\fgo\templates\equipfaces_cn',
  'games\fgo\templates\equip_card_cn',
  'games\fgo\templates\map\atlas',
  'games\fgo\templates\mystic_codes_cn',
  'games\fgo\templates\NarrowFigures',
  'games\fgo\templates\servant_card_cn',
  'games\fgo\templates\servant_command_cn',
  'games\fgo\templates\servant_face',
  'games\fgo\templates\servant_face_cn'
)
foreach ($rel in $forbiddenShippedPaths) {
  if (Test-Path (Join-Path $OutDir $rel)) {
    throw "forbidden source template shipped in portable bundle: $rel"
  }
}

# Lua 任务只打包运行期产物 dist/<task>.{lua,json}（meta.lua 已构建进 json）。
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

Write-Host "portable bundle ready: $OutDir"
Write-Host 'run automation-server.exe / automation-mcp.exe from this directory; runtime JSON/logs/debug stay here.'
