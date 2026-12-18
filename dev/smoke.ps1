# 一条龙冒烟：构建 → 起开发实例(60716) → /api/version、/api/status、SSE 首帧
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
Push-Location $root
$proc = $null
try {
    zig build
    $exe = Join-Path $root 'zig-out\bin\automation-server.exe'
    if (-not (Test-Path $exe)) { throw "构建产物不存在: $exe" }

    $errLog = Join-Path $env:TEMP 'automation-smoke.err'
    $proc = Start-Process -FilePath $exe `
        -ArgumentList '-addr', '127.0.0.1:60716', '-game', 'games/fgo' `
        -PassThru -NoNewWindow `
        -RedirectStandardError $errLog
    Start-Sleep -Milliseconds 800

    Write-Host '--- GET /api/version'
    curl.exe -s 'http://127.0.0.1:60716/api/version'

    Write-Host '--- GET /api/game'
    curl.exe -s 'http://127.0.0.1:60716/api/game'

    Write-Host '--- GET /api/status'
    curl.exe -s 'http://127.0.0.1:60716/api/status'

    Write-Host '--- GET /api/tasks (任务注册表骨架，22 条)'
    try {
        $taskArr = (curl.exe -s 'http://127.0.0.1:60716/api/tasks') | ConvertFrom-Json
        Write-Host "tasks=$($taskArr.Count) groups=$(($taskArr | Group-Object group | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ' ')"
    } catch {
        Write-Host "任务列表解析跳过: $_"
    }

    Write-Host '--- GET /api/screenshot（未连接应 404 + error JSON）'
    curl.exe -s 'http://127.0.0.1:60716/api/screenshot'
    Write-Host ''

    Write-Host '--- GET /api/devices'
    $devsJson = curl.exe -s 'http://127.0.0.1:60716/api/devices'
    Write-Host $devsJson
    $devs = @($devsJson | ConvertFrom-Json)
    if ($devs.Count -gt 0) {
        $serial = $devs[0].serial
        Write-Host "--- POST /api/device/connect ($serial)"
        $body = @{ serial = $serial } | ConvertTo-Json -Compress
        curl.exe -s -X POST -H 'Content-Type: application/json' -d $body 'http://127.0.0.1:60716/api/device/connect'
        Write-Host ''
        Write-Host '--- GET /api/screenshot（连接后应回 JPEG + X-Frame-Seq）'
        $jpg = Join-Path $env:TEMP 'automation-smoke.jpg'
        $hdr = Join-Path $env:TEMP 'automation-smoke.hdr'
        curl.exe -s -D $hdr -o $jpg 'http://127.0.0.1:60716/api/screenshot'
        Get-Content $hdr | Select-String -Pattern 'HTTP/|content-type|x-frame-seq'
        $bytes = [IO.File]::ReadAllBytes($jpg)
        if ($bytes.Length -lt 2 -or $bytes[0] -ne 0xFF -or $bytes[1] -ne 0xD8) {
            throw "screenshot 不是 JPEG（$($bytes.Length) bytes）"
        }
        Write-Host "screenshot OK ($($bytes.Length) bytes)"
    } else {
        Write-Host '--- 无 ADB 设备：POST /api/device/connect 应回可读错误'
        curl.exe -s -X POST -H 'Content-Type: application/json' -d '{"serial":""}' 'http://127.0.0.1:60716/api/device/connect'
        Write-Host ''
    }

    Write-Host '--- POST /api/device/connect (mumu:0 高速通道，无 MuMu 时跳过属正常)'
    $mumuResp = curl.exe -s -X POST -H 'Content-Type: application/json' -d '{"serial":"mumu:0"}' 'http://127.0.0.1:60716/api/device/connect'
    Write-Host $mumuResp
    if ($mumuResp -match '"ok":true') {
        $jpg2 = Join-Path $env:TEMP 'automation-smoke-mumu.jpg'
        curl.exe -s -o $jpg2 'http://127.0.0.1:60716/api/screenshot'
        $bytes2 = [IO.File]::ReadAllBytes($jpg2)
        if ($bytes2.Length -lt 2 -or $bytes2[0] -ne 0xFF -or $bytes2[1] -ne 0xD8) {
            throw "MuMu screenshot 不是 JPEG（$($bytes2.Length) bytes）"
        }
        Write-Host "mumu screenshot OK ($($bytes2.Length) bytes)"
    } else {
        Write-Host 'MuMu 不可用（本机未装或无运行实例），跳过'
    }

    Write-Host '--- POST /api/tasks/start (preview 实时预览；无设备时回错误属正常)'
    curl.exe -s -X POST -H 'Content-Type: application/json' -d '{"task_id":"preview","opts":{"interval":"300"}}' 'http://127.0.0.1:60716/api/tasks/start'
    Write-Host ''
    Start-Sleep -Milliseconds 1500
    Write-Host '--- GET /api/status (预览运行时应 stage=运行中, task_id=preview)'
    curl.exe -s 'http://127.0.0.1:60716/api/status'
    Write-Host ''
    Write-Host '--- GET /api/screenshot (运行中应发缓存帧 JPEG)'
    $jpg3 = Join-Path $env:TEMP 'automation-smoke-preview.jpg'
    curl.exe -s -o $jpg3 'http://127.0.0.1:60716/api/screenshot'
    if (Test-Path $jpg3) {
        $bytes3 = [IO.File]::ReadAllBytes($jpg3)
        if ($bytes3.Length -ge 2 -and $bytes3[0] -eq 0xFF -and $bytes3[1] -eq 0xD8) {
            Write-Host "preview screenshot OK ($($bytes3.Length) bytes)"
        }
    }
    Write-Host '--- POST /api/admin/reload'
    curl.exe -s -X POST -H 'Content-Type: application/json' -d '{"templates":true}' 'http://127.0.0.1:60716/api/admin/reload'
    Write-Host ''

    Write-Host '--- GET /api/events (SSE, 3s 后超时属正常，应能看到 status 首帧与 frame 事件)'
    curl.exe -s -N --max-time 3 'http://127.0.0.1:60716/api/events'

    Write-Host '--- POST /api/tasks/stop'
    curl.exe -s -X POST 'http://127.0.0.1:60716/api/tasks/stop'
    Write-Host ''
    Write-Host '--- GET /api/status (停止后应 stage=已停止, task_id 空)'
    curl.exe -s 'http://127.0.0.1:60716/api/status'
    Write-Host ''
    Write-Host '--- POST /api/tasks/start farm (骨架桩，应 ok 后很快已停止；无设备回错误亦可)'
    curl.exe -s -X POST -H 'Content-Type: application/json' -d '{"task_id":"farm","opts":{}}' 'http://127.0.0.1:60716/api/tasks/start'
    Write-Host ''
    Start-Sleep -Milliseconds 800
    curl.exe -s 'http://127.0.0.1:60716/api/status'
    Write-Host ''
    Write-Host '--- POST /api/tasks/start 未知任务 (应回错误 JSON)'
    curl.exe -s -X POST -H 'Content-Type: application/json' -d '{"task_id":"nope","opts":{}}' 'http://127.0.0.1:60716/api/tasks/start'
    Write-Host ''

    Write-Host '--- server stderr'
    if (Test-Path $errLog) { Get-Content $errLog }

    Write-Host 'smoke OK'
}
finally {
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    Pop-Location
}
