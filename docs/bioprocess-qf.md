# 在 QingFeng 中复现生物过程阶段依赖 DoDE 案例

本文记录在 QingFeng 中复现 CHO 补料分批生物过程阶段依赖实验设计（DoDE，S. Kienzle et al., *Biotechnology Progress*, 2026, DOI: 10.1002/btpr.88508）的设计原理、纯 UI 逐步操作流程及数值核对结果。完整脚本与指标说明另见 [examples/README.md](../examples/README.md)。

## 1. 该案例采用什么实验设计？

本案例**不是全因子设计**（8 个三水平因子做全因子需要 $3^8 = 6561$ 次实验），而是**带区组的 I-最优响应曲面定制设计 + 序贯扩充设计（Blocked I-Optimal RSM + Augment Design）**，论文称之为动态/阶段依赖实验设计（DoDE）：

- **8 个连续因子（均编码在 `[-1, +1]`）**：把培养过程拆分为 3 个阶段，温度拆为 `T1, T2, T3`，溶氧拆为 `DO1, DO2, DO3`，再加接种细胞密度 `SCD` 与补料速率 `Feed`。
- **1 个固定区组 `Block` + 独立验证集**（共 78 行）：
  - `Block 0`：3 次历史基准批
  - `Block 1`：初始 I-最优设计 48 批
  - `Block 2`：序贯扩充 I-最优设计 23 批（建模集共 **74 行**）
  - `Validation`：4 次独立验证实验（2 批阶段依赖 + 2 批静态）
- **底层模型结构**：完整二阶响应曲面（RSM：1 个截距 + 8 个主效应 + 28 个两因子交互 + 8 个二次项 = 45 项）+ 2 个固定区组自由度 = **47 个参数**（残差自由度 $74 - 47 = 27$）。

## 2. 纯 UI 从零操作全流程（不依赖内置脚本）

### A. 从零生成 8 因子阶段依赖 RSM 实验表

1. **创建初始定制设计**：菜单 **实验设计 → 定制设计（`DOE → Custom Design`）**
   - 添加 8 个连续因子：`T1, T2, T3, DO1, DO2, DO3, SCD, Feed`，下限与上限设为 `-1` 和 `+1`；
   - 如需一次性含区组，添加一个固定区组因子 `Block`；
   - 在模型区点击 **RSM（响应曲面）**，自动加入全部主效应、两因子交互与二次项；
   - 优化准则选 **I-Optimal（I-最优）**（最小化设计空间内的平均预测方差，适合响应面优化），设置运行次数（如 48 次）并生成实验表。
2. **序贯扩充设计（复现 Block 2）**：菜单 **实验设计 → 扩充设计（`DOE → Augment Design`）**
   - 在已有初始实验表（历史批 + Block 1）上启动扩充设计；
   - 勾选将新增运行归入新区组（`Group new runs into separate block`），选择 **Augment（I-最优扩充）** 追加 23 次运行，完成实验后填入各实测响应值（`Viability, Titer, LMW, HMW, APG, BPG, Oligo, Lactate`）。

### B. 基于数据表逐步完成分析、建模与优化

通过 **文件 → 打开** 或 **帮助 → 样本数据文件夹** 打开 [bioprocess-timing.qf](../examples/bioprocess-timing.qf)（或自行构建的数据表），可完全通过 UI 菜单逐步完成全部分析：

1. **划分建模集 / 排除验证集与异常点**
   - 菜单 **行 → 数据过滤器（`Rows → Data Filter`）**，按 `Type` 仅保留 `Model building`（排除 4 行 `Validation`），勾选 **Exclude（排除）**；
   - 若复现去异常值模型（Table S4），同时排除 3 个乳酸异常行（`#1, #17, #30`，表中已以红星 `*` 标出）。

2. **评价实验设计质量（Table S1 / S2）**
   - 在排除 4 行 `Validation` 后，选择菜单 **实验设计 → 设计诊断 → 评估设计（`DOE → Design Diagnostics → Evaluate Design`）**：
     1. 勾选 **T1、T2、T3、DO1、DO2、DO3、SCD、Feed** 共 8 个连续因子；
     2. 点击“选中因子范围设为 −1 至 +1”（不要勾选 `Culture Day`、`SCD_actual`、响应或预测列）；
     3. **固定区组**选 `Block`（固定主效应，不与因子自动交互）；
     4. **模型**选“完整二阶响应面”；
     5. **功效输入**选“效应大小”填 **3**，预期 RMSE 填 **1**，显著性水平填 **0.05**，FDS 抽样点数用 **4096**、种子用 **321**，点击“评估设计”。

3. **配置各响应优化目标（可选）**
   - 选中响应列 → 菜单 **列 → 列信息…（`Cols → Column Info...`）** → 配置 **Response Limits（响应限）**：
     - `Viability`、`Titer`：`Maximize`
     - `LMW`、`HMW`、`APG`、`BPG`：`Minimize`
     - `Oligo`：`Match Target`

4. **多响应建模与逐步精简（Table S3 / S4）**
   - 菜单 **分析 → 拟合模型（`Analyze → Fit Model`）**：
     - 在 `Y` 中一次选入全部 7 个响应（`Viability, Titer, LMW, HMW, APG, BPG, Oligo`），QingFeng 会自动以 **Fit Group** 联动呈现；
     - 在模型效应区选中 8 个因子 → 点 **Macros → Response Surface** 生成全部二阶项，再将 `Block` 作为主效应加入；
     - 点击 **Run（运行）**。
   - 在报告的 **`Effect Summary`（效应汇总）** 面板中，依次选中最不显著（p 值最大）且不破坏层级遗传的项点击 **`Remove`** 完成模型精简（也可在 `Fit Model` 对话框中切换为 `Stepwise` 逐步回归），并在可缩放残差/杠杆诊断图中核对红星 `*` 离群点。

5. **预测刻画器、变量重要性、边际模型图、阶段锁定对比与独立验证（Table S7–S9）**
   - 在 `Fit Group` 报告顶部工具栏中：
     - 点击 **`Prediction Profiler`（预测刻画器）** 与 **`Maximize Desirability`（最大化意愿）**；
     - 点击刻画器标题旁的 **红色小三角 🔻** → 勾选 **`Variable Importance → Independent Uniform Inputs`**，展开 **Variable Importance 汇总表**（支持重排与着色）和 **Marginal Model Plots（边际模型图）**；
     - 点击 **`Contour Profiler`（等高线刻画器）** 查看二维可行域与等高线叠加；
     - 点击 **`Optimization`** → **`Auto-Detect Phases`**（自动识别 `T1/T2/T3`、`DO1/DO2/DO3` 阶段组）→ **`Compare Locked vs Free`**，直接对比“静态工艺（锁定各阶段相等）”与“阶段依赖动态工艺”的最优期望度与滴度；
     - 点击 **`Validation Comparison`**，用拟合模型预测被排除的 4 行 `Validation` 数据并核对 95% CI / PI 与 `Δ(PD - Static)` 差值区间。
   - 若需独立调用 **公式刻画器**：在 `Fit Model` 报告中点击 **Save Columns → Prediction Formula / Mean Confidence Limit Formula** 将预测公式与 95% 置信带公式存回数据表，再打开 **图形 → 刻画器（`Graph → Profiler`）** 选入相应公式列即可。

## 3. 设计评估核对基准（Table S1 / S2）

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

## 4. 一键脚本快捷对照（内置于示例数据表）

[bioprocess-timing.qf](../examples/bioprocess-timing.qf) 已预置 8 个快捷脚本，可与上面的纯 UI 操作结果逐项对照：

- **建模与验证筛选**：`Data Filter:  - Validation`（保留 74 行）与 `Data Filter:  -1, -17, -30 (Outliers) , -Validation`（同时排除 3 个异常点）；
- **Table S3（含异常值 + `Log[Lactate]`）**：运行 `Data Filter:  - Validation` → `Fit Group: WITH outliers`；
- **Table S4（去异常值 7 响应模型）**：运行 `Data Filter:  -1, -17, -30 (Outliers) , -Validation` → `Fit Group: WITHOUT outliers`；
- **Table S7 / S8（阶段依赖与静态公式刻画器）**：运行 `Profiler: Phase_dependent`、`Profiler: Phase_dependent, APG + Titer`、`Profiler: Static`、`Profiler: Static, APG + Titer`。
