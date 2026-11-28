# 活塞表面缺陷检测（YOLO26n）

用 YOLO26n 做活塞表面缺陷的目标检测。仓库里放的是**代码、数据配置和训练记录**，不含数据集和模型权重。

当前版本：**v3（3 类 / 368 张 / 289-81 划分）**，mAP50 0.935、mAP50-95 0.534。

---

## 目录结构

```
yolo-learning/
├── data.yaml            数据集配置（路径 + 3 个类名）
├── classes.txt          类别名清单
├── requirements.txt     环境版本（ultralytics 8.4.0）
├── 缺陷说明.md           训练了哪些缺陷、数据情况、结果与局限
├── 实验记录.md           四轮实验台账：改了什么、结果、作业号、权重在哪
├── models/
│   └── yolo26.yaml       本次训练用的结构（官方原文，scale n）
├── 导出YOLO.ps1         LabelMe 标注 → YOLO 格式，并按组划分 train/val
├── 打包超算.ps1         打包成可上传超算的 zip
└── docs/
    ├── args.yaml        本次训练的参数快照
    ├── results.csv      100 轮训练曲线原始数据
    ├── train.txt        训练集逐图清单（288 行）
    ├── val.txt          验证集逐图清单（80 行）
    └── 导出报告.txt      数据集统计
```

---

## 快速开始

### 1. 准备数据

把标注好的图片和 LabelMe 的 `.json` 放在同一个目录，然后执行：

```powershell
powershell -ExecutionPolicy Bypass -File 导出YOLO.ps1
```

会生成 `yolo_3cls/`，里面是 YOLO 格式的 `images/`、`labels/`、`data.yaml`、`train.txt`、`val.txt`。

划分种子首次生成后写在 `.yolo_split_seed.txt`，删掉它可以换一套划分。

### 2. 装环境

```bash
pip install -r requirements.txt
```

锁定 `ultralytics==8.4.0`（集群训练用的版本）。本地用 8.4.142 重测，同一份权重 mAP50 会差 1~2 个点，对比实验时别混用。

### 3. 训练

```bash
yolo detect train model=yolo26n.pt data=data.yaml epochs=100 imgsz=1536 batch=8 device=0
```

**关于 `yolo26n.pt`**：它是预训练权重文件（约 6 MB），不是本仓库的代码。第一次运行上面这条命令时，ultralytics 会自动按模型名下载；也可以从官方 release 手动下载后放到当前目录。仓库不提交它——二进制资产，且公开可获取。

> `optimizer=auto` 会自动切到 AdamW + lr=0.001，并**忽略 `lr0`**。要调学习率，先把 `optimizer` 显式设成 `SGD`。

**结构文件**：`models/yolo26.yaml` 是 ultralytics 8.4.0 的官方原文，也是本次用的结构（scale n）。**不要改它**——要改结构，复制一份改名（如 `yolo26-cbam.yaml`），再在 `实验记录.md` 里加一行。

### 4. 评估

```bash
yolo detect val model=runs/detect/train/weights/best.pt data=data.yaml imgsz=1536
```

`docs/train.txt` 和 `docs/val.txt` 是划分的逐图清单，核对划分是否一致时看这两个文件，不用重跑导出脚本。

### 5. 看结果

`docs/results.csv` 是 100 轮的原始曲线，可以直接画：

```python
import pandas as pd
df = pd.read_csv("docs/results.csv")
df.plot(x="epoch", y=["metrics/mAP50(B)", "metrics/mAP50-95(B)"])
```

---

## 结果

| 指标 | 数值 | 轮次 |
|---|---|---|
| mAP50 | 0.935 | 69 |
| mAP50-95 | 0.534 | 72 |
| Recall | 0.951 | 峰值 |

四轮对比：

| 版本 | 改动 | mAP50 | mAP50-95 |
|---|---|---|---|
| v0 | 4 类基线 | 0.696 | 0.253 |
| v1 | 按成像域合并为 2 类 | 0.690 | 0.217 |
| v2 | 2 类 + imgsz 2048 | 0.574 | 0.182 |
| **v3** | **按方位重分 3 类 + 重划分** | **0.935** | **0.534** |

结论：改类别能提召回（+10 点），改分辨率无效，**重做数据划分收益最大**。

---

## 已知局限

- 只有 16 个活塞，验证集零件几乎都在训练集出现过 → 0.935 不代表新零件泛化能力
- 连拍近重复图未完全剔除，指标偏乐观
- 「砂眼特别大」仅 16 个框，该类指标波动大
- 本版把「缩松」与「砂眼」合并为一类，产线若要区分则需重新设计

详见 [缺陷说明.md](缺陷说明.md)。

---

## 不包含什么

- 数据集图片与标注（体积大，可重新导出）
- 模型权重 `best.pt` / `last.pt`（训练产物，可重新训练）
- 训练输出 `runs/`（日志与曲线图）

这些都在 `.gitignore` 里，不会进版本库。