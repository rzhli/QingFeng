# QingFeng Sample Data Library / 示例数据目录

This directory contains self-contained `.qf` (Arrow IPC) example data tables with embedded column properties (`Units`, `Coding`, `DesignRole`, `ResponseLimits`, `Notes`), table variables (`Design`, `Source`, `Notes`), and reproducible analysis scripts — modeled after classical statistical workbench sample libraries.

本目录存放 QingFeng 自包含 `.qf` 示例数据表，完整保留列属性（单位、编码、设计角色、响应限、列备注）、表变量（设计说明、文献来源、示例说明）以及可一键复现的内置脚本。

---

## 1. `depth-filtration.qf` — Dual-Stage Depth Filtration Characterization (QbD DoE)

- **Source / 文献来源**: Y. Pan et al., *"Application of the design of experiment to characterize depth filtration for clarification of bispecific antibody"*, *Chemical Engineering Research and Design* **218** (2025) 281–288, Table 10.
- **Design / 实验设计**: 2 × 2 × 3 Full Factorial Design + 6 Center Points = **18 runs** (`Feed Flux` × `Primary Depth Filter` × `Secondary Depth Filter`).
- **Domain / 应用背景**: Quality by Design (QbD) process characterization and Design Space establishment for CHO cell-culture harvest clarification using dual-stage depth filtration.

### Factors & Discrete-to-Continuous Encoding / 因子与离散—连续变量说明

| Column / 列名 | Type / 建模类型 | Levels / 取值 | Notes / 说明 |
|---|---|---|---|
| `Pattern` | Nominal | `-12`, `+23`, `+20`, ... | 全因子编码模式 |
| `Primary Depth Filter` | **Nominal (Discrete)** | `4070PC`, `S870PC` | 一级深层滤芯型号（2 水平离散变量） |
| `Secondary Depth Filter` | **Nominal (Discrete)** | `H0HP`, `H2HP`, `H4HP` | 二级深层滤芯型号（3 水平离散变量） |
| `Feed Flux` | Continuous | `100`, `150`, `200` LMH | 进料通量（2 水平连续 + 150 LMH 中心点） |
| `Primary filter pore size` | Continuous | `40`, `1` μm | 一级滤芯标称孔径（`4070PC = 40`, `S870PC = 1`） |
| `Primary filter charge` | Continuous | `1`, `1.67` | 一级滤芯比例表面电荷（与一级孔径共线） |
| `Secondary filter pore size` | Continuous | `4`, `2`, `1` μm | 二级滤芯标称孔径（`H0HP = 4`, `H2HP = 2`, `H4HP = 1`） |
| `Secondary filter charge` | Continuous | `0`, `1`, `1.2` | 二级滤芯比例表面电荷（`H0HP = 0`, `H2HP = 1`, `H4HP = 1.2`） |

> **Why is `Secondary filter pore size` set to `Continuous` when there are 3 discrete filter grades?**  
> **为什么二级滤芯物理上是 3 种离散滤芯，表中的 `Secondary filter pore size` 却设为 `Continuous`（连续）？**
>
> In Table 10 of Y. Pan et al. (2025), the authors deliberately mapped the 3 discrete secondary filter grades (`H0HP`, `H2HP`, `H4HP`) and 2 primary grades (`4070PC`, `S870PC`) onto their proportional physical parameters (nominal pore size and surface charge) as **Continuous** variables. Doing so enables fitting linear + interaction response surfaces (`Fit Model`), displaying continuous slopes and 95% confidence bands in the **Prediction Profiler (Fig. 3)**, and plotting the continuous 2D **Contour Profiler Design Space (`Feed Flux` × `Secondary filter pore size`, Fig. 4)**.
>
> 本示例同时保留了离散分类列（`Primary Depth Filter`、`Secondary Depth Filter`）与文献 Table 10 的连续物性列，并在内置脚本中额外提供了 **`Model (Discrete Filter Types)`** 以便对比纯离散因子拟合与连续物性响应面拟合的差异。

### Responses & Acceptance Criteria / 响应与设计空间指标

| Column / 列名 | Units / 单位 | Goal / 目标 | Design Space Limit / 接受限 | Category / 类型 |
|---|---|---|---|---|
| `Primary filter Δ pressure` | bar | Minimize | ≤ 0.8 | Type-I (Design Space) |
| `Secondary filter Δ pressure` | bar | Minimize | ≤ 1.0 | Type-I (Design Space) |
| `Capacity` | L/m² | Maximize | ≥ 150 | Type-I (Design Space) |
| `HCPs Reduction` | % | Maximize | ≥ 50 | Type-I (Design Space) |
| `Time` | min | Minimize | ≤ 120 | Type-I (Design Space) |
| `HMW` | % | Minimize | — | Product Quality Attribute |
| `Monomer` | % | Maximize | — | Product Quality Attribute |
| `Yield` | % | Maximize | ≥ 85 | Recovery Target |

### Guided Walkthrough / 推荐操作步骤

1. **Open Sample / 打开示例**: Open `examples/depth-filtration.qf` from **Home → Sample Data** or **File → Open**. Check the top-left table panel for `Design`, `Source`, and collapsible `Notes`.
2. **Interactive Header Graphs & `Σ` Brushing / 列分布与 `Σ` 联动统计**: Click the **Header Graphs** and **`Σ`** corner icons on the data grid; click any histogram bar (e.g., `Primary filter pore size = 40` or `1`) to highlight those runs across all columns and automatically recompute `N / Mean / Std / Med` for the selected subset.
3. **Fit Group Report / 多响应拟合报告**: Under **Scripts → Models**, click **`Model (Design Space - 5 Type-I Responses)`** to reproduce the paper's 5-response Standard Least Squares Fit Group (or **`Model (All 8 Responses)`** / **`Model (Discrete Filter Types)`**).
4. **Effect Summary & Inline Model Editing / 效应汇总与内联编辑**: Inspect `LogWorth` / `FDR LogWorth`, click **`Add`** to append columns or **`Edit`** to adjust interaction/polynomial/transform terms inline.
5. **Prediction Profiler & Desirability / 预测刻画器与意愿优化**: Open **Prediction Profiler** to drag red crosshairs dynamically, inspect the rightmost **Desirability** curve column and bottom **Overall Desirability** row, or run **Optimization → Maximize Desirability**.
6. **Contour Profiler & 3D Response Surfaces / 等高线设计空间与 3D 曲面**: Open **Contour Profiler** (auto-populated with all 5 Type-I acceptance limits), select `Feed Flux` (X) and `Secondary filter pore size` (Y) to view the white feasible **Design Space**, current setting `★`, and independently rotatable **3D Response Surface Plots**.
7. **Save Report / 保存报告**: Click **`Save Report...`** in the Report toolbar to export a self-contained HTML report with all tables and plots embedded.

---

## 2. `bioprocess-timing.qf` — Multivariate Phase-Dependent Optimization of Bioprocesses (DoDE)

- **Source / 文献来源**: S. Kienzle, L. Junghans, A. Wittmann, S. Wieschalka, R. Takors, N. E. Radde, B. Presser, V. Nold (2026), *"Multivariate phase-dependent optimization of bioprocesses boosts performance and quality — Why timing (of exposure) matters"*, *Biotechnology Progress* (`DOI: 10.1002/btpr.88508`).
- **Design / 实验设计**: 3-phase Design of Dynamic Experiments (DoDE / iDOE) across 78 CHO-K1 fed-batch bioreactors (**74 modeling runs** across Blocks 0, 1, 2 + **4 experimental validation runs**; all 78 runs are active on open with lactate-accumulating outliers `#1, #17, #30` marked in red `*`, matching the source dataset, and embedded Data Filter scripts switch cleanly to `n = 74` or Table S4's `n = 71 / 68` scope).
- **Domain / 应用背景**: Time-resolved optimization of temperature (`T1`, `T2`, `T3`) and dissolved oxygen (`DO1`, `DO2`, `DO3`) across Exponential Growth (Phase 1), Transition (Phase 2), and Production (Phase 3), jointly with Seeding Cell Density (`SCD`) and Feed rate (`Feed`), across 7 critical performance & product quality responses (`Viability`, `Titer`, `APG`, `BPG`, `LMW`, `HMW`, `Oligo`) plus `Log[Lactate]`.

### Embedded Benchmarks & Reproduced Paper Tables / 复现论文核心表格与指标

| Paper Reference / 论文表格 | QingFeng Script / 内置脚本 | Verified Parity / 复现核对结果 |
|---|---|---|
| **Table S3** (`WITH outliers`, `n = 74 / 71`) | `Data Filter:  - Validation` → `Fit Group: WITH outliers` | `Log[Lactate]` `R² = 0.910`, `RMSE = 0.515`, `PRESS RMSE = 0.556`; all 8 models match Table S3 to 2–4 decimal places |
| **Table S4** (`WITHOUT outliers`, `n = 71 / 68`) | `Data Filter:  -1, -17, -30 (Outliers) , -Validation` → `Fit Group: WITHOUT outliers` | `Titer` `R² = 0.984`, `RMSE = 187.73`, `PRESS = 243.33`; `APG` `R² = 0.969`, `RMSE = 0.762`; `Viability` `R² = 0.948`, `RMSE = 2.337`; all 7 responses match Table S4 identically |
| **Table S7** (Non-symmetric Desirability) | Embedded `ResponseLimits` on all 7 response columns & `Profiler: Phase_dependent` | Exact non-symmetric control heights (`Viability` Mid `d = 0.95`, `LMW` Mid `d = 0.10`, `APG` Mid `d = 0.20`, `Titer` Importance = `7`) |
| **Table S8** (Phase-Dependent Variable Importance) | `Profiler: Phase_dependent` (or **Prediction Profiler** → **Variable Importance**) | Independent Uniform Inputs Main / Total effects: `T1` dominates `Titer` while `T3` dominates `APG` & `BPG` |
| **Fig. 3 & Table S6 / S9** (Decoupling, Phase-Locked Opt & Validation) | `Profiler: Phase_dependent, APG + Titer`, `Profiler: Static`, `Profiler: Static, APG + Titer`, **Optimization → Equality / Phase-Lock Groups** (`T1 = T2 = T3`, `DO1 = DO2 = DO3`), & **Validation Comparison** | Shifting from high `T1 = +1` to low `T2/T3 = -1` outperforms static phase-locked optimum on the same model; 4 excluded validation runs (`Bio 76–79`) verify Actual vs Predicted, 95% CI/PI & residuals |

### Guided Walkthrough / 推荐操作步骤

1. **Open Example / 打开示例**: Open `examples/bioprocess-timing.qf` (all 78 rows are active on open, with the 3 lactate-accumulating outliers `#1, #17, #30` marked in red `*`; click **`Data Filter:  -1, -17, -30 (Outliers) , -Validation`** to switch to Table S4's `n = 71` modeling scope). Expand `▸ Notes` in the left panel for full context.
2. **Stepwise Model Selection (Pruned Forward + AICc + Strong Heredity) / 逐步回归建模**: Open **Analyze → Fit Model**, choose **Stepwise** (`Direction = Pruned Forward`, `Stopping Rule = Minimum AICc`, `Heredity Rule = Strong Heredity`), select `Titer` as Y and candidate RSM terms, run, and click **`Make Model (Standard Least Squares)`** to jump directly to the full SLS report.
3. **Reproduce Table S4 / 复现 Table S4**: Under **Scripts → Models**, click **`Fit Group: WITHOUT outliers`** to inspect all 7 response models, `Summary of Fit`, `Press RMSE`, `Parameter Estimates`, and `Effect Tests`.
4. **Assess Variable Importance (Table S8) / 变量重要性评估**: Under **Scripts → Profiler:**, click **`Profiler: Phase_dependent`** (or open **`Prediction Profiler`** from the Fit Group report and check **`Variable Importance`（评估变量重要性）**) to display the Independent Uniform Inputs Main & Total Effect sensitivity table (`T1` drives `Titer`, `T3` drives `APG`/`BPG`, `Feed` drives `HMW`).
5. **Phase-Locked Static vs Phase-Dependent Optimization (Table S7 & Fig. 4) / 阶段锁定静态 vs 动态优化对比**: Click **`Optimization`（优化）** → open **Factors** tab → click **`Auto-Detect Phases`** (`T1 = T2 = T3`, `DO1 = DO2 = DO3`) → click **`Compare Locked vs Free`** to quantify the exact Static vs Phase-Dependent Desirability and Titer/APG gain directly on the same 7-response model.
6. **Independent Validation Set Comparison (Table S9) / 独立验证集对照**: Click **`Validation Comparison`（独立验证集对照）** in the Fit Group report toolbar to compare the 4 excluded Validation runs (2 Phase-Dependent `Bio 76, 77` + 2 Static `Bio 78, 79`) against model predictions, 95% CI, 95% PI, residuals, RMSEP, and coverage.
7. **Reproduce Table S3 (WITH Outliers + `Log[Lactate]`)**: Click **`Data Filter:  - Validation`**, then run **`Fit Group: WITH outliers`** to observe how early-phase conditions (`T1`, `DO1`) dictate lactate accumulation and why removing bioreactors `#1, #17, #30` improves Viability `R²` from `0.766` to `0.948`.
8. **Compare Against Static Reference Profiler (Table S6 & Fig. 3) / 与静态参考刻画器对比**: Restore **`Data Filter:  -1, -17, -30 (Outliers) , -Validation`** and run **`Profiler: Static`** or **`Profiler: Static, APG + Titer`** (alongside **`Profiler: Phase_dependent, APG + Titer`**) to compare Static vs Phase-Dependent Profiler optima and Variable Importance.


---

## 3. `lnp-formulation-bo.qf` — Lipid Nanoparticle (LNP) Mixture Bayesian Optimization

- **Design / 实验设计**: 4-run D-Optimal starting design combining **4 bounded mixture components** (`PE Glylated Lipid ∈ [0.01, 0.05]`, `Helper Lipid / Ionizable Lipid / Structural Lipid ∈ [0.10, 0.60]`, $\sum x_i = 1.0$), **1 categorical factor** (`Ionizable Lipid Type ∈ {H101, H102, H103}`), and **2 continuous process factors** (`Lipid Nitrogen / Nucleic Phosphate Ratio ∈ [6, 14]`, `Total Flow Rate ∈ [1, 6]`).
- **Responses / 响应目标**:
  - `Potency`: **Match Target** (`92.5 / 95.0 / 97.5`, importance `0.5`)
  - `Particle Size`: **Match Target** (`100 / 110 / 120`, importance `0.5`)

### Guided Walkthrough / 推荐操作步骤

1. Open `examples/lnp-formulation-bo.qf` from **Home → Sample Data** or **File → Open**.
2. Click the embedded **`Bayes Opt Start Up Script for Next Batch`** script (or open **Analyze → Predictive Modeling → Bayesian Optimization** manually).
3. Inspect the **Batch Selection** tab: QingFeng automatically detects the mixture constraint (`PE Glylated Lipid + Helper Lipid + Ionizable Lipid + Structural Lipid = 1.0`), generates 5,000 feasible candidate formulations via the Hit-and-Run sampler, fits heterogeneous Matérn 5/2 + Equal-Correlations Gaussian Process surrogates, and selects a 4-run **Space Filling (MaxPro)** batch respecting all mixture bounds and sum = 1.0.
4. Click **`Append Batch to Table`** (with `Save Startup Script` checked) to append Iteration 1 runs directly to the table; after entering measured responses, re-run **`Bayes Opt Start Up Script for Next Batch`** to progress seamlessly through `Space Filling → Refine Model → Confirm & Challenge`.

---

## 4. `polymer-formulation-bo.qf` & `polymer-formulation-candidates.qf` — Multi-Mixture Cardinality-Constrained Polymer Bayesian Optimization

- **Source / 文献背景**: Multi-task polyester property benchmark adapted from O. Queen et al., *"Polymer graph neural networks for multitask property learning"*, *npj Computational Materials* **9**:90 (2023), `DOI: 10.1038/s41524-023-01034-3`.
- **Design / 实验设计**: 45 historical polymer runs over **14 heterogeneous factors**:
  - **Categorical**: `Reactor` (`Kettle`, `Rig`)
  - **Continuous**: `AN ∈ [0.5, 15.0]`, `OHN ∈ [1.3, 62.0]`
  - **Acid Mixture Group (Cardinality 1–2 of 5)**: `%SA + %ADP + %1,4-CHDA + %IPA + %TPA = 100%`
  - **Glycol Mixture Group (Cardinality 1–3 of 6)**: `%NPG + %1,4-CHDM + %1,3-CHDM + %TMCD + %TMP + %MPD = 100%`
- **Responses / 响应目标**: `IV` (Match Target `0.40`), `Tg` (Maximize `> 120`), `Mn (PS)` (Maximize `> 25,000`), `Mw (PS)` (Maximize `> 250,000`).

### Guided Walkthrough / 推荐操作步骤

1. Open `examples/polymer-formulation-bo.qf` and click **`Bayes Opt Start Up Script for Next Batch`** — QingFeng automatically loads the sibling 5,000-point feasible candidate set (`examples/polymer-formulation-candidates.qf`), fits 4 heterogeneous GP models (all LOO $R^2 > 0.60$), enters **`Phase: Refine Model`**, and proposes a 2-run batch (`Max Expected Improvement` + `Max Bayesian Desirability Std Dev`).
2. Explore the **Bayesian Optimization Batch Customizer**: switch between all 6 acquisition criteria (`Expected Improvement`, `Bayesian Desirability`, `Bayesian Desirability Std Dev`, `Upper Confidence Bound`, `Multimodel Prediction Variance`, `MaxPro Space Filling`), click candidate points on the interactive tradeoff scatter plot to add them to the batch, or open **Generate Constrained (Hit-and-Run)...** to synthesize a fresh linearly & cardinality constrained candidate set.
3. Switch to **Current Model** to inspect the optimization progress curve, replicate variability warnings, diagnostics table, and interactive GP **Prediction Profiler** (with 95% confidence bands and `Maximize Desirability`), and switch to individual **Response** tabs to inspect LOO Actual vs Predicted plots and factor sensitivities.

---

## 5. Pharmaceutical Sciences / 药学统计教学

In **Home → Sample Index**, filter for `pharma-`, double-click a table and expand **Scripts → QingFeng**. The four tables come from `261202 Teaching Statistics in Pharmaceutical Sciences.jrn`. Timestamps refer to *JMP for Teaching Statistics in Pharmaceutical Sciences*.

在 **首页 → 样本索引** 搜索 `pharma-`，双击打开下表，展开 **脚本 → QingFeng**。每张表的 `Video` 表变量提供视频定位和操作提示。数据取自日志中的建表语句，保留原始精度和行序。

| File / 文件 | Rows × columns / 行 × 列 | Video / 视频 | QingFeng 练习与视频对照 |
|---|---:|---|---|
| [pharma-tablet-production.qf](pharma-tablet-production.qf) | 90 × 24 | 06:35、07:38 | 对 `Dissolution` 做 I-MR 控制图和过程能力分析，再按 `Screen Size` 比较。14 条记录低于规格下限 70。原脚本 `Control Chart and Distribution` 用的是无列规格限的 `Disso`，只画单值图。 |
| [pharma-dissolution-doe.qf](pharma-dissolution-doe.qf) | 102 × 12 | 10:45、14:19、16:29 | 分别查看 60、120、240、360 四个时间点的批内分布。前 6 行是参比批 `R01`，设计编号和四个因子留空。其余 16 批各 6 片，视频混合模型的实验单位是批次，不是单片。 |
| [pharma-bioassay.qf](pharma-bioassay.qf) | 64 × 5 | 18:49、21:49 | 按 `Formulation` 查看 `log Conc` 与 `Toxicity` 散点图。视频以 `standard` 为参比，比较三种试验制剂的相对效价。 |
| [pharma-stability.qf](pharma-stability.qf) | 36 × 3 | 23:55、26:48 | 按 `Batch Number` 做稳定性分析，脚本指定下限 95 mg/Kg。视频采用不同截距、共同斜率，单侧 95% 置信下限最早在约 23.48 个月与规格线相交。原表注明月份为假定单位。 |

### 片剂生产：从列属性到控制图

1. 打开 `pharma-tablet-production.qf`，在数据表左侧展开 `Lot Acceptance etc.`，单击 `Dissolution` 右侧的 **✳**。菜单依次是 **规格限（Spec Limits）**、**注释（Notes）**、**强制值（Forced Values）**，由列属性决定。`Disso` 没有规格限，不能与 `Dissolution` 混用。
2. 选择 **规格限**，下限是 `70`，目标、上限的 `.` 表示未设置。左侧可切换属性；**应用**保存并保留窗口，**确定**保存后关闭，**取消**只放弃尚未应用的修改。强制值按行编辑，保存为列属性，不会替换观测值。
3. 选择 **分析 → 质量和过程 → 控制图生成器**，拖入 `Dissolution`。单值图和移动极差图旁会显示控制限汇总、直方图、过程汇总、组内与总体能力指数和不合格率；窄窗口下向下滚动查看。控制限由数据估计，不是规格下限 `70`。两张图可以分别切换连线、点、分区和控制线。
4. 用 **列切换器** 切到 `Disso`，对比无规格限时的图形。预览不发布报告；单击 **完成** 才生成报告。其他带规格上限或下限的连续列也可使用此流程。

**完成后仍能操作控制图**。表和分析参数未变且预览仍有效时，完成会沿用预览结果和当前视图。切换到 **完整报告** 或发布 HTML 时才按需生成静态图。

- 拖动图内区域平移，滚轮或触控板捏合以指针为中心缩放，按住 `Shift` 拖框放大。拖动坐标轴只缩放该轴，拖右下角调整图幅。双击复位坐标轴，**适合窗口** 同时恢复图幅。单值图和移动极差图共用横轴。
- 悬停查看样本值，单击联动标出同一样本。右键 **控制限 → Sigma** 选择移动极差、移动极差中位数或 `Levey Jennings`（整体样本标准差）。**设置控制限** 可调 K 和指定 Sigma；**添加控制限** 可另画一条参考线，不改变统计结果或列规格限。
- 右键 **行** 可定位标记点、复制选中样本。完成后，未按 `By` 分组且未指定阶段的单值主图还可选择对应的数据表行。**行图例** 区分普通点和标记点；**复制图形** 复制当前可见的图形区域。

数据表左侧的眼镜图标表示该列在表格中隐藏，单击可恢复显示。底部 **标签（Tags）** 可一次选中带有同一标签的列。控制图默认沿用各列的 **显示为图形参考线** 设置；可在 **控制限[1] → 规格限** 单独覆盖，右键选 **使用列设置** 恢复，不会改写列属性。

### 用定制设计做溶出度试验

`Dissolution DoE` 是教学数据表名，不是单独的平台。打开 `pharma-dissolution-doe.qf` 后，有两条路径：

- **分析原始观测**：在 **脚本 → QingFeng** 中选择 `Random intercept and joint profiler`、`F2 comparisons and Curve DOE` 或 `Weibull growth and Curve DOE`，无需重新生成试验。
- **修改设计**：在 **脚本 → Design → DOE Dialog** 打开可编辑的定制设计。点 **后退** 可修改因子和响应。重新生成的是新试验表，不会把教学观测复制到新方案，也不保证重现原试验顺序。取样数、参比数和目标意愿值保存在 `.qf` 的设计设置中，不能仅靠复制 DOE 脚本文本恢复。

也可以从 **实验设计 → 定制设计** 开始，手动配置同一类试验：

1. 添加两个**混料**因子 `Polymer A`（0.725–0.875）、`Polymer B`（0.125–0.275），两者之和为 1。添加两个**连续**工艺因子 `Total Polymer`（0.12–0.18）、`Compression Force`（1500–2500）。
2. 添加 `Dissolution 60`、`Dissolution 120`、`Dissolution 240`、`Dissolution 360` 四个响应，选择 **匹配目标**，目标值依次为 21.1、37.6、65.2、77.6。各响应的下限、上限为目标值减、加 10，重要性均为 1。在 **目标值…** 中设置下限、目标和上限的意愿值为 0.0183、1、0.0183；目标值留空时使用上下限的中点。
3. **模型 → 交互作用 → 替换模型：混料 × 工艺** 生成 7 项：2 个混料主效应、4 个混料与工艺的交互项、1 个工艺间交互项，不含截距。选择 D 最优、16 次试验，额外重复试验次数为 0。
4. 生成设计后，在 **输出选项** 中将 **每次试验的取样数** 设为 6、**参比试验数** 设为 1，再点 **制表**。结果为 `(16 + 1) × 6 = 102` 行。`Run ID` 标识试验，`Sample ID` 标识同次试验内的样本。`R01` 留空因子，`A01`–`A16` 各有 6 行。**这 6 行是同批取样，不是 6 次独立试验。** 不需要分组取样的设计保留默认值 1 和 0。

### 从实测数据到分析报告

- **拟合模型**：新表填入实测响应后，运行 `Random Intercept (REML)`，或选择 **分析 → 拟合模型 → 标准最小二乘法**，以四个响应为 Y、`Run ID`（原表为 `Batch`）为随机效应，选中四个因子后使用 **宏 → 混料 × 工艺**。此处支持单随机截距、等组大小、组内恒定的连续或混料因子。因子全空的参比组不参与回归。所有响应都设置了匹配目标和上下限时，可在预测刻画器中查看联合意愿值；局部优化只考虑因子边界及混料和约束。
- **拟合曲线**：在 **分析 → 专业建模 → 拟合曲线** 中按时间顺序放入四个 Y，指定组列 `Run ID` 或 `Batch`，时间点为 `60 120 240 360`。F2 分析以 `R01` 为参比，按整行重抽样计算百分位区间；Weibull 生长曲线拟合各组均值。将四个因子放入 Z 可对 F2 或曲线参数做 Curve DOE 分析，按 AICc 向前选项。只比较曲线时可不填 Z。
- **其他示例**：片剂表的图形生成器散点图支持点选、框选和按 Ctrl 追加选择，对应数据行同步选中。生物测定表以 `log Conc` 为 X、`Toxicity` 为 Y，按 `Formulation` 分组拟合四参数 Logistic，查看平行性、比值等效区间和相对效价。稳定性表在 **退化 → 稳定性检验** 中比较独立直线、平行直线和共同直线，以及单侧置信界与规格限的交点。

原始 JMP 脚本保留供对照，QingFeng 仅支持部分 JSL。`Selected` 和 `Toxicity Predictor` 在日志中只有公式、没有保存值，因此保留公式原文，列隐藏且单元格为缺失值。
