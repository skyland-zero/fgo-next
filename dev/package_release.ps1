param(
  [string]$Version = '',
  [int]$Build = 0,
  [string]$Notes = '',
  [string]$NotesFile = '',
  [string]$Key = '',
  [string]$OutDir = '',
  [string[]]$Previous = @(),
  [string]$UiPackageDir = '',
  [string]$SevenZip = 'C:\Program Files\7-Zip\7z.exe',
  [switch]$SkipBuild,
  [switch]$SkipCePacks
)

# NEO · FGO 发布打包脚本
#   pwsh -NoProfile -File dev/package_release.ps1 -Version 0.2.0 -Build 2 -Notes "更新说明"
# 产物写入 release/v<Version>/：
#   latest.json / latest.json.sig
#   完整安装包（不含礼装卡面）：pkg-<Ver>-full.nfpkg / NEO-FGO-Setup-<Ver>.exe
#   完整安装包（带礼装卡面）：  pkg-<Ver>-full-with-ce.nfpkg / NEO-FGO-Setup-<Ver>-with-ce.exe
#   礼装卡面可选扩展包：        equip_cards_{5,4,3}.bin（同时写入 latest.json 的 asset_packs，供应用内按星级下载）
#   可选增量包 pkg-<Ver>-delta-<PrevVer>.nfpkg（-Previous "0.1.0=release/v0.1.0/pkg-...-full.nfpkg"）
#   另生成 files-<Ver>.json 与 report-<Ver>.json（体积/清单报告）

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$utf8 = [System.Text.UTF8Encoding]::new($false)

function Write-Utf8([string]$path, [string]$text) {
  $parent = Split-Path -Parent $path
  if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
  [System.IO.File]::WriteAllText($path, $text, $utf8)
}

function Get-Sha256Hex([string]$path) {
  return (Get-FileHash -Path $path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Invoke-Robocopy([string]$src, [string]$dst, [string[]]$argsExtra = @()) {
  if (-not (Test-Path $src)) { throw "missing source directory: $src" }
  New-Item -ItemType Directory -Force -Path $dst | Out-Null
  $roboArgs = @($src, $dst, '/E', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/R:1', '/W:1') + $argsExtra
  & robocopy @roboArgs | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "robocopy failed ($LASTEXITCODE): $src -> $dst" }
}

if (-not $Key) { $Key = Join-Path $root 'keys\update.secret' }
if (-not (Test-Path $Key)) { throw "signing key not found: $Key (run automation-release-tool keygen keys)" }
$Key = (Resolve-Path $Key).Path

$nshCfg = Get-Content (Join-Path $root 'ui\nsh.json') -Raw | ConvertFrom-Json
if (-not $Version) { $Version = [string]$nshCfg.version }
if ($Build -le 0) { $Build = [int]$nshCfg.build }
if ($Version -notmatch '^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$') { throw "invalid version: $Version" }
if ($Build -le 0) { throw "invalid build number: $Build" }

if ($NotesFile) {
  if (-not (Test-Path $NotesFile)) { throw "notes file not found: $NotesFile" }
  $Notes = Get-Content $NotesFile -Raw
}
if (-not $Notes) { $Notes = "NEO · FGO v$Version`n- 常规更新" }
$Notes = $Notes.TrimEnd()

if (-not $OutDir) { $OutDir = Join-Path $root 'release' }
if (-not [System.IO.Path]::IsPathRooted($OutDir)) { $OutDir = Join-Path $root $OutDir }
$verOut = Join-Path $OutDir ("v" + $Version)
New-Item -ItemType Directory -Force -Path $verOut | Out-Null

$work = Join-Path $env:TEMP ("neo-fgo-release-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $work | Out-Null
try {
  if (-not $SkipBuild) {
    Write-Host "[release] building ReleaseFast (stripped) artifacts..."
    $zigOut = Join-Path $work 'zigout'
    & zig build --prefix $zigOut -Doptimize=ReleaseFast -Dstrip=true install release-tool updater-tool installer-tool launcher-tool
    if ($LASTEXITCODE -ne 0) { throw 'zig build failed' }
    $binDir = Join-Path $zigOut 'bin'
  } else {
    $binDir = Join-Path $root 'zig-out\bin'
  }
  $tool = Join-Path $binDir 'automation-release-tool.exe'
  $stub = Join-Path $binDir 'automation-installer.exe'

  $requiredBins = @(
    'automation-server.exe', 'automation-updater.exe',
    'automation-installer.exe', 'automation-release-tool.exe', 'automation-launcher.exe',
    'automation_stb.dll', 'flow_lua.dll', 'automation_opencv_shim.dll'
  )
  foreach ($name in $requiredBins) {
    $p = Join-Path $binDir $name
    if (-not (Test-Path $p)) { throw "missing build artifact: $p" }
  }

  # 1. NSH UI package
  $uiPkg = $UiPackageDir
  if ($uiPkg) {
    $uiPkg = (Resolve-Path $uiPkg).Path
  } else {
    $nshOut = Join-Path $work 'nshpkg'
    Push-Location (Join-Path $root 'ui')
    try {
      Write-Host "[release] nsh package (windows) v$Version build $Build..."
      & nsh package --target windows -o $nshOut --app-version $Version --build $Build
      if ($LASTEXITCODE -ne 0) { throw 'nsh package failed' }
    } finally { Pop-Location }
    $uiPkg = Join-Path $nshOut 'NEO · FGO'
  }
  $uiExe = Join-Path $uiPkg 'NEO · FGO.exe'
  if (-not (Test-Path $uiExe)) { throw "missing packaged UI exe: $uiExe" }
  if (-not (Test-Path (Join-Path $uiPkg 'nsh\bundle.nshc'))) { throw "missing nsh bundle in $uiPkg" }

  # 2. Stage install tree (same layout as installed app)
  $stage = Join-Path $work 'stage'
  New-Item -ItemType Directory -Force -Path $stage, (Join-Path $stage 'bin') | Out-Null

  Copy-Item -Force $uiExe (Join-Path $stage 'NEO · FGO UI.exe')
  Copy-Item -Recurse -Force (Join-Path $uiPkg 'nsh') (Join-Path $stage 'nsh')
  Copy-Item -Force (Join-Path $binDir 'automation-launcher.exe') (Join-Path $stage 'NEO · FGO.exe')

  # 安装版由启动器拉起后端；capabilities.json 只保留可执行名，去掉开发机上的绝对路径。
  $capPath = Join-Path $stage 'nsh\capabilities.json'
  if (Test-Path $capPath) {
    $cap = Get-Content $capPath -Raw | ConvertFrom-Json
    if ($cap.process -and $cap.process.execute) {
      $cap.process.execute = @($cap.process.execute | Where-Object { $_ -notmatch '[\\/]' })
      Write-Utf8 $capPath (($cap | ConvertTo-Json -Depth 12 -Compress) + "`n")
    }
  }

  foreach ($name in @('automation-server.exe', 'automation-updater.exe',
                      'automation_stb.dll', 'flow_lua.dll', 'automation_opencv_shim.dll')) {
    Copy-Item -Force (Join-Path $binDir $name) (Join-Path $stage 'bin' $name)
  }

  $verJson = ([ordered]@{ version = $Version; build = $Build } | ConvertTo-Json -Compress) + "`n"
  Write-Utf8 (Join-Path $stage 'version.json') $verJson

  Copy-Item -Force (Join-Path $root 'LICENSE') (Join-Path $stage 'LICENSE')
  Copy-Item -Force (Join-Path $root 'THIRD_PARTY_NOTICES.md') (Join-Path $stage 'THIRD_PARTY_NOTICES.md')
  if (Test-Path (Join-Path $root 'README.md')) {
    Copy-Item -Force (Join-Path $root 'README.md') (Join-Path $stage 'README.md')
  }
  Write-Utf8 (Join-Path $stage 'README.txt') @"
NEO · FGO v$Version (Windows x64)
===============================

启动方式
- 双击 NEO · FGO.exe（或开始菜单快捷方式），启动器会自动拉起内置后端并打开界面。
- 运行时配置/日志/流程数据默认保存在本目录（安装根目录）；卸载默认保留用户数据。

目录说明
- NEO · FGO.exe          启动器（拉起 bin/automation-server.exe 与界面）
- NEO · FGO UI.exe       NSH 界面
- nsh/                   界面运行时 bundle 与资源
- bin/                   后端服务、更新助手与运行期 DLL
- assets/ocr/            PP-OCRv4 模型与 ONNX Runtime
- games/fgo/             游戏包（模板/卡图/数据/Lua 任务产物/特征）

应用内更新
- 在 设置 → 关于与更新 中检查并安装新版本；下载支持断点续传并校验签名。
- 卸载可在 Windows 设置的应用列表或运行 bin\automation-updater.exe --uninstall。

许可证
- 本项目遵循 AGPL-3.0（见 LICENSE）；第三方素材与来源见 THIRD_PARTY_NOTICES.md。
"@

  Invoke-Robocopy (Join-Path $root 'assets\ocr') (Join-Path $stage 'assets\ocr')

  $gameSrc = Join-Path $root 'games\fgo'
  $gameDst = Join-Path $stage 'games\fgo'
  New-Item -ItemType Directory -Force -Path $gameDst | Out-Null
  Copy-Item -Force (Join-Path $gameSrc 'game.json') (Join-Path $gameDst 'game.json')
  Invoke-Robocopy (Join-Path $gameSrc 'tables') (Join-Path $gameDst 'tables')
  foreach ($taskDir in Get-ChildItem $gameSrc -Directory) {
    if (-not (Test-Path (Join-Path $taskDir.FullName 'meta.lua'))) { continue }
    $dist = Join-Path $taskDir.FullName 'dist'
    if (-not (Test-Path (Join-Path $dist ($taskDir.Name + '.lua')))) {
      throw "games/fgo/$($taskDir.Name)/dist 缺少 Lua 构建产物，发布前需先运行 zig build build-lua -- all"
    }
    Invoke-Robocopy $dist (Join-Path $gameDst ($taskDir.Name + '\dist'))
  }
  $battleDist = Join-Path $gameSrc 'battle\dist'
  if (-not (Test-Path (Join-Path $battleDist 'battle.lua'))) {
    throw "games/fgo/battle/dist 缺少 Lua 战斗产物，发布前需先运行 zig build build-lua -- all"
  }
  Invoke-Robocopy $battleDist (Join-Path $gameDst 'battle\dist')
  Invoke-Robocopy (Join-Path $gameSrc 'features') (Join-Path $gameDst 'features') @('/XF', '.cache.tsv', '.asset_cache.tsv', '.equip_cards_cache.tsv', 'equip_cards_5.bin', 'equip_cards_4.bin', 'equip_cards_3.bin', 'equip_cards_manifest.json', '.gitignore', '*.tmp')

  # 运行期模板白名单：只打包实际运行所需静态模板原图；
  # 已被 features/*.bin 或 catalog_images.bin 覆盖的源目录不进入安装包。
  $tplSrc = Join-Path $gameSrc 'templates'
  $tplDst = Join-Path $gameDst 'templates'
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
    if ($d -eq 'map') {
      # map/atlas/*.png 已迁入 catalog_images.bin（map_atlas/<stem>，JPEG q92 4:4:4）。
      Invoke-Robocopy $srcDir (Join-Path $tplDst $d) @('/XD', 'atlas')
    } else {
      Invoke-Robocopy $srcDir (Join-Path $tplDst $d)
    }
  }
  # EquipFaces 只保留类别筛选项；list 原图已无损打包进 catalog_images.bin（equip_list/<stem>），team 源图无引用。
  $equipFacesSrc = Join-Path $tplSrc 'EquipFaces'
  Invoke-Robocopy (Join-Path $equipFacesSrc '礼装类别筛选项') (Join-Path $tplDst 'EquipFaces\礼装类别筛选项')

  $forbiddenShippedPaths = @(
    'cards',
    'templates/EquipFaces/list',
    'templates/EquipFaces/team',
    'templates/equipfaces_cn',
    'templates/equip_card_cn',
    'templates/map/atlas',
    'templates/mystic_codes_cn',
    'templates/NarrowFigures',
    'templates/servant_card_cn',
    'templates/servant_command_cn',
    'templates/servant_face',
    'templates/servant_face_cn'
  )
  foreach ($rel in $forbiddenShippedPaths) {
    if (Test-Path (Join-Path $gameDst ($rel.Replace('/', '\')))) {
      throw "forbidden source template shipped in release stage: games/fgo/$rel"
    }
  }

  $requiredFeatureBins = @(
    'equipfaces_list_48x20.bin', 'equipfaces_cn_48x20.bin', 'narrow_figures_48x20.bin',
    'servant_face_coarse.bin', 'servant_eye_strip_68x28.bin',
    'servant_scan_fine.bin', 'servant_scan_coarse.bin',
    'catalog_images.bin', 'servant_cards_extra.bin'
  )
  foreach ($bin in $requiredFeatureBins) {
    $p = Join-Path $gameDst ('features\' + $bin)
    if (-not (Test-Path $p)) {
      throw "missing required feature/asset pack: games/fgo/features/$bin (run automation-build-features and automation-build-asset-packs)"
    }
  }
  $featureBins = @(Get-ChildItem (Join-Path $gameDst 'features') -Filter '*.bin' -File -ErrorAction SilentlyContinue)
  $templatesBytes = [long]((Get-ChildItem (Join-Path $gameDst 'templates') -Recurse -File | Measure-Object Length -Sum).Sum)
  $featuresBytes = [long]((Get-ChildItem (Join-Path $gameDst 'features') -Recurse -File | Measure-Object Length -Sum).Sum)
  $luaChunks = @(Get-ChildItem $gameDst -Recurse -Filter '*.lua' -File -ErrorAction SilentlyContinue | Where-Object { $_.Directory.Name -eq 'dist' })
  if ($luaChunks.Count -eq 0) { throw 'games/fgo 没有 Lua 任务产物，发布前需先运行 zig build build-lua -- all' }
  Write-Host ("[release] runtime templates {0:N1} MB ({1} files), feature/asset packs {2:N1} MB ({3} bins)" -f ($templatesBytes / 1MB), @(Get-ChildItem (Join-Path $gameDst 'templates') -Recurse -File).Count, ($featuresBytes / 1MB), $featureBins.Count)

  # 3. File manifest + hash cache of staged tree
  Write-Host "[release] hashing staged files..."
  $stageFiles = @(Get-ChildItem $stage -Recurse -File | Sort-Object FullName)
  $stagePrefixLen = $stage.Length + 1
  $fileEntries = New-Object System.Collections.Generic.List[object]
  $currentHashes = @{}
  [long]$rawBytes = 0
  foreach ($f in $stageFiles) {
    $rel = $f.FullName.Substring($stagePrefixLen).Replace('\', '/')
    $hash = Get-Sha256Hex $f.FullName
    $currentHashes[$rel] = $hash
    $rawBytes += $f.Length
    $fileEntries.Add([ordered]@{ path = $rel; size = $f.Length; sha256 = $hash })
  }
  Write-Utf8 (Join-Path $verOut "files-$Version.json") (($fileEntries | ConvertTo-Json -Depth 5) + "`n")
  Write-Host ("[release] staged {0} files, {1:N1} MB raw" -f $stageFiles.Count, ($rawBytes / 1MB))

  # 4. Full package + installer
  $pkgName = "pkg-$Version-full.nfpkg"
  $pkgPath = Join-Path $verOut $pkgName
  & $tool pack $stage $pkgPath --sevenzip $SevenZip
  if ($LASTEXITCODE -ne 0) { throw 'release_tool pack (full) failed' }
  $fullHash = Get-Sha256Hex $pkgPath
  $fullSize = (Get-Item $pkgPath).Length

  $setupName = "NEO-FGO-Setup-$Version.exe"
  $setupPath = Join-Path $verOut $setupName
  & $tool make-installer $stub $pkgPath $setupPath
  if ($LASTEXITCODE -ne 0) { throw 'release_tool make-installer failed' }

  # 4b. 可选礼装卡面扩展包（5★/4★/3★）+ 带礼装卡面完整安装包
  $cePacksManifest = New-Object System.Collections.Generic.List[object]
  $fullCeInfo = $null
  $setupCeInfo = $null
  $ceSpecList = @(
    @{ id = 'equip_cards_5'; file = 'equip_cards_5.bin' },
    @{ id = 'equip_cards_4'; file = 'equip_cards_4.bin' },
    @{ id = 'equip_cards_3'; file = 'equip_cards_3.bin' }
  )
  $ceCounts = @{}
  $ceMetaPath = Join-Path $gameSrc 'features\equip_cards_manifest.json'
  if (Test-Path $ceMetaPath) {
    $ceMeta = Get-Content $ceMetaPath -Raw | ConvertFrom-Json
    foreach ($p in $ceMeta.packs) {
      # 排除 __meta__ 索引条数
      $ceCounts[[string]$p.id] = [Math]::Max(0, [int]$p.count - 1)
    }
  }
  $ceReady = $true
  foreach ($spec in $ceSpecList) {
    if (-not (Test-Path (Join-Path $gameSrc ('features\' + $spec.file)))) {
      $ceReady = $false
      break
    }
  }
  if (-not $SkipCePacks -and -not $ceReady) {
    throw "missing equip card expansion packs in games/fgo/features/ (equip_cards_{5,4,3}.bin). Run zig build fetch-equip-cards -- then zig-out\bin\automation-build-asset-packs.exe --equip-cards-only (after zig build build-asset-packs), or pass -SkipCePacks."
  }
  if (-not $SkipCePacks -and $ceReady) {
    $stageCe = Join-Path $work 'stage-with-ce'
    Invoke-Robocopy $stage $stageCe
    foreach ($spec in $ceSpecList) {
      $srcBin = Join-Path $gameSrc ('features\' + $spec.file)
      $dstBin = Join-Path $stageCe ('games\fgo\features\' + $spec.file)
      Copy-Item -Force $srcBin $dstBin
      $pubBin = Join-Path $verOut $spec.file
      Copy-Item -Force $srcBin $pubBin
      $cePacksManifest.Add([ordered]@{
        id = $spec.id
        file = $spec.file
        url = $spec.file
        size = (Get-Item $pubBin).Length
        sha256 = (Get-Sha256Hex $pubBin)
        count = if ($ceCounts.ContainsKey($spec.id)) { $ceCounts[$spec.id] } else { 0 }
      })
    }
    $pkgCeName = "pkg-$Version-full-with-ce.nfpkg"
    $pkgCePath = Join-Path $verOut $pkgCeName
    & $tool pack $stageCe $pkgCePath --sevenzip $SevenZip
    if ($LASTEXITCODE -ne 0) { throw 'release_tool pack (full-with-ce) failed' }
    $fullCeSize = (Get-Item $pkgCePath).Length
    $fullCeHash = Get-Sha256Hex $pkgCePath
    $fullCeInfo = [ordered]@{ file = $pkgCeName; size = $fullCeSize; sha256 = $fullCeHash }

    $setupCeName = "NEO-FGO-Setup-$Version-with-ce.exe"
    $setupCePath = Join-Path $verOut $setupCeName
    & $tool make-installer $stub $pkgCePath $setupCePath
    if ($LASTEXITCODE -ne 0) { throw 'release_tool make-installer (with-ce) failed' }
    $setupCeSize = (Get-Item $setupCePath).Length
    $setupCeInfo = [ordered]@{ file = $setupCeName; size = $setupCeSize; sha256 = (Get-Sha256Hex $setupCePath) }
    Remove-Item -Recurse -Force $stageCe -ErrorAction SilentlyContinue
  }

  # 5. Deltas from previous full packages
  $deltasManifest = [ordered]@{}
  $deltaReports = New-Object System.Collections.Generic.List[object]
  foreach ($spec in $Previous) {
    $eq = $spec.IndexOf('=')
    if ($eq -le 0) { throw "invalid -Previous '$spec' (expected <version>=<path-to-full.nfpkg>)" }
    $prevVer = $spec.Substring(0, $eq).Trim()
    $prevPath = $spec.Substring($eq + 1).Trim()
    if (-not [System.IO.Path]::IsPathRooted($prevPath)) { $prevPath = Join-Path $root $prevPath }
    if (-not (Test-Path $prevPath)) { throw "previous package not found: $prevPath" }
    $prevDir = Join-Path $work ("prev-" + $prevVer)
    & $tool unpack $prevPath $prevDir
    if ($LASTEXITCODE -ne 0) { throw "unpack previous package failed: $prevPath" }
    $prevPrefixLen = $prevDir.Length + 1
    $prevHashes = @{}
    foreach ($pf in @(Get-ChildItem $prevDir -Recurse -File)) {
      $rel = $pf.FullName.Substring($prevPrefixLen).Replace('\', '/')
      $prevHashes[$rel] = Get-Sha256Hex $pf.FullName
    }
    $deltaStage = Join-Path $work ("delta-" + $prevVer)
    New-Item -ItemType Directory -Force -Path $deltaStage | Out-Null
    [int]$changed = 0
    [int]$removed = 0
    foreach ($rel in ($currentHashes.Keys | Sort-Object)) {
      if ($prevHashes.ContainsKey($rel) -and $prevHashes[$rel] -eq $currentHashes[$rel]) { continue }
      $src = Join-Path $stage ($rel.Replace('/', '\'))
      $dst = Join-Path $deltaStage ($rel.Replace('/', '\'))
      $parent = Split-Path -Parent $dst
      if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
      Copy-Item -Force $src $dst
      $changed++
    }
    $removedLines = New-Object System.Collections.Generic.List[string]
    foreach ($rel in ($prevHashes.Keys | Sort-Object)) {
      if (-not $currentHashes.ContainsKey($rel)) { $removedLines.Add($rel); $removed++ }
    }
    if ($removedLines.Count -gt 0) {
      Write-Utf8 (Join-Path $deltaStage 'remove.txt') (($removedLines -join "`n") + "`n")
    }
    # Pack requires at least one file; version.json always differs.
    $deltaName = "pkg-$Version-delta-$prevVer.nfpkg"
    $deltaPath = Join-Path $verOut $deltaName
    & $tool pack $deltaStage $deltaPath --sevenzip $SevenZip
    if ($LASTEXITCODE -ne 0) { throw "release_tool pack (delta $prevVer) failed" }
    $deltaHash = Get-Sha256Hex $deltaPath
    $deltaSize = (Get-Item $deltaPath).Length
    $deltasManifest[$prevVer] = [ordered]@{ url = $deltaName; size = $deltaSize; sha256 = $deltaHash }
    $deltaReports.Add([ordered]@{
      from = $prevVer; file = $deltaName; size = $deltaSize; sha256 = $deltaHash;
      changed_or_new_files = $changed; removed_files = $removed
    })
    Write-Host ("[release] delta {0} -> {1}: {2} changed, {3} removed, {4:N1} MB" -f $prevVer, $Version, $changed, $removed, ($deltaSize / 1MB))
    Remove-Item -Recurse -Force $prevDir, $deltaStage
  }

  # 6. Signed manifest
  $manifest = [ordered]@{
    version = $Version
    build = $Build
    notes = [ordered]@{ 'zh-CN' = $Notes }
    full = [ordered]@{ url = $pkgName; size = $fullSize; sha256 = $fullHash }
  }
  if ($deltasManifest.Count -gt 0) { $manifest['deltas'] = $deltasManifest }
  if ($cePacksManifest.Count -gt 0) { $manifest['asset_packs'] = $cePacksManifest }
  $manifestPath = Join-Path $verOut 'latest.json'
  Write-Utf8 $manifestPath (($manifest | ConvertTo-Json -Depth 8 -Compress) + "`n")
  $sigPath = Join-Path $verOut 'latest.json.sig'
  & $tool sign $manifestPath $Key $sigPath
  if ($LASTEXITCODE -ne 0) { throw 'release_tool sign failed' }

  $setupSize = (Get-Item $setupPath).Length
  $report = [ordered]@{
    version = $Version
    build = $Build
    generated_at = (Get-Date).ToString('o')
    files = $stageFiles.Count
    raw_bytes = $rawBytes
    templates_bytes = $templatesBytes
    features_bytes = $featuresBytes
    full = [ordered]@{ file = $pkgName; size = $fullSize; sha256 = $fullHash }
    installer = [ordered]@{ file = $setupName; size = $setupSize; sha256 = (Get-Sha256Hex $setupPath) }
    full_with_ce = $fullCeInfo
    installer_with_ce = $setupCeInfo
    asset_packs = $cePacksManifest
    deltas = $deltaReports
  }
  Write-Utf8 (Join-Path $verOut "report-$Version.json") (($report | ConvertTo-Json -Depth 8) + "`n")

  Write-Host ''
  Write-Host "[release] done: $verOut"
  Write-Host ("  latest.json + latest.json.sig")
  Write-Host ("  {0}  {1:N1} MB" -f $pkgName, ($fullSize / 1MB))
  Write-Host ("  {0}  {1:N1} MB" -f $setupName, ($setupSize / 1MB))
  if ($setupCeInfo) {
    Write-Host ("  {0}  {1:N1} MB" -f $fullCeInfo.file, ($fullCeInfo.size / 1MB))
    Write-Host ("  {0}  {1:N1} MB" -f $setupCeInfo.file, ($setupCeInfo.size / 1MB))
    foreach ($cp in $cePacksManifest) {
      Write-Host ("  {0}  {1:N1} MB ({2} cards)" -f $cp.file, ($cp.size / 1MB), $cp.count)
    }
  }
  foreach ($d in $deltaReports) {
    Write-Host ("  {0}  {1:N1} MB (from {2})" -f $d.file, ($d.size / 1MB), $d.from)
  }
  Write-Host ("  files-$Version.json / report-$Version.json")
  Write-Host 'Upload latest.json, latest.json.sig, full/delta packages and the setup exe to the GitHub Release.'
} finally {
  if (Test-Path $work) { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }
}
