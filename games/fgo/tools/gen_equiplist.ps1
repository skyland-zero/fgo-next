<#
.SYNOPSIS
  从 MaaFgo 的 equip_list.json 生成 games/fgo/tables/equiplist.tsv（概念礼装图鉴/头像表）。

.DESCRIPTION
  「构建从者库」的礼装部分用这张表把 EquipFaces/list 头像模板映射到
  图鉴号/名称/稀有度/筛选标签。数据来自 MaaFgo（AGPL-3.0）的图鉴 JSON，
  本脚本只做格式转换（不拷贝其代码）。

  images 去 .png 后缀、逗号连接；filter_tag 为空时写 "-" 占位。
.EXAMPLE
  pwsh -File games/fgo/tools/gen_equiplist.ps1
#>
param(
    [string]$Catalog = 'D:\Coding\fgo-refs\MaaFgo\agent\custom\equip_list.json',
    [string]$Out = 'games\fgo\tables\equiplist.tsv'
)
$ErrorActionPreference = 'Stop'

$json = Get-Content -LiteralPath $Catalog -Raw -Encoding UTF8 | ConvertFrom-Json
$rows = [System.Collections.Generic.List[string]]::new()
foreach ($e in $json.equips) {
    if ($null -eq $e.collection_no) { continue }
    $images = @($e.images) | ForEach-Object { $_ -replace '\.png$', '' }
    if ($images.Count -eq 0) { continue }
    $name = ($e.name -replace '[\t\r\n]', ' ')
    $tag = if ($e.filter_tag) { $e.filter_tag } else { '-' }
    $rows.Add("$($e.id)`t$($e.collection_no)`t$name`t$($e.rarity)`t$($images -join ',')`t$tag")
}
if ($rows.Count -lt 100) { throw "生成的行数异常少: $($rows.Count)" }

$header = "id`tcollection_no`tname`trarity`timages`tfilter_tag"
$dir = Split-Path $Out -Parent
if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
$body = $header + "`n" + ($rows -join "`n")
Set-Content -LiteralPath $Out -Value $body -Encoding utf8
Write-Host "wrote $($rows.Count) rows to $Out"
