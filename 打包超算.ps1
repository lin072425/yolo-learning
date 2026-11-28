# 打包活塞缺陷 3 类 YOLO 数据集，供超算训练
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$src  = Join-Path $root 'yolo_3cls'
$stage = Join-Path (Split-Path -Parent $root) 'piston_3cls_YOLO'
$zip  = Join-Path (Split-Path -Parent $root) 'piston_3cls_YOLO.zip'
$utf8 = New-Object Text.UTF8Encoding($false)
$lf   = "`n"

if (-not (Test-Path -LiteralPath (Join-Path $src 'data.yaml'))) { throw "找不到 $src\data.yaml，先跑导出YOLO.ps1" }

# 清空旧打包目录（只允许删桌面下这个固定名）
if (Test-Path -LiteralPath $stage) {
    $full = (Resolve-Path -LiteralPath $stage).Path
    if ((Split-Path -Leaf $full) -ne 'piston_3cls_YOLO') { throw "拒绝删除：$full" }
    Remove-Item -LiteralPath $full -Recurse -Force
}
foreach ($d in 'images\train','images\val','labels\train','labels\val') {
    New-Item -ItemType Directory -Force -Path (Join-Path $stage $d) | Out-Null
}

$classes = @('顶部缺陷（渣孔 砂眼）', '侧面缺陷（缩松 砂眼）', '砂眼特别大')
$map = New-Object System.Collections.Generic.List[string]
$stats = @{}
foreach ($s in 'train','val') { foreach ($c in 0..2) { $stats["$s-$c"] = 0 } }

foreach ($split in 'train','val') {
    foreach ($folder in (Get-ChildItem (Join-Path $src "images\$split") -Directory | Sort-Object Name)) {
        foreach ($img in (Get-ChildItem $folder.FullName -Filter *.JPG -File)) {
            $base = $img.BaseName
            $dstImg = Join-Path $stage "images\$split\$($img.Name)"
            $dstLbl = Join-Path $stage ("labels\{0}\{1}.txt" -f $split, $base)
            $srcLbl = Join-Path $src ("labels\{0}\{1}\{2}.txt" -f $split, $folder.Name, $base)

            try { New-Item -ItemType HardLink -Path $dstImg -Target $img.FullName -ErrorAction Stop | Out-Null }
            catch { Copy-Item -LiteralPath $img.FullName -Destination $dstImg -Force }

            $lines = @(Get-Content -LiteralPath $srcLbl -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Trim() })
            [IO.File]::WriteAllText($dstLbl, $(if ($lines.Count) { ($lines -join $lf) + $lf } else { '' }), $utf8)
            foreach ($l in $lines) { $stats["$split-$([int]($l -split ' ')[0])"]++ }

            $map.Add("$split`t$($img.Name)`t$($folder.Name)")
        }
    }
}

# data.yaml / classes.txt / 清单
$yaml = @('train: images/train','val: images/val',"nc: 3",'names:')
for ($i = 0; $i -lt 3; $i++) { $yaml += "  ${i}: '$($classes[$i])'" }
[IO.File]::WriteAllText((Join-Path $stage 'data.yaml'), ($yaml -join $lf) + $lf, $utf8)
[IO.File]::WriteAllText((Join-Path $stage 'classes.txt'), ($classes -join $lf) + $lf, $utf8)

foreach ($split in 'train','val') {
    $names = Get-ChildItem (Join-Path $stage "images\$split") -Filter *.JPG -File | Sort-Object Name | ForEach-Object { "images/$split/$($_.Name)" }
    [IO.File]::WriteAllText((Join-Path $stage "$split.txt"), (($names -join $lf) + $lf), $utf8)
}
[IO.File]::WriteAllText((Join-Path $stage 'image_source.txt'), ("split`timage`t原文件夹" + $lf + ($map -join $lf) + $lf), $utf8)

$nTrain = (Get-ChildItem (Join-Path $stage 'images\train') -Filter *.JPG -File).Count
$nVal   = (Get-ChildItem (Join-Path $stage 'images\val')   -Filter *.JPG -File).Count
$eTrain = (Get-ChildItem (Join-Path $stage 'labels\train') -Filter *.txt -File | Where-Object { $_.Length -eq 0 }).Count
$eVal   = (Get-ChildItem (Join-Path $stage 'labels\val')   -Filter *.txt -File | Where-Object { $_.Length -eq 0 }).Count
$bTrain = ($stats.GetEnumerator() | Where-Object { $_.Key -like 'train-*' } | Measure-Object Value -Sum).Sum
$bVal   = ($stats.GetEnumerator() | Where-Object { $_.Key -like 'val-*' } | Measure-Object Value -Sum).Sum

# start.sh（LF 换行）
$start = @'
#!/bin/bash
# 一键准备：复制权重、字体，并自检数据集。用法:  bash start.sh
set -u
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
HERE="$(pwd)"
USERDIR="/data/run01/$USER"
PY="$USERDIR/yolo26/miniforge3/bin/python"

echo "=================================================="
echo " 数据集目录: $HERE"
echo "=================================================="

for f in data.yaml classes.txt run_yolo26n.slurm; do
  [ -f "$f" ] || { echo "[X] 缺少 $f，解压可能不完整"; exit 1; }
done
echo "[OK] 配置文件齐全"
echo "     训练图: $(find images/train -type f -name '*.JPG' | wc -l) 张"
echo "     验证图: $(find images/val   -type f -name '*.JPG' | wc -l) 张"
echo "     标签:   train $(find labels/train -type f -name '*.txt' | wc -l) 个 / val $(find labels/val -type f -name '*.txt' | wc -l) 个"

if [ -f uploaded_yolo26n.pt ]; then
  echo "[OK] 权重已就位: uploaded_yolo26n.pt"
elif [ -f "$USERDIR/yolo26n.pt" ]; then
  cp "$USERDIR/yolo26n.pt" ./uploaded_yolo26n.pt
  echo "[OK] 已从 $USERDIR/yolo26n.pt 复制权重"
else
  echo "[X] 找不到 yolo26n.pt，请把权重放到本目录并命名 uploaded_yolo26n.pt"
  exit 1
fi

if [ -f Arial.ttf ]; then
  echo "[OK] Arial.ttf 已存在（训练会输出混淆矩阵等图）"
else
  F=$(find "$USERDIR" -maxdepth 3 -name 'Arial.ttf' 2>/dev/null | head -1)
  if [ -n "${F:-}" ]; then
    cp "$F" ./Arial.ttf
    echo "[OK] 已复制字体: $F"
  else
    echo "[!] 没找到 Arial.ttf —— 训练照跑，只是不画图"
  fi
fi

if [ ! -x "$PY" ]; then
  echo "[X] 找不到 Python: $PY"
  echo "    请确认 conda 环境名，或手动改 run_yolo26n.slurm 第 12 行"
  exit 1
fi

echo
echo "---- 自检数据集（约 15 秒）----"
"$PY" - <<'PYEOF'
import sys
from ultralytics.data.utils import check_det_dataset
try:
    d = check_det_dataset("data.yaml")
except Exception as e:
    print("[X] 数据集检查失败:", e); sys.exit(1)
print("[OK] nc =", d["nc"])
for k, v in d["names"].items():
    print("      %d = %s" % (k, v))
PYEOF
rc=$?
[ $rc -ne 0 ] && { echo "[X] 自检失败，先别提交"; exit 1; }

echo
echo "=================================================="
echo " 全部就绪。提交作业："
echo "     sbatch run_yolo26n.slurm"
echo " 查看状态："
echo "     squeue -u \$USER"
echo "=================================================="
'@
[IO.File]::WriteAllText((Join-Path $stage 'start.sh'), ($start -replace "`r`n", "`n"), $utf8)

$slurm = @'
#!/bin/bash
#SBATCH --job-name=piston3cls26n
#SBATCH --partition=gpu
#SBATCH --gpus=1
#SBATCH --cpus-per-task=6
#SBATCH --time=02:00:00
#SBATCH --output=train_%j.log

# 用法：在本目录执行  sbatch run_yolo26n.slurm
set -euo pipefail
cd "${SLURM_SUBMIT_DIR:?请在数据集目录里用 sbatch 提交}"
TASK_PYTHON="/data/run01/${USER}/yolo26/miniforge3/bin/python"
export OMP_NUM_THREADS=6
export MPLBACKEND=Agg
export YOLO_AUTOINSTALL=false

"$TASK_PYTHON" -u - <<'PY'
import os
from pathlib import Path
import torch
from ultralytics import YOLO
from ultralytics.utils.checks import check_font

root = Path.cwd()
home = Path("/data/run01") / os.environ["USER"]

# 权重：本目录优先，其次家目录
cands = [root / "uploaded_yolo26n.pt", home / "yolo26n.pt"]
weights = next((c for c in cands if c.is_file()), None)
assert weights is not None, f"找不到权重: {[str(c) for c in cands]}"
data = root / "data.yaml"
assert data.is_file(), f"缺少 data.yaml: {data}"
assert torch.cuda.is_available(), "本作业没有分配到 GPU"

print("Job :", os.environ["SLURM_JOB_ID"], flush=True)
print("Node:", os.uname().nodename, flush=True)
print("GPU :", torch.cuda.get_device_name(0), flush=True)
print("Torch:", torch.__version__, flush=True)
print("Weight:", weights, flush=True)

# 字体：只在开机画图时用，找不到就关掉绘图，不让作业挂掉
plots = True
try:
    f = check_font("Arial.ttf")
    if not (f and Path(f).is_file()):
        plots = False
        print("WARN: 没找到 Arial.ttf，本次关闭绘图", flush=True)
except Exception:
    plots = False
    print("WARN: 字体检查异常，本次关闭绘图", flush=True)

model = YOLO(str(weights))
model.train(
    data=str(data), epochs=100, imgsz=1536, batch=8,
    device=0, workers=4, seed=42, cache="ram", amp=True,
    project=str(root / "runs"),
    name=f"piston3cls26n_{os.environ['SLURM_JOB_ID']}",
    plots=plots,
)
print("TRAINING_FINISHED", flush=True)
PY
'@
[IO.File]::WriteAllText((Join-Path $stage 'run_yolo26n.slurm'), ($slurm -replace "`r`n", "`n"), $utf8)

$readme = @'
# 活塞缺陷数据集（YOLO，3 类）— 并行超算云专用

## 三步跑起来

```bash
unzip -q piston_3cls_YOLO.zip
cd piston_3cls_YOLO
bash start.sh                  # 自动补权重/字体，并自检数据集
sbatch run_yolo26n.slurm       # 提交
```

`start.sh` 会做四件事：检查文件齐全 → 复制 `yolo26n.pt` 为 `uploaded_yolo26n.pt`
→ 找 `Arial.ttf`（找不到不影响训练）→ 用 ultralytics 校验 data.yaml。
**它打印出 `[OK] nc = 3` 就说明一切正常。**

## 包内有什么
```
images/train  __TRAIN__ 张      labels/train  __TRAIN__ 个（__ETRAIN__ 个为空 = 负样本）
images/val    __VAL__ 张        labels/val    __VAL__ 个（__EVAL__ 个为空 = 负样本）
data.yaml            不含 path，以本目录为根，放哪都能用
classes.txt          类别名单，顺序 = class id
run_yolo26n.slurm    提交脚本（batch=8 / imgsz=1536 / amp=True / cache=ram）
start.sh             一键准备 + 自检
train.txt / val.txt  图片清单
image_source.txt     每张图来自哪个原始文件夹（核查用）
```

## 类别
| id | 名称 | train 框 | val 框 |
|---|---|---|---|
| 0 | 顶部缺陷（渣孔 砂眼） | __B00__ | __B01__ |
| 1 | 侧面缺陷（缩松 砂眼） | __B10__ | __B11__ |
| 2 | 砂眼特别大 | __B20__ | __B21__ |

## 划分规则
按原始文件夹分组，每组 23 张 → train 18 / val 5；`DB58 水口缩松` 有 46 张 → 36 / 10。
**验证集每组只有 1 张负样本**（`IMG_bXXXX` 那批），其余全部为有框正样本。

## 改参数
只改 `run_yolo26n.slurm` 第 54、55 行：
```
54:     data=str(data), epochs=100, imgsz=1536, batch=8,
55:     device=0, workers=4, seed=42, cache="ram", amp=True,
```
| 参数 | 现在 | 说明 |
|---|---|---|
| imgsz | 1536 | 别低于 1024：缺陷框中位 68×57 px（原图 4032×3024），640 下只剩 11~17 px |
| batch | 8 | 4090 24G 的安全值；OOM 就降 4 |
| epochs | 100 | 想快就 60 |
| amp | True | 混合精度，省一半显存、快一倍；出现 nan 才关 |

第 6 行 `#SBATCH --time=02:00:00` 是最长运行时间，超时会被系统杀掉。

## 对比实验纪律
`batch / imgsz / epochs / seed` **一旦定下就不许变**，只改模型结构，否则涨点说不清是谁的功劳。

## 注意点
1. **imgsz 别低于 1024**：缺陷框中位边长仅 68×57 px（原图 4032x3024）。
2. 训练集 53 张、验证集 15 张空标签是**负样本**，不是漏标，别删。
3. `砂眼特别大` 全库只有 __B20__ + __B21__ = __BS3__ 个框，单次 val 的该类指标噪声极大，看混淆矩阵时注意样本量。
'@
$readme = $readme.Replace('__TRAIN__', "$nTrain").Replace('__VAL__', "$nVal")
$readme = $readme.Replace('__ETRAIN__', "$eTrain").Replace('__EVAL__', "$eVal")
$readme = $readme.Replace('__B00__', "$($stats['train-0'])").Replace('__B01__', "$($stats['val-0'])")
$readme = $readme.Replace('__B10__', "$($stats['train-1'])").Replace('__B11__', "$($stats['val-1'])")
$readme = $readme.Replace('__B20__', "$($stats['train-2'])").Replace('__B21__', "$($stats['val-2'])")
$readme = $readme.Replace('__BS3__', "$($stats['train-2'] + $stats['val-2'])")
[IO.File]::WriteAllText((Join-Path $stage 'README.md'), ($readme -replace "`r`n", "`n"), $utf8)

"打包目录: $stage"
"  images train=$nTrain val=$nVal"
"  labels 空 train=$eTrain val=$eVal"
"  boxes  train=$bTrain val=$bVal"
"  文件总数: $((Get-ChildItem $stage -Recurse -File | Measure-Object).Count)"