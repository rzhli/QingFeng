# 在 QingFeng 中复现生物过程阶段依赖 DoDE 案例

本文记录在 QingFeng 中复现 CHO 补料分批生物过程阶段依赖实验设计（DoDE，S. Kienzle et al., *Biotechnology Progress*, 2026, DOI: 10.1002/btpr.88508）的全流程操作与核对结果。完整脚本与指标说明另见 [examples/README.md](../examples/README.md)。

## 直接打开示例数据表

启动 QingFeng 后，通过 **文件 → 打开** 或 **帮助 → 样本数据文件夹** 打开 [bioprocess-timing.qf](../examples/bioprocess-timing.qf)（含 78 行、99 列、完整列属性、缓存公式与 8 个可一键运行的内置脚本）。

## 1. 建模与验证划分

打开 [bioprocess-timing.qf](../examples/bioprocess-timing.qf) 后，默认全部 78 行处于激活状态，且 3 个乳酸积累异常反应器（`#1, #17, #30`）已标红星 `*`：

- 点击左侧脚本 **`Data Filter:  - Validation`**，可排除 4 行 `Validation`（剩余 `n = 74` 建模行，对应论文 Table S3）；
- 点击左侧脚本 **`Data Filter:  -1, -17, -30 (Outliers) , -Validation`**，可排除 4 行 `Validation` 与 3 个异常点（剩余 `n = 71 / 68`，对应论文 Table S4）。

## 2. 评价已有设计（Table S1 / S2）

先运行 **`Data Filter:  - Validation`**，再选择 **实验设计 → 设计诊断 → 评估设计…**。窗口读取当前数据表并按实际排除状态计算：

1. 勾选 **T1、T2、T3、DO1、DO2、DO3、SCD、Feed**，共 8 个连续因子。
2. 点击“选中因子范围设为 −1 至 +1”，明确本例的编码区域。不要勾选 Culture Day、SCD_actual、响应或预测列。
3. **固定区组**选 `Block`（固定主效应，不与因子自动交互）。
4. **模型**选“完整二阶响应面”（主效应及所有跨阶段两因子交互、平方项）。
5. **功效输入**选“效应大小”，填 **3**；预期 RMSE 填 **1**，显著性水平填 **0.05**；FDS 抽样点数用 **4096**、种子用 **321**，点击“评估设计”。

| 核对项 | QingFeng 应得到的值 | 对照 |
|---|---:|---|
| 总行数 / 排除 / 实际使用 | 78 / 4 / 74 | 建模集划分 |
| 参数数 / 模型秩 | 47 / 47 | 45 个二阶参数＋2 个区组系数 |
| 残差自由度 | 27 | 74−47 |
| 杠杆值之和 | 47 | S1 |
| T1 相对标准误 | 0.176943 | S2 0.177 |
| SCD 相对标准误 / VIF | 0.409282 / 3.224028 | S2 0.409 / 3.224 |
| SCD 功效 | 0.942000 | S2 0.942 |
| Feed 功效 | 约 0.958 | S2 0.958 |
| 区组平均预测的平均相对方差 | 0.738172 | QingFeng 对当前模型及连续均匀区域的精确积分值 |

74 个杠杆值全部匹配 S1 的三位小数；S2 中 44 个实验因子项的标准误、VIF、Ri²、功效及两个区组系数标准误均匹配印刷精度。

## 3. 多响应拟合、逐步回归、刻画器与独立验证（Table S3–S9）

- **Table S3（含异常值 + `Log[Lactate]`）**：运行 `Data Filter:  - Validation` → `Fit Group: WITH outliers`。
- **Table S4（去异常值 7 响应模型）**：运行 `Data Filter:  -1, -17, -30 (Outliers) , -Validation` → `Fit Group: WITHOUT outliers`，可直接在 `Effect Summary` 中进行 `Remove / Exclude / Add` 交互编辑，并在可拖动缩放的矢量诊断图中核对异常值红星 `*`。
- **Table S7 / S8（阶段依赖与静态刻画器、变量重要性与边际模型图）**：运行 `Profiler: Phase_dependent`、`Profiler: Phase_dependent, APG + Titer`、`Profiler: Static`、`Profiler: Static, APG + Titer`，查看 95% 置信带、非对称平滑意愿函数、独立均匀输入变量重要性（含红三角重排/着色菜单）、边际模型图及 Optimization 控制面板。
- **Table S9（独立验证集对照与阶段锁定对比）**：在 Fit Group 报告工具栏点击 **`Optimization`** → `Auto-Detect Phases` → `Compare Locked vs Free`，以及 **`Validation Comparison`** 核对 4 组独立验证运行（2 组阶段依赖 + 2 组静态）的 95% CI / PI 与 `Δ(PD - Static)` 差值区间。
