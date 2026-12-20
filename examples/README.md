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

