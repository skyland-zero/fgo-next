<#
.SYNOPSIS
  从 MaaFgo 的 servant_list.json 生成 games/fgo/tables/servantlist.tsv（从者图鉴/头像表）。

.DESCRIPTION
  「构建从者库」任务用这张表把识别到的 servant_face 头像模板映射到
  图鉴号/名称/职阶/稀有度。数据来自 MaaFgo（AGPL-3.0）的图鉴 JSON，
  本脚本只做格式转换（不拷贝其代码）。

  排除 collection_no 为空的内部变体/NPC（与 MaaFgo inventory_scan_action.py
  `_build_servant_inventory` 一致），images 去 .png 后缀、逗号连接。

.EXAMPLE
  pwsh -File games/fgo/tools/gen_servantlist.ps1
#>
param(
    [string]$Catalog = 'D:\Coding\fgo-refs\MaaFgo\agent\custom\servant_list.json',
    [string]$Out = 'games\fgo\tables\servantlist.tsv'
)
$ErrorActionPreference = 'Stop'

$json = Get-Content -LiteralPath $Catalog -Raw -Encoding UTF8 | ConvertFrom-Json
$rows = [System.Collections.Generic.List[string]]::new()
$excluded = 0
foreach ($s in $json.servants) {
    if ($null -eq $s.collection_no) { $excluded++; continue }
    $images = @($s.images) | ForEach-Object { $_ -replace '\.png$', '' }
    if ($images.Count -eq 0) { continue }
    $name = ($s.name -replace '[\t\r\n]', ' ')
    $rows.Add("$($s.id)`t$($s.collection_no)`t$name`t$($s.class)`t$($s.rarity)`t$($images -join ',')")
}
if ($rows.Count -lt 100) { throw "生成的行数异常少: $($rows.Count)" }

$header = "id`tcollection_no`tname`tclass`trarity`timages"
$dir = Split-Path $Out -Parent
if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
$body = $header + "`n" + ($rows -join "`n")
Set-Content -LiteralPath $Out -Value $body -Encoding utf8
Write-Host "wrote $($rows.Count) rows to $Out (excluded $excluded no-collection-no variants)"
