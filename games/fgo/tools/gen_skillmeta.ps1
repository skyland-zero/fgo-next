<#
.SYNOPSIS
  从 MaaFgo catalog.json 提取全从者战斗元数据至 games/fgo/tables/skillmeta.tsv，
  并补充 games/fgo/tables/servantdata.tsv 缺失的图鉴编号 (478..487)。

.DESCRIPTION
  数据来源：MaaFgo `agent/battle_editor/data/catalog.json`（AGPL-3.0）；
  本脚本仅作格式提取转换，不拷贝运行时代码。
#>
param(
    [string]$Catalog = 'D:\Coding\fgo-refs\MaaFgo\agent\battle_editor\data\catalog.json',
    [string]$ServantDataPath = 'D:\Coding\fgo-next\games\fgo\tables\servantdata.tsv',
    [string]$OutMeta = 'D:\Coding\fgo-next\games\fgo\tables\skillmeta.tsv'
)
$ErrorActionPreference = 'Stop'

$classMap = @{
    'shielder'   = 0
    'saber'      = 1
    'archer'     = 2
    'lancer'     = 3
    'rider'      = 4
    'caster'     = 5
    'assassin'   = 6
    'berserker'  = 7
    'ruler'      = 8
    'avenger'    = 9
    'alterEgo'   = 10
    'moonCancer' = 11
    'foreigner'  = 12
    'pretender'  = 13
    'beast'      = 14
    'unBeast'    = 14
}

$json = Get-Content -LiteralPath $Catalog -Raw -Encoding UTF8 | ConvertFrom-Json

# 从 servantlist.tsv 补足新从者的 class / rarity 兜底（部分高编号条目 catalog.combat 为空）。
$slMeta = @{}
$slPath = 'D:\Coding\fgo-next\games\fgo\tables\servantlist.tsv'
if (Test-Path $slPath) {
    foreach ($r in (Import-Csv -Delimiter "`t" $slPath)) {
        $cno = 0
        if ([int]::TryParse($r.collection_no, [ref]$cno) -and $cno -gt 0 -and -not $slMeta.ContainsKey($cno)) {
            $slMeta[$cno] = $r
        }
    }
}

# 记录已有 servantdata.tsv 编号，避免覆写已有标定行，仅补全缺失的高编号从者。
$existingIds = [System.Collections.Generic.HashSet[int]]::new()
$sdLines = [System.Collections.Generic.List[string]]::new()
foreach ($l in (Get-Content -LiteralPath $ServantDataPath -Encoding UTF8)) {
    if ($l.Trim().Length -eq 0) { continue }
    $sdLines.Add($l)
    $parts = $l -split "`t"
    $n = 0
    if ($parts.Count -gt 0 -and [int]::TryParse($parts[0], [ref]$n)) {
        [void]$existingIds.Add($n)
    }
}

function Parse-SkillMeta($servant, [int]$slotNum) {
    $base = $servant.skills | Where-Object { $_.num -eq $slotNum } | Select-Object -First 1
    $variants = @($servant.skillVariants | Where-Object { $_.num -eq $slotNum })
    $latest = if ($variants.Count -gt 0) { $variants | Sort-Object priority | Select-Object -Last 1 } else { $base }
    if ($null -eq $latest) {
        return @{ cd = 6; tgt = 0; tags = 0; np = 0; sd_t = 0; sd_a = 0 }
    }

    $cd = 6
    if ($latest.coolDown -and $latest.coolDown.Count -gt 0) {
        $cd = [int]$latest.coolDown[-1]
    }
    $tgt = 0
    if ($latest.interaction -and $latest.interaction.kind) {
        switch ($latest.interaction.kind) {
            'ally'   { $tgt = 1 }
            'enemy'  { $tgt = 2 }
            'option' { $tgt = 3 }
            default  { $tgt = 0 }
        }
    } elseif ($latest.target -eq 'ally') {
        $tgt = 1
    }

    $tags = 0
    $chargeVal = 0
    $allTurns = [System.Collections.Generic.List[int]]::new()
    $detail = [string]$latest.detail

    if ($latest.effects -and $latest.effects.Count -gt 0) {
        foreach ($ef in $latest.effects) {
            $t = [string]$ef.type
            $tgtStr = [string]$ef.target
            if ($tgtStr -in @('ptAll', 'ptOne', 'ptOther', 'party')) { $tags = $tags -bor 1024 }
            if ($null -ne $ef.turns -and [int]$ef.turns -gt 0) { $allTurns.Add([int]$ef.turns) }

            switch ($t) {
                'upAtk'           { $tags = $tags -bor 1 }
                'downDefence'     { $tags = $tags -bor 1 }
                'upCommandall'    { $tags = $tags -bor 2 }
                'upNpdamage'      { $tags = $tags -bor 4 }
                'upCriticaldamage'{ $tags = $tags -bor 8 }
                'upStarweight'    { $tags = $tags -bor 8 }
                'gainNp'          {
                    $tags = $tags -bor 16
                    if ($ef.value -and $ef.value.skill_level) {
                        $v = [int][Math]::Round([double]$ef.value.skill_level[-1])
                        if ($v -gt $chargeVal) { $chargeVal = $v }
                    }
                }
                'upNp'            { $tags = $tags -bor 32 }
                'regainNp'        { $tags = $tags -bor 32 }
                'gainStar'        { $tags = $tags -bor 64 }
                'regainStar'      { $tags = $tags -bor 64 }
                'upCriticalpoint' { $tags = $tags -bor 64 }
                'invincible'      { $tags = $tags -bor 128 }
                'avoidance'       { $tags = $tags -bor 128 }
                'upDefence'       { $tags = $tags -bor 128 }
                'pierceInvincible'{ $tags = $tags -bor 128 }
                'downAtk'         { $tags = $tags -bor 128 }
                'downCriticalrate'{ $tags = $tags -bor 128 }
                'downNpdamage'    { $tags = $tags -bor 128 }
                'gainHp'          { $tags = $tags -bor 256 }
                'delayNpturn'     { $tags = $tags -bor 512 }
                'unparsed'        {
                    $orig = [string]$ef.original_type
                    if ($orig -match 'guts') { $tags = $tags -bor 128 }
                    elseif ($orig -match 'hate|target') { $tags = $tags -bor 128 }
                    elseif ($orig -match 'upCommandall') { $tags = $tags -bor 2 }
                    elseif ($orig -match 'upNpdamage') { $tags = $tags -bor 4 }
                    elseif ($orig -match 'upCriticaldamage') { $tags = $tags -bor 8 }
                    elseif ($orig -match 'subState') { $tags = $tags -bor 256 }
                }
            }
        }
    }

    # 补充解析细节文案（覆盖暂无结构化 effects 的新从者或部分 unparsed）
    if ($latest.targets) {
        foreach ($ts in $latest.targets) {
            if ($ts -in @('ptAll', 'ptOne', 'ptOther')) { $tags = $tags -bor 1024 }
        }
    }
    if ($detail -match '攻击力提升|攻撃力をアップ|防御力降低|防御力をダウン|特攻') { $tags = $tags -bor 1 }
    if ($detail -match '指令卡性能提升|カード性能をアップ') { $tags = $tags -bor 2 }
    if ($detail -match '宝具威力提升|宝具威力をアップ') { $tags = $tags -bor 4 }
    if ($detail -match '暴击威力|クリティカル威力|集中度') { $tags = $tags -bor 8 }
    if ($detail -match '宝具值(小幅|大幅|略微)?增加|NPを増やす') {
        $tags = $tags -bor 16
        if ($chargeVal -eq 0) {
            if ($detail -match 'ものすごく|大幅') { $chargeVal = 50 } else { $chargeVal = 20 }
        }
    }
    if ($detail -match '每回合(获得)?NP|毎ターンNP|宝具值获得量|NP獲得量') { $tags = $tags -bor 32 }
    if ($detail -match '暴击星|スターを(獲得|大量獲得)|スター発生') { $tags = $tags -bor 64 }
    if ($detail -match '无敌|無敵|回避|毅力|ガッツ|防御力提升|防御力をアップ|目标集中|ターゲット集中|特殊耐性|ガード') { $tags = $tags -bor 128 }
    if ($detail -match '生命值回复|HPを回復') { $tags = $tags -bor 256 }
    if ($detail -match '充能减少|チャージを減らし|封印|眩晕|スタン|魅惑') { $tags = $tags -bor 512 }

    # 是否只有 1 回合（且无 3+ 回合长 Buff）的爆发/防保技能
    if ($allTurns.Count -gt 0 -and ($allTurns | Measure-Object -Maximum).Maximum -eq 1) {
        $tags = $tags -bor 2048
    } elseif ($allTurns.Count -eq 0 -and ($detail -match '\(1回合\)|\(1ターン\)') -and -not ($detail -match '\([3-9]回合\)|\([3-9]ターン\)')) {
        $tags = $tags -bor 2048
    }

    # 映射兜底 servantdata.tsv 格式 (sd_t, sd_a) 供无 skillmeta 扩展路径与兼容行
    $sd_t = 0; $sd_a = 0
    if (($tags -band 512) -ne 0 -and ($tags -band 128) -ne 0) { $sd_t = 8; $sd_a = 5 }
    elseif (($tags -band 16) -ne 0) {
        $sd_t = 2
        if ($tgt -eq 1) { $sd_a = 1 }
        elseif ($detail -match '自身以外') { $sd_a = 2 }
        elseif (($tags -band 1024) -ne 0) { $sd_a = 0 }
        else { $sd_a = 5 }
    } elseif (($tags -band 4) -ne 0 -and ($tags -band 1) -eq 0) {
        $sd_t = 3; $sd_a = if ($tgt -eq 1) { 1 } else { 5 }
    } elseif (($tags -band (1 -bor 2 -bor 4 -bor 8)) -ne 0) {
        if ($tgt -eq 1) { $sd_t = 5; $sd_a = 1 }
        elseif (($tags -band 1024) -ne 0) { $sd_t = 4; $sd_a = 5 }
        else { $sd_t = 1; $sd_a = 5 }
    } elseif (($tags -band 256) -ne 0) {
        $sd_t = 7; $sd_a = if ($tgt -eq 1) { 1 } elseif (($tags -band 1024) -ne 0) { 0 } else { 5 }
    } elseif (($tags -band 128) -ne 0) {
        $sd_t = 8; $sd_a = 5
    }

    return @{ cd = $cd; tgt = $tgt; tags = $tags; np = $chargeVal; sd_t = $sd_t; sd_a = $sd_a }
}

$metaRows = [System.Collections.Generic.List[string]]::new()
$addedSd = 0

foreach ($s in ($json.servants | Sort-Object collectionNo)) {
    $col = [int]$s.collectionNo
    if ($col -le 0) { continue }

    $atk = 9500
    if ($s.combat -and $s.combat.atkMax) { $atk = [int]$s.combat.atkMax }
    else {
        $rar = if ($s.rarity) { [int]$s.rarity } elseif ($slMeta.ContainsKey($col)) { [int]$slMeta[$col].rarity } else { 4 }
        $atk = switch ($rar) { 5 { 11200 } 4 { 9300 } default { 7000 } }
    }

    $npCardRaw = if ($s.np -and $s.np.cardType) { [int]$s.np.cardType } else { 1 }
    $npColor = switch ($npCardRaw) { 1 { 0 } 3 { 1 } 2 { 2 } default { 0 } }

    $npType = 2
    $npScore = 0
    $npVar = if ($s.npVariants -and $s.npVariants.Count -gt 0) { $s.npVariants[-1] } else { $null }
    $npDetail = if ($npVar -and $npVar.detail) { [string]$npVar.detail } else { "" }
    if ($npVar -and $npVar.npType) {
        $npType = switch ([string]$npVar.npType) { 'single' { 0 } 'aoe' { 1 } default { 2 } }
    } elseif ($npDetail -match '敌方全体|敵全体') {
        $npType = 1
    } elseif ($npDetail -match '敌方单体|敵単体') {
        $npType = 0
    }
    if ($npType -eq 0) {
        $npScore = 900
    } elseif ($npType -eq 1) {
        $npScore = 450
    }

    $s1 = Parse-SkillMeta $s 1
    $s2 = Parse-SkillMeta $s 2
    $s3 = Parse-SkillMeta $s 3

    $metaRows.Add("$col`t$atk`t$npType`t$npColor`t$npScore`t$($s1.cd)`t$($s1.tgt)`t$($s1.tags)`t$($s1.np)`t$($s2.cd)`t$($s2.tgt)`t$($s2.tags)`t$($s2.np)`t$($s3.cd)`t$($s3.tgt)`t$($s3.tags)`t$($s3.np)")

    if (-not $existingIds.Contains($col) -and $s.skills.Count -gt 0) {
        [void]$existingIds.Add($col)
        $clsName = if ($s.combat -and $s.combat.class) { [string]$s.combat.class } elseif ($slMeta.ContainsKey($col)) { [string]$slMeta[$col].class } else { "saber" }
        $clsId = if ($classMap.ContainsKey($clsName)) { $classMap[$clsName] } else { 1 }
        $sdLines.Add("$col`t$clsId`t0`t6`t1`t$npType`t$npColor`t$($s1.sd_t)`t$($s1.sd_a)`t$($s2.sd_t)`t$($s2.sd_a)`t$($s3.sd_t)`t$($s3.sd_a)")
        $addedSd++
    }
}

$header = "id`tatk`tnp_type`tnp_color`tnp_score`ts1_cd`ts1_tgt`ts1_tags`ts1_np`ts2_cd`ts2_tgt`ts2_tags`ts2_np`ts3_cd`ts3_tgt`ts3_tags`ts3_np"
Set-Content -LiteralPath $OutMeta -Value ($header + "`n" + ($metaRows -join "`n")) -Encoding utf8
Set-Content -LiteralPath $ServantDataPath -Value ($sdLines -join "`n") -Encoding utf8
Write-Host "wrote $($metaRows.Count) rows to $OutMeta (added $addedSd rows to servantdata.tsv)"
