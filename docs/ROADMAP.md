# QingFeng Roadmap

[Website](https://jdoe.dpdns.org) · [中文路线图](ROADMAP_CN.md) · [README](../README.md)

Current release target: **`v0.0.1`** (first public open-source preview).

---

## Architecture Phases (`P0`–`P8`)

```text
P0  Package split & report/script contracts   [████████████████████] 100%  Complete
P1  QFData (table, .qf, ops, formulas)    [████████████████████] 100%  Complete
P2  QFStats (9 statistical domains + DOE)   [████████████████████] 100%  Complete
P3  QFPlatforms (102 analysis/graph/DOE)    [████████████████████] 100%  Complete
P4  QFGraph (62 CairoMakie plot types)      [████████████████████] 100%  Complete
P5  QFScript (interpreter, replay, debug)   [████████████████████] 100%  Complete
P6  QFDoc (jrn/prj/flow/nb/app/addin I/O)   [████████████████████] 100%  Complete
P7  QFConnectors (CSV/XLSX/SQLite/PG/ODBC)  [████████████████████] 100%  Complete
P8  QingFeng Desktop (Rust/egui + jlrs native)    [███████████████████░] ~95%  Active
```

## Current coverage on `main`

The following describes the source tree. An older preview installer may not include every change. See [GitHub Actions](https://github.com/rzhli/QingFeng/actions/workflows/ci.yml) for the status of each commit.

| Domain | Status | Highlights |
| --- | --- | --- |
| **DOE (Experimental Design)** | Complete | Custom Design (D/I-optimal, linear constraints, covariates), Easy DOE, Augment, Definitive Screening & Fit, Full Factorial (multi-level continuous & categorical, Units, Response Limits), Screening, RSM (CCD/BBD), Mixture, Taguchi, Choice, MaxDiff, Covering Array, Space Filling, ALT, Nonlinear, BIBD, MSA, GO-SSD, 18 Sample Size & Power Explorers |
| **Analyze (102 Platforms)** | Complete | Distribution (25+ families), Fit Y by X, Fit Model (SLS with interactive Multi-Response Prediction Profiler + Desirability curve column/row, Contour Profiler with smooth triangle-clipped shading, white Design Space, `★` marker & independently rotatable 3D Response Surfaces, Desirability Optimizer, Studentized Residuals, Uncoded Estimates, `FDR PValue`, inline `Add` / `Edit Model` with `Macros` & `Transform`, Save Columns, `Save Report...`, persistent plot cache; Stepwise; MANOVA; Logistic; GLM; Survival), Neural, Partition, Bootstrap Forest, Boosted Tree, KNN, Naive Bayes, SVM, Functional Data, GP, Bayesian Optimization (`Turing.jl` lazy ext + Bayes Opt Simulator), Time Series, SEM, Multivariate & Clustering, Quality & Control Charts, Reliability, Consumer Research, Life Sciences |
| **Graph & Visualization** | In progress | 62 CairoMakie plot types, Graph Builder, interactive prediction and contour profilers, rotatable 3D surfaces and a content-addressed plot cache. Native interactions are available for selected plot types, not every rendered image. |
| **Tables, Rows & Cols** | Complete | 13 table ops incl. visual **QingFeng Query Builder** (`SELECT/WHERE/GROUP BY/ORDER BY/LIMIT`), full Row & Column management, column properties (`Coding`, `DesignRole`, `ResponseLimits`, `Units`, `SpecLimits`, `Formula`, `Notes`), table variables (`Design`, `Source`, `Notes`), grouped scripts, Header Graphs bar-click brushing with automatic `Σ` recalculation, OS clipboard multi-row paste (`Ctrl+V` / `Ctrl+Shift+V`) & input context menus |
| **Scripts, Docs & Connectors** | Complete | QingFeng Script & Julia Script editors, live Scripting Index, Snippets, Bracket Balance, Folding, Step Debugger; Journal/Project/Workflow/Notebook/Dashboard/Add-In I/O; Excel Wizard, Import Multiple Files, SQLite, PostgreSQL, ODBC, HDF5, Parquet, HTML publish; worked bioprocess examples (`examples/depth-filtration.qf`, `examples/bioprocess-timing.qf` + `examples/README.md`) |
| **Multi-Window Desktop & Packaging** | Complete (Linux/Win) | True OS native windows (minimize/maximize/4-edge resize) for Home, Data Table, Reports, DOE Builders, Fit Model, Tables/Query Builder, Bayes Opt Simulator, Sample Size, Documents, and Script Editors; EN/ZH bilingual UI; GitHub Actions test matrix + self-contained offline installers bundling Julia 1.13 runtime for Linux (`.pkg.tar.zst`, `.deb`, `.tar.gz`) and Windows (NSIS `.exe`, `.zip`) |

---

## Recent desktop work

The [four pharmaceutical teaching tables](../examples/README.md#5-pharmaceutical-sciences--药学统计教学) exercise existing platforms. Dissolution is an example of **Custom Design**, not a separate platform.

| Area | Implemented | Current limits |
| --- | --- | --- |
| Control Chart Builder | Drag-and-drop roles, live capability summaries, shared I-MR horizontal axis, pan, zoom, resize, hover and searchable context menus. **Done** reuses a matching preview; static plots are deferred until requested. | Selecting a source row from the finished chart requires an ungrouped Individuals chart without phases. **Add Limits** adds one reference line; **Copy Graph** copies the visible chart area. |
| Data table and Graph Builder | The column badge opens properties such as Spec Limits, Notes and Forced Values. Numeric formatting supports Best, Fixed Dec and thousands separators. Scatterplots support click, rectangle and Ctrl-add selection. | Graph Builder row selection requires one X, one numeric Y and no By, overlay or size role. |
| Custom Design and Fit Model | Mixture × process terms, per-run samples, reference runs, response targets, random-intercept REML and a joint desirability profiler. | The random-intercept fit requires balanced groups with constant predictors within each group. The local search enforces factor bounds and the mixture sum. |
| Fit Curve and Degradation | F2 with row bootstrap intervals, Weibull growth, Curve DOE, grouped four-parameter logistic bioassays and stability model comparisons. | Use the supplied QingFeng scripts for replay. Preserved source scripts may contain unsupported JSL. |

## Upcoming Milestones & To-Do Features

### `v0.0.2` — macOS Support, Plot Canvas Brushing & UX Refinements
- [x] **Automated CI/CD & Self-Contained Offline Installers** *(shipped in `v0.0.1`)*: GitHub Actions runs each Julia package independently, checks desktop startup on Linux and Windows, and retains Linux LCOV reports for seven days. Self-contained Linux (`.pkg.tar.zst`, `.deb`, `.tar.gz`) and Windows (`.zip`, NSIS `.exe`) installers bundle Julia 1.13 and support offline precompilation and smoke tests without system Julia.
- [ ] **Optional Prebuilt Dependency Sysimage**: distribute optional prebuilt dependency sysimages alongside installers for sub-second cold starts
- [ ] **macOS Support**: Universal / Apple Silicon `.app` + `.dmg` build and testing
- [ ] **Report & Graph Interactivity**:
  - [ ] Extend linked selection to grouped and phased control charts, overlays and diagnostic plots. Reflect table selections back in the plots and preserve source row identity after filtering.
  - [ ] Extend control chart menus with column-based legends, multiple reference lines and full-chart copying beyond the viewport.
  - [ ] Measure first preview, **Done** with and without preview reuse, and first static export separately in CI. Compare identical data and settings and check that statistics and exported figures agree.
  - [ ] Interactive Graph Builder drag-and-drop drop zones (X, Y, Overlay, Color, Wrap, Page)
  - [ ] Per-cell custom background color picker (`Color Cells...`) in Data Table right-click menu
  - [ ] Additional Column Info format presets (Percent, Scientific, Currency, Date/Time) & `Factor Changes` (`Easy` / `Hard` / `Very Hard`)
- [ ] **Notebook & Project Top-Level Windows**:
  - [ ] Dedicated OS viewport for `QingFeng Notebook` with rich inline plot/table cell outputs
  - [ ] Dedicated OS viewport for `QingFeng Project` multi-tab workspace container

### `v0.1.0` — Visual App / Dashboard Builder & Script Ecosystem
- [ ] **Visual Dashboard & Application Layout Designer**: drag-and-drop report/graph layout composer with alignment, formatting, and sizing tools
- [ ] **Script & Formula Tier-2 Expansion**:
  - [ ] Additional date/time, matrix, and financial formula functions
  - [ ] Script breakpoint toggling, step-into function debugging, and syntax highlighting
  - [ ] Optional encrypted/signed add-in distribution packages (`.qfaddin`)
- [ ] **External Language Bridges**:
  - [ ] Optional Python (`PythonCall.jl`) and R (`RCall.jl`) script blocks and data-table exchange
  - [ ] Local HTTP/CSV URL & cloud object-storage (S3/HTTP) read-only data connectors

### `v1.0.0` — Production Stability & Documentation
- [ ] Comprehensive user manual, tutorials, and DOE worked examples published at **[https://jdoe.dpdns.org](https://jdoe.dpdns.org)**
- [ ] Stable `.qf` v1 schema compatibility guarantee and public Julia API freeze
- [ ] Full accessibility, keyboard navigation, HiDPI scaling, and additional UI locales
- [ ] Large-table performance benchmarks (1M+ rows virtualized grid & streaming Arrow/Parquet I/O)
