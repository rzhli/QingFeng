<table>
  <tr>
    <td width="116" align="center" valign="middle">
      <img src="desktop/assets/qingfeng-128.png" alt="QingFeng Logo" width="96" />
    </td>
    <td valign="middle">
      <h1>QingFeng · 清风</h1>
      <p><strong>Let patterns emerge.</strong> · <em>清风拂来，洞见自生</em></p>
      <p>An Open-Source Interactive Statistical Discovery &amp; Design of Experiments (DOE) Workbench</p>
    </td>
  </tr>
</table>

[Website](https://jdoe.dpdns.org) · [中文文档](README_CN.md) · [Roadmap](docs/ROADMAP.md) · [License (MIT)](LICENSE)

[![Version](https://img.shields.io/badge/version-0.0.1-blue.svg)](https://jdoe.dpdns.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Julia](https://img.shields.io/badge/Julia-1.11%2B%20(1.13.5)-9558B2.svg)](https://julialang.org/)
[![Rust](https://img.shields.io/badge/Rust-egui%20%2B%20jlrs-DEA584.svg)](https://www.rust-lang.org/)

> **QingFeng (清风)** — *Let patterns emerge.* (`v0.0.1` Early Preview; formerly known as JDoE).  
> Built with a native **Rust / egui** multi-window desktop front end and an embedded **Julia** statistical engine connected in-process via **jlrs**.

---

## Highlights

- **Comprehensive Design of Experiments (DOE)**
  - Custom Design: D- and I-optimal coordinate exchange, constraints, covariates, hard-to-change factors, mixture × process terms, samples per run, reference runs, power, FDS and correlation diagnostics
  - Easy DOE (Guided & Flexible end-to-end DOE workflow), Augment Design, Definitive Screening Design & Fit
  - Classical & Special Purpose: **Full Factorial** (multi-level continuous & categorical, Units, Response Limits), Screening / Fractional Factorial / Plackett-Burman, Response Surface (CCD / Box-Behnken), Mixture, Taguchi Arrays, Choice, MaxDiff, Covering Arrays, Space Filling, Constant Stress ALT, Nonlinear, BIBD, MSA, Group Orthogonal Supersaturated, and 18 Sample Size & Power Explorers
- **102 Analytical & Graphical Platforms**
  - **Control Chart Builder**: drag columns into a live preview, inspect paired Individuals and Moving Range (I-MR) charts, and view process capability alongside the charts when the response has specification limits. The charts stay interactive after **Done**.
  - **Core & Regression**: Distribution (25+ continuous/discrete families, Fit All, GoF), Fit Y by X, Fit Model (Standard Least Squares, Stepwise, MANOVA, Logistic, GLM, Parametric Survival, Proportional Hazards)
  - **Interactive Multi-Response Profilers** inside Fit Least Squares & Standalone Formula Profilers:
    - Compact, corner-resizable **Prediction Profiler** with 95% confidence bands (including `Vec Quadratic` SE formula compilation), draggable factor hairlines, vertical rotated response titles, smooth monotone Hermite & Gaussian **Desirability** curves, **Variable Importance (Independent Uniform Inputs)** via Gauss-Legendre + Halton QMC with red-triangle reorder/colorize menus, **Marginal Model Plots** with real table data & row-state outlier markers, and Remembered Settings
    - Multi-response **Desirability Optimizer** with tabbed **Responses / Factors / Maximization Options** control panel, factor bounds, locks, equality/phase-lock groups, and linear constraints ($\sum a_i X_i \le b$)
    - Live 2D **Contour Profiler** with marching-squares iso-contours, smooth triangle-clipped infeasible shading, clear white **Design Space** window with bounds & current `★` marker, and **independently rotatable 3D Response Surface Plots**
    - Interactive vector diagnostic plots (`Actual by Predicted`, `Effect Leverage`, `Residual` plots) with direct axis drag/stretch, click-to-edit titles, corner drag resizing, and row-state outlier markers; inline **`Remove` / `Exclude` / `Add`** & **`Edit Model`**, Stepwise Pruned Forward + AICc + Strong Heredity, Independent Validation Set Comparison, Save Columns, one-click **`Save Report...`** HTML export, and persistent plot caching
  - **Predictive & Specialized Modeling**: Neural Networks, Partition, Bootstrap Forest, Boosted Tree, KNN, Naive Bayes, SVM, Functional Data Explorer, Gaussian Process, **Bayesian Optimization** (lazy `Turing.jl` MAP/NUTS GP extension + built-in **Bayes Opt Simulator**), Time Series & Forecasting, Structural Equation Models, Multivariate & Clustering, Quality & Control Charts, Reliability & Survival, Consumer Research, and Life Sciences
- **Interactive Multi-Window Data Table & Workspace**
  - Native Apache Arrow IPC (`.qf`) table format with embedded schema, column properties (`Coding`, `DesignRole`, `ResponseLimits`, `Units`, `SpecLimits`, `Formula`, `Notes`), table variables (`Design`, `Source`, `Notes`), grouped scripts, and row states
  - Full **Tables** suite including visual **QingFeng Query Builder** (`SELECT` / `WHERE` / `GROUP BY` / `ORDER BY` / `LIMIT` + SQL preview), **Excel Import Wizard**, **Import Multiple Files**, SQLite / PostgreSQL / ODBC / HDF5 / Parquet connectors
  - Direct OS clipboard copy/paste (`Ctrl+V` / `Ctrl+Shift+V` with column names) and right-click context menus across inputs, interactive **Header Graphs** bar-click row brushing with **automatic `Σ` summary recalculation**, interactive plot tools, self-contained HTML publishing, 12-page Preferences, and worked bioprocess case studies **[`examples/depth-filtration.qf`](examples/README.md)** & **[`examples/bioprocess-timing.qf`](examples/README.md)**
  - Built-in **QingFeng Script** & **Julia Script** editors with live Scripting Index, Code Snippets, Bracket Balance, Block Folding, and Step-by-Step Script Debugger

---

## Try the pharmaceutical examples

In **Home → Sample Index**, filter for `pharma-` and double-click a table. Expand **Scripts → QingFeng** to run the examples, or follow the [walkthrough with video timestamps](examples/README.md#5-pharmaceutical-sciences--药学统计教学).

| Table | What to try |
| --- | --- |
| [Tablet production](examples/pharma-tablet-production.qf) | Click **✳** beside `Dissolution` to inspect the lower specification limit of 70. In **Analyze → Quality and Process → Control Chart Builder**, drag in `Dissolution`. Compare the 14 of 90 observations below specification with the control limits estimated from the data. |
| [Dissolution DOE](examples/pharma-dissolution-doe.qf) | Reopen **Design → DOE Dialog** in **Custom Design** or analyze the recorded responses with a random intercept, F2 similarity or Weibull growth curves. The six tablets in each run are subsamples, not independent runs. |
| [Bioassay](examples/pharma-bioassay.qf) | Fit grouped four-parameter logistic curves and compare relative potency against `standard`. |
| [Stability](examples/pharma-stability.qf) | Compare batch regression models and find where a one-sided confidence bound reaches the specification limit. |

In the control chart, drag to pan, scroll to zoom, **Shift+drag** to zoom into a rectangle, or double-click to reset the axes. Right-click **Limits → Sigma** to switch between Moving Range, Median Moving Range and Levey Jennings. **Done** reuses a valid preview when the data and analysis settings match. Static images are generated on demand for **Full Report** or HTML export.

## Architecture

```mermaid
flowchart TB
    subgraph Desktop["Rust / egui Native Multi-Window Desktop (desktop/)"]
        UI["OS Viewports: Home · Data Table · Reports · Profilers · DOE Builders · Script Editors"]
        Bridge["jlrs local-rt Engine Thread (native zero-JSON FFI)"]
        UI <--> Bridge
    end

    subgraph Root["Root Julia Service Package (src/QingFeng.jl)"]
        Dispatch["desktop_dispatch() — Table-Driven Operation Router"]
        Services["Session · Table/Row/Col Services · Fit Model · DOE · Workspace"]
        LazyExt["On-Demand Extensions: QFGraphExt · QFExcelExt · QFStatsTuringExt"]
        Dispatch --> Services
        Services -. lazy require .-> LazyExt
    end

    subgraph Headless["Headless Julia Stack (packages/)"]
        Core["QFCore\nReportNode · AnalysisReport · Session"]
        Data["QFData\nDataTable · .qf Arrow IPC · Formulas · 13 Table Ops"]
        Stats["QFStats\nStatsBase · Distributions · Optim · GLM · MultivariateStats · Clustering · [weakdep: Turing]"]
        Platforms["QFPlatforms\n102 Analysis, Graph & DOE Platforms"]
        Graph["QFGraph\n62 CairoMakie Plot Types"]
        Script["QFScript\nParser · Interpreter · Platform Replay"]
        Doc["QFDoc\nJournals · Projects · Workflows · Notebooks · Apps · Add-Ins"]
        Conn["QFConnectors\nCSV · XLSX · SQLite · PostgreSQL · ODBC · HDF5 · Parquet"]
    end

    Bridge <--> Dispatch
    Services --> Platforms
    Services --> Script
    Services --> Data
    LazyExt --> Graph
    LazyExt --> Doc
    LazyExt --> Conn
    Platforms --> Stats --> Data --> Core
    Graph --> Data
    Script --> Platforms
    Doc --> Script
    Conn --> Platforms
```

### Repository Layout

```text
QingFeng/
├── desktop/                 Rust egui/eframe multi-window desktop shell (embeds Julia via jlrs)
├── src/                     Root Julia package `QingFeng` (desktop service handlers & precompile)
├── ext/                     Lazy Julia package extensions (CairoMakie graphics, Excel, etc.)
├── packages/                8 independent headless Julia packages (usable without the GUI)
│   ├── QFCore/            Report tree contract (`ReportNode`, `AnalysisReport`) & `Session`
│   ├── QFData/            `DataTable`, Arrow `.qf` I/O, formula engine, 13 table ops
│   ├── QFStats/           Statistical & DOE numerical kernels + lazy `QFStatsTuringExt`
│   ├── QFPlatforms/       102 statistical, quality, reliability, predictive & DOE platforms
│   ├── QFGraph/           62 CairoMakie plot types (PNG / SVG / PDF)
│   ├── QFScript/          Script parser, interpreter & platform replay
│   ├── QFDoc/             Journals, projects, workflows, notebooks, dashboards & add-ins
│   └── QFConnectors/      Excel, SQLite, PostgreSQL, ODBC, HDF5 & Parquet connectors
├── scripts/                 Build, launch, test, sysimage & release packaging scripts
├── test/                    Root integration & desktop bridge tests
├── examples/                Sample tables, bioprocess and pharmaceutical case studies
└── docs/                    Roadmap (`ROADMAP.md` / `ROADMAP_CN.md`) & technical specs
```

### Design Principles

- **Structured reports everywhere**: Every platform returns a data-only `AnalysisReport` tree plus a reproducible script—never preformatted prose strings.
- **Zero-JSON native FFI**: Rust and Julia exchange native dictionaries, strings, and numeric arrays directly over `jlrs`.
- **Headless-first & one-way dependencies**: Every computational layer under `packages/` runs standalone in Julia scripts, notebooks, or CI without opening a GUI.
- **Fast startup**: Heavy packages (`CairoMakie`, `QFDoc`, `QFConnectors`, `Turing`) load lazily on demand.

---

## Quick Start

### Install Prebuilt Packages (Recommended, Self-Contained)

Download the latest release from [GitHub Releases](https://github.com/rzhli/QingFeng/releases):
- **Windows**: `qingfeng-*-windows-x86_64-setup.exe` (installer; precompiles offline during setup) or portable `.zip`
- **Linux**: `qingfeng-*-1-x86_64.pkg.tar.zst` (Arch Linux / CachyOS / Manjaro via `sudo pacman -U`), `qf_*_amd64.deb` (Debian/Ubuntu), or portable `.tar.gz` (installers precompile offline automatically)

All release packages bundle the matched **Julia 1.13 runtime** and **all required packages**—no separate Julia installation or internet access is required.

### Build from Source

#### Prerequisites

- **Julia** `>= 1.11` (tested with `1.13.5`)
- **Rust** stable toolchain `>= 1.97` (`rustup` + `cargo`)
- **Python 3** (for launcher & packaging scripts)
- Linux GUI libraries (`libxkbcommon`, `libwayland`/`libX11`, `libGL`, `fontconfig`) or Windows 10/11 (MSVC)

### Build & Run Desktop

```bash
# 1. First-time setup (instantiate Julia packages & fetch Cargo crates)
python3 scripts/run_egui.py --setup --release

# 2. Launch QingFeng Desktop
python3 scripts/run_egui.py --offline --release
```

### Run Tests

```bash
# Rust desktop unit tests
python3 scripts/test_desktop.py

# Julia package & desktop-bridge test suite
julia --project=. scripts/test_all.jl

# End-to-end release build & startup warmup check
python3 scripts/run_egui.py --prepare --release
```

### Headless Julia Usage

```julia
using QFData, QFStats, QFPlatforms

dt = load_table("examples/depth-filtration.qf")
rep = run_platform(:Distribution, dt, RoleSpec(y = [:Capacity]))
println(render_text(rep))
```

---

## Roadmap & What's Next

See the [English roadmap](docs/ROADMAP.md) or [Chinese roadmap](docs/ROADMAP_CN.md) for current desktop features, limitations and milestones from `v0.0.2` to `v1.0.0`.

---

## License & Disclaimer

- Released under the **[MIT License](LICENSE)**.
- Official website: **[https://jdoe.dpdns.org](https://jdoe.dpdns.org)**
- **Independent project notice**: QingFeng is an independent open-source statistical and experimental-design workbench. It is not affiliated with, endorsed by, or sponsored by any commercial statistical software vendor. All code, icons, and documentation in this repository are independently authored using open-source Julia and Rust ecosystems.
