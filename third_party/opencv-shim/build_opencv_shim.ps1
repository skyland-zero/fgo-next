<#
.SYNOPSIS
  构建裁剪版 OpenCV 静态 shim DLL（automation_opencv_shim.dll，约 5.4 MB）。

.DESCRIPTION
  只编 core+imgproc 两个模块（imgproc 的依赖 geometry/flann 自动带上），
  关 IPP/OpenCL/FFMPEG，CPU 派发只留 AVX2，静态 CRT。
  静态链接进 shim.dll 后由链接器死代码剥离，最终产物约 5.4 MB
  （对比官方全量 opencv_world510.dll 79.5 MB）。

  依赖：CMake、VS2022 BuildTools（vcvars64.bat + cl）。运行时零依赖
  （静态 CRT，不需要 OpenCV 环境变量，也不要求单独部署任何 OpenCV DLL）。

.PARAMETER Version
  OpenCV 版本（默认 5.1.0，决定下载地址与库文件名中的 510）。

.PARAMETER WorkDir
  源码与构建目录（默认 ./work，已被 .gitignore 忽略）。

.PARAMETER SourceDir
  已解压的 OpenCV 源码目录；为空时从 GitHub 下载并解压到 WorkDir。

.PARAMETER BuildDir
  已配置好的静态构建目录（复用时存在 opencv_imgproc*.lib 即跳过配置与构建）。

.PARAMETER OutDir
  产物输出目录（默认 ./prebuilt：automation_opencv_shim.dll/.lib + LICENSE）。

.EXAMPLE
  pwsh -File third_party/opencv-shim/build_opencv_shim.ps1
  # 复用已下载源码与已构建静态库（只重新链接 shim）：
  pwsh -File third_party/opencv-shim/build_opencv_shim.ps1 -SourceDir C:\path\to\opencv-5.1.0 -BuildDir C:\path\to\build-static
#>
param(
    [string]$Version = '5.1.0',
    [string]$WorkDir = '',
    [string]$SourceDir = '',
    [string]$BuildDir = '',
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'

$Root = $PSScriptRoot
if (-not $WorkDir)   { $WorkDir = Join-Path $Root 'work' }
if (-not $SourceDir) { $SourceDir = Join-Path $WorkDir "opencv-$Version" }
if (-not $BuildDir)  { $BuildDir = Join-Path $WorkDir 'build-static' }
if (-not $OutDir)    { $OutDir = Join-Path $Root 'prebuilt' }
New-Item -ItemType Directory -Force -Path $WorkDir, $OutDir | Out-Null

function Invoke-Native {
    param([string]$Exe, [string[]]$NativeArgs, [string]$What)
    & $Exe @NativeArgs
    if ($LASTEXITCODE -ne 0) { throw "$What failed (exit=$LASTEXITCODE): $Exe $($NativeArgs -join ' ')" }
}

# --- 1. 源码 ---------------------------------------------------------------
if (-not (Test-Path (Join-Path $SourceDir 'CMakeLists.txt'))) {
    $tarball = Join-Path $WorkDir "opencv-$Version.tar.gz"
    if (-not (Test-Path $tarball)) {
        Write-Host "[shim] 下载 OpenCV $Version 源码 ..."
        Invoke-Native 'curl.exe' @('-L', '--fail', '-o', $tarball,
            "https://github.com/opencv/opencv/archive/refs/tags/$Version.tar.gz") 'download'
    }
    Write-Host "[shim] 解压源码 ..."
    Invoke-Native 'tar.exe' @('-xzf', $tarball, '-C', $WorkDir) 'extract'
}
if (-not (Test-Path $SourceDir)) { throw "OpenCV source not found: $SourceDir" }

# --- 2. 配置 + 构建静态 core/imgproc ---------------------------------------
$libDir = Join-Path $BuildDir 'lib/Release'
$imgprocLib = Get-ChildItem $libDir -Filter 'opencv_imgproc*.lib' -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $imgprocLib) {
    Write-Host "[shim] 配置裁剪静态构建（core+imgproc，无 IPP/OpenCL/FFMPEG，AVX2 派发）..."
    $cmakeArgs = @(
        '-S', $SourceDir, '-B', $BuildDir,
        '-G', 'Visual Studio 17 2022', '-A', 'x64',
        '-DCMAKE_BUILD_TYPE=Release',
        '-DBUILD_LIST=core;imgproc',
        '-DBUILD_SHARED_LIBS=OFF',
        '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded',
        '-DOPENCV_PYTHON_SKIP_DETECTION=ON',
        '-DBUILD_opencv_world=OFF',
        '-DWITH_OPENCL=OFF', '-DWITH_IPP=OFF', '-DWITH_FFMPEG=OFF', '-DWITH_VTK=OFF',
        '-DBUILD_TESTS=OFF', '-DBUILD_PERF_TESTS=OFF', '-DBUILD_EXAMPLES=OFF', '-DBUILD_DOCS=OFF',
        '-DENABLE_PRECOMPILED_HEADERS=OFF',
        '-DCPU_BASELINE=SSE4_2', '-DCPU_DISPATCH=AVX2'
    )
    Invoke-Native 'cmake' $cmakeArgs 'cmake configure'
    Write-Host "[shim] 构建 opencv_imgproc（静态，含依赖）..."
    Invoke-Native 'cmake' @('--build', $BuildDir, '--config', 'Release', '--target', 'opencv_imgproc', '--parallel') 'cmake build'
    $imgprocLib = Get-ChildItem $libDir -Filter 'opencv_imgproc*.lib' | Select-Object -First 1
}
if (-not $imgprocLib) { throw "static opencv_imgproc lib not produced under $libDir" }
Write-Host "[shim] 使用静态库: $($imgprocLib.Name)"

# --- 3. 找 vcvars -----------------------------------------------------------
$vcvars = @(
    'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat'
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $vcvars) {
    $vcvars = Get-ChildItem 'C:\Program Files*\Microsoft Visual Studio\*\*\VC\Auxiliary\Build\vcvars64.bat' -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
}
if (-not $vcvars) { throw 'vcvars64.bat not found (需要 VS2022 BuildTools)' }

# --- 4. 编译并链接 shim ------------------------------------------------------
$batPath = Join-Path $WorkDir 'build_shim.bat'
$shimCpp = Join-Path $Root 'shim.cpp'
$shimObj = Join-Path $WorkDir 'shim.obj'
$dllOut  = Join-Path $OutDir 'automation_opencv_shim.dll'
$libOut  = Join-Path $OutDir 'automation_opencv_shim.lib'
$incCore    = Join-Path $SourceDir 'modules/core/include'
$incImgproc = Join-Path $SourceDir 'modules/imgproc/include'
$incGeom    = Join-Path $SourceDir 'modules/geometry/include'
$incFlann   = Join-Path $SourceDir 'modules/flann/include'
$thirdLib   = Join-Path $BuildDir '3rdparty/lib/Release'
$avx2Core   = Join-Path $BuildDir 'modules/core/opencv_core_AVX2.dir/Release'
$avx2Img    = Join-Path $BuildDir 'modules/imgproc/opencv_imgproc_AVX2.dir/Release'
$verSuffix  = ($Version -split '\.') -join ''
$bat = @"
@echo off
call "$vcvars" >nul
cl /nologo /EHsc /O2 /MT /std:c++17 /utf-8 /c /I "$incCore" /I "$incImgproc" /I "$incGeom" /I "$incFlann" /I "$BuildDir" "$shimCpp" /Fo:"$shimObj"
if errorlevel 1 exit /b %ERRORLEVEL%
link /nologo /DLL /OUT:"$dllOut" /IMPLIB:"$libOut" "$shimObj" /LIBPATH:"$libDir" /LIBPATH:"$thirdLib" /LIBPATH:"$avx2Core" /LIBPATH:"$avx2Img" opencv_imgproc${verSuffix}.lib opencv_imgproc_AVX2.lib opencv_core${verSuffix}.lib opencv_core_AVX2.lib opencv_geometry${verSuffix}.lib opencv_flann${verSuffix}.lib libclapack.lib ittnotify.lib ws2_32.lib comctl32.lib advapi32.lib user32.lib ole32.lib oleaut32.lib /EXPORT:ocv_abi_version /EXPORT:ocv_set_threads /EXPORT:ocv_create /EXPORT:ocv_update /EXPORT:ocv_match /EXPORT:ocv_tmpl_create /EXPORT:ocv_tmpl_destroy /EXPORT:ocv_match_tmpl /EXPORT:ocv_count_components /EXPORT:ocv_match_all /EXPORT:ocv_resize /EXPORT:ocv_resize_flipped /EXPORT:ocv_crop /EXPORT:ocv_trim_thread_scratch /EXPORT:ocv_destroy
exit /b %ERRORLEVEL%
"@
Set-Content -Path $batPath -Value $bat -Encoding ascii
Write-Host "[shim] 编译链接 shim ..."
Invoke-Native 'cmd.exe' @('/c', $batPath) 'shim build'

# --- 5. 许可证与产物清单 ------------------------------------------------------
$licenseSrc = Join-Path $SourceDir 'LICENSE'
if (Test-Path $licenseSrc) { Copy-Item $licenseSrc (Join-Path $OutDir 'LICENSE-OpenCV.txt') -Force }
foreach ($f in @($dllOut, $libOut)) {
    if (Test-Path $f) {
        $item = Get-Item $f
        Write-Host ("[shim] {0}  {1:N2} MB" -f $item.Name, ($item.Length / 1MB))
    }
}
Write-Host "[shim] 完成。产物在 $OutDir"
