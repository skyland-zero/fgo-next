<#
.SYNOPSIS
  从 FGO-py 的 fgoMetadata servantData 生成 games/fgo/tables/servantdata.tsv。

.DESCRIPTION
  servantData 每行形如:  123:(class, f2, f3, f4, (np0, np1), ((t0,a0),(t1,a1),(t2,a2)))
  Turn 决策只用 class（从者职阶）与三技能 (类型, 参数)。
  本脚本按行提取全部整数（每行应为 11 个），写成 TSV（制表符分隔、含表头）。
  数据来源 FGO-py（AGPL-3.0）元数据；本脚本只做格式转换，不含代码拷贝。

.EXAMPLE
  pwsh -File games/fgo/tools/gen_servantdata.ps1
#>
param(
    [string]$Metadata = 'D:\Coding\fgo-refs\FGO-py\FGO-py\fgoMetadata.py',
    [string]$Out = 'games\fgo\tables\servantdata.tsv'
)
$ErrorActionPreference = 'Stop'

$lines = Get-Content $Metadata
$rows = [System.Collections.Generic.List[string]]::new()
foreach ($line in $lines) {
    if ($line -match '^\s*(\d+):\((.*)\)\s*,?\s*$') {
        $id = $Matches[1]
        $ints = [regex]::Matches($Matches[2], '-?\d+') | ForEach-Object { $_.Value }
        if ($ints.Count -ne 12) { throw "servantData 行整数个数异常($($ints.Count)): $line" }
        $rows.Add("$id`t$($ints -join "`t")")
    }
}
if ($rows.Count -lt 100) { throw "生成的行数异常少: $($rows.Count)" }

$header = "id`tclass`tx2`tx3`tx4`tnp0`tnp1`ts1t`ts1a`ts2t`ts2a`ts3t`ts3a"
$dir = Split-Path $Out -Parent
if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
$body = $header + "`n" + ($rows -join "`n")
Set-Content -Path $Out -Value $body -Encoding utf8
Write-Host "wrote $($rows.Count) rows to $Out"
