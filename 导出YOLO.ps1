# 把 X-AnyLabeling 的 LabelMe 标注导出为 YOLO 格式（3 类）
# 划分规则：每组按 23 -> 18/5、46 -> 36/10 等比例；验证集固定 1 张负样本，其余全为正样本
# 用法：powershell -ExecutionPolicy Bypass -File 导出YOLO.ps1
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$outName = 'yolo_3cls'
$out = Join-Path $root $outName
$seedFile = Join-Path $root '.yolo_split_seed.txt'
$inv = [Globalization.CultureInfo]::InvariantCulture
$utf8 = New-Object Text.UTF8Encoding($false)

# ---------- 安全护栏：只允许删除本脚本旁边的 yolo_3cls ----------
if (Test-Path -LiteralPath $out) {
    $full = (Resolve-Path -LiteralPath $out).Path
    $expect = Join-Path $root $outName
    if ($full -ne $expect -or (Split-Path -Leaf $full) -ne $outName) { throw "拒绝删除非预期目录：$full" }
    Remove-Item -LiteralPath $full -Recurse -Force
}

$classes = @('顶部缺陷（渣孔 砂眼）', '侧面缺陷（缩松 砂眼）', '砂眼特别大')
$classId = @{}
for ($i = 0; $i -lt $classes.Count; $i++) { $classId[$classes[$i]] = $i }

# ---------- 随机种子：首次生成后固定，删掉 .yolo_split_seed.txt 可换一套划分 ----------
if (Test-Path -LiteralPath $seedFile) {
    $seed = [int]((Get-Content -LiteralPath $seedFile -Raw).Trim())
} else {
    $seed = Get-Random -Minimum 1000 -Maximum 999999
    [IO.File]::WriteAllText($seedFile, "$seed`n", $utf8)
}

# ---------- 第一遍：读取全部标注 ----------
$missingJson = New-Object System.Collections.Generic.List[string]
$unknownLabels = @{}
$badBoxes = New-Object System.Collections.Generic.List[string]
$items = New-Object System.Collections.Generic.List[object]

$dirs = Get-ChildItem -LiteralPath $root -Directory |
        Where-Object { $_.Name -ne 'x-anylabeling-exif-backup' -and $_.Name -ne $outName } |
        Sort-Object Name

foreach ($d in $dirs) {
    foreach ($f in (Get-ChildItem -LiteralPath $d.FullName -Filter *.JPG -File | Sort-Object Name)) {
        $jsonPath = Join-Path $d.FullName ([IO.Path]::GetFileNameWithoutExtension($f.Name) + '.json')
        if (-not (Test-Path -LiteralPath $jsonPath)) {
            $missingJson.Add("$($d.Name)/$($f.Name)")
            continue
        }
        $o = Get-Content -LiteralPath $jsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $W = [double]$o.imageWidth
        $H = [double]$o.imageHeight
        if ($W -le 0 -or $H -le 0) { $missingJson.Add("尺寸缺失:$($d.Name)/$($f.Name)"); continue }

        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($s in @($o.shapes)) {
            $label = [string]$s.label
            if (-not $classId.ContainsKey($label)) {
                if ($unknownLabels.ContainsKey($label)) { $unknownLabels[$label]++ } else { $unknownLabels[$label] = 1 }
                continue
            }
            $xs = New-Object System.Collections.Generic.List[double]
            $ys = New-Object System.Collections.Generic.List[double]
            foreach ($p in @($s.points)) { $xs.Add([double]$p[0]); $ys.Add([double]$p[1]) }
            $x1 = [Math]::Min([Math]::Max(($xs | Measure-Object -Minimum).Minimum, 0), $W)
            $x2 = [Math]::Min([Math]::Max(($xs | Measure-Object -Maximum).Maximum, 0), $W)
            $y1 = [Math]::Min([Math]::Max(($ys | Measure-Object -Minimum).Minimum, 0), $H)
            $y2 = [Math]::Min([Math]::Max(($ys | Measure-Object -Maximum).Maximum, 0), $H)
            $bw = $x2 - $x1; $bh = $y2 - $y1
            if ($bw -le 0.5 -or $bh -le 0.5) { $badBoxes.Add("$($d.Name)/$($f.Name)"); continue }

            $cx = (($x1 + $x2) / 2) / $W
            $cy = (($y1 + $y2) / 2) / $H
            $nw = $bw / $W
            $nh = $bh / $H
            $lines.Add([string]::Format($inv, '{0} {1:F6} {2:F6} {3:F6} {4:F6}', $classId[$label], $cx, $cy, $nw, $nh))
        }

        $items.Add([pscustomobject]@{
            Folder = $d.Name
            File   = $f
            Lines  = $lines
            HasBox = ($lines.Count -gt 0)
            IsB    = ($f.Name -like 'IMG_b*')
            Split  = 'train'
            Role   = 'train'
        })
    }
}

# ---------- 划分：每组 nVal = round(N*5/23)；val 里 1 张负样本 + 其余正样本 ----------
$folderIdx = 0
foreach ($g in ($items | Group-Object Folder | Sort-Object Name)) {
    $folderIdx++
    $fs = ($seed + 101 * $folderIdx) % 2147483647

    $all = @($g.Group)
    $N = $all.Count
    $nVal = [int][Math]::Round($N * 5.0 / 23.0)
    if ($nVal -lt 1) { $nVal = 1 }
    if ($nVal -gt $N - 1) { $nVal = $N - 1 }

    $neg = @($all | Where-Object { -not $_.HasBox })     # 负样本 = 没有框的图（含所有 b 版）
    $pos = @($all | Where-Object { $_.HasBox })          # 正样本 = 有框的图

    $nValNeg = 0
    if ($neg.Count -ge 1) { $nValNeg = 1 }
    $nValPos = $nVal - $nValNeg
    if ($nValPos -gt $pos.Count) { $nValPos = $pos.Count }

    # 验证集那张负样本优先从 b 版里抽
    $negB = @($neg | Where-Object { $_.IsB })
    $valNeg = $null
    if ($nValNeg -eq 1) {
        if ($negB.Count -ge 1) { $valNeg = @($negB | Get-Random -Count 1 -SetSeed $fs)[0] }
        else { $valNeg = @($neg | Get-Random -Count 1 -SetSeed $fs)[0] }
        $valNeg.Split = 'val'; $valNeg.Role = 'neg'
    }

    if ($nValPos -gt 0) {
        $pool = @($pos | Where-Object { $_.Split -ne 'val' })
        foreach ($p in @($pool | Get-Random -Count $nValPos -SetSeed ($fs + 7))) {
            $p.Split = 'val'; $p.Role = 'pos'
        }
    }
}

# ---------- 第二遍：落盘 ----------
foreach ($split in 'train', 'val') {
    foreach ($kind in 'images', 'labels') {
        New-Item -ItemType Directory -Force -Path (Join-Path $out "$kind\$split") | Out-Null
    }
}

$trainList = New-Object System.Collections.Generic.List[string]
$valList = New-Object System.Collections.Generic.List[string]

foreach ($it in ($items | Sort-Object Folder, { $_.File.Name })) {
    $imgDir = Join-Path $out ("images\{0}\{1}" -f $it.Split, $it.Folder)
    $lblDir = Join-Path $out ("labels\{0}\{1}" -f $it.Split, $it.Folder)
    New-Item -ItemType Directory -Force -Path $imgDir | Out-Null
    New-Item -ItemType Directory -Force -Path $lblDir | Out-Null

    $destImg = Join-Path $imgDir $it.File.Name
    try { New-Item -ItemType HardLink -Path $destImg -Target $it.File.FullName -ErrorAction Stop | Out-Null }
    catch { Copy-Item -LiteralPath $it.File.FullName -Destination $destImg -Force }

    $text = ''
    if ($it.Lines.Count -gt 0) { $text = ($it.Lines -join "`n") + "`n" }
    $destLbl = Join-Path $lblDir ([IO.Path]::GetFileNameWithoutExtension($it.File.Name) + '.txt')
    [IO.File]::WriteAllText($destLbl, $text, $utf8)

    $rel = "images/$($it.Split)/$($it.Folder)/$($it.File.Name)"
    if ($it.Split -eq 'val') { $valList.Add($rel) } else { $trainList.Add($rel) }
}

# ---------- classes.txt / data.yaml / 列表 ----------
[IO.File]::WriteAllText((Join-Path $out 'classes.txt'), ($classes -join "`n") + "`n", $utf8)

$yaml = @('train: images/train', 'val: images/val', "nc: $($classes.Count)", 'names:')
for ($i = 0; $i -lt $classes.Count; $i++) { $yaml += "  ${i}: '$($classes[$i])'" }
[IO.File]::WriteAllText((Join-Path $out 'data.yaml'), ($yaml -join "`n") + "`n", $utf8)

[IO.File]::WriteAllText((Join-Path $out 'train.txt'), (($trainList -join "`n") + "`n"), $utf8)
[IO.File]::WriteAllText((Join-Path $out 'val.txt'), (($valList -join "`n") + "`n"), $utf8)

# ---------- 报告 ----------
$classBox = @{}
foreach ($c in $classes) { $classBox[$c] = 0 }
foreach ($it in $items) { foreach ($l in $it.Lines) { $classBox[$classes[[int]($l -split ' ')[0]]]++ } }

$trainItems = @($items | Where-Object Split -eq 'train')
$valItems = @($items | Where-Object Split -eq 'val')
$boxTotal = ($items | ForEach-Object { $_.Lines.Count } | Measure-Object -Sum).Sum

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('YOLO 三类导出报告')
[void]$sb.AppendLine("导出时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')    划分种子: $seed")
[void]$sb.AppendLine('')
[void]$sb.AppendLine("训练集: $($trainItems.Count) 张（负 $((@($trainItems | Where-Object { -not $_.HasBox })).Count)）   验证集: $($valItems.Count) 张（负 $((@($valItems | Where-Object { -not $_.HasBox })).Count)）   合计: $(($items | Measure-Object).Count) 张")
[void]$sb.AppendLine("框总数: $boxTotal")
[void]$sb.AppendLine('')
[void]$sb.AppendLine('按类别统计:')
for ($i = 0; $i -lt $classes.Count; $i++) {
    [void]$sb.AppendLine(('  {0}  {1,-22} {2,4} 框' -f $i, $classes[$i], $classBox[$classes[$i]]))
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('各组分配 (图/正/负 -> train+val，val 组成):')
foreach ($g in ($items | Group-Object Folder | Sort-Object Name)) {
    $all = @($g.Group)
    $pos = @($all | Where-Object HasBox).Count
    $neg = $all.Count - $pos
    $tr = @($all | Where-Object Split -eq 'train').Count
    $va = @($all | Where-Object Split -eq 'val')
    $vaNeg = @($va | Where-Object { -not $_.HasBox }).Count
    $vaPos = $va.Count - $vaNeg
    [void]$sb.AppendLine(('  {0,-26} {1,3}张 正{2,3} 负{3,2}  ->  train {4,2} + val {5,2}  (val: {6}负+{7}正)' -f $g.Name, $all.Count, $pos, $neg, $tr, $va.Count, $vaNeg, $vaPos))
}
[void]$sb.AppendLine('')
if ($missingJson.Count -gt 0) { [void]$sb.AppendLine('未导出（没有 json）: ' + ($missingJson -join ', ')) }
if ($badBoxes.Count -gt 0) { [void]$sb.AppendLine('退化框（已丢弃）: ' + ($badBoxes -join ', ')) }
if ($unknownLabels.Count -gt 0) { [void]$sb.AppendLine('未知类别: ' + (($unknownLabels.Keys) -join ', ')) }
[IO.File]::WriteAllText((Join-Path $out '导出报告.txt'), $sb.ToString(), $utf8)

"OK -> $out  (seed=$seed)"
"train=$($trainItems.Count) val=$($valItems.Count) boxes=$boxTotal"
"missing=$($missingJson.Count) unknown=$($unknownLabels.Count) bad=$($badBoxes.Count)"