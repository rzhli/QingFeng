<table>
  <tr>
    <td width="116" align="center" valign="middle">
      <img src="desktop/assets/qingfeng-128.png" alt="清风 QingFeng 图标" width="96" />
    </td>
    <td valign="middle">
      <h1>清风 · QingFeng</h1>
      <p><strong>清风拂来，洞见自生</strong> · <em>Let patterns emerge.</em></p>
      <p>开源交互式统计发现与实验设计（DOE）工作台</p>
    </td>
  </tr>
</table>

[官方网站](https://jdoe.dpdns.org) · [English README](README.md) · [路线图](docs/ROADMAP_CN.md) · [开源协议 (MIT)](LICENSE)

[![Version](https://img.shields.io/badge/version-0.0.1-blue.svg)](https://jdoe.dpdns.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Julia](https://img.shields.io/badge/Julia-1.11%2B%20(1.13.5)-9558B2.svg)](https://julialang.org/)
[![Rust](https://img.shields.io/badge/Rust-egui%20%2B%20jlrs-DEA584.svg)](https://www.rust-lang.org/)

> **清风（QingFeng）**——清风拂来，洞见自生（当前版本：`v0.0.1` 早期预览版，原代号 JDoE）。  
> 采用原生 **Rust / egui** 多窗口桌面前端与进程内嵌入的 **Julia** 统计计算引擎，通过 **jlrs** 直接连接通信。

---

## 核心特性

- **完整的实验设计（DOE）体系**
  - **定制设计（Custom Design）**：D-最优 / I-最优坐标交换、线性约束、协变量因子、难改/极难改因子、混料 × 工艺交互项、每次试验的取样数、参比试验数、功效分析、FDS 预测方差分布与相关性色图诊断
  - **轻松实验设计（Easy DOE）**：引导式与灵活模式全流程设计、扩充设计（Augment Design）、确定性筛选设计（DSD）与拟合
  - **经典与特殊目的设计**：**完全析因设计**（多水平连续/分类因子、单位、响应限值与可调列宽表格）、筛选/部分析因/Plackett-Burman、响应曲面（CCD / Box-Behnken）、混料设计、田口数组、选择设计、MaxDiff、覆盖阵列、空间填充、恒定应力 ALT、非线性设计、BIBD、MSA 设计、组正交超饱和设计，以及 18 项样本量与功效分析器
- **102 个统计与图形分析平台**
  - **控制图生成器**：拖入列即可预览单值与移动极差图（I-MR）。响应列有规格限时，可在图旁查看过程能力分析。单击 **完成** 后仍可直接操作图形。
  - **基础统计与回归建模**：分布（25+ 连续/离散分布族、一键全部拟合、拟合优度检验）、以 X 拟合 Y、拟合模型（标准最小二乘、逐步回归、MANOVA、Logistic 回归、广义线性模型 GLM、参数生存、比例风险）
  - **最小二乘与独立公式报告内嵌多响应交互式刻画器**：
    - 紧凑且支持右下角拖动缩放的**预测刻画器（Prediction Profiler）**：含 95% 置信带（支持 `Vec Quadratic` 标准误公式编译）、可拖动因子垂线、竖排加粗响应标题、平滑三次 Hermite 与高斯**意愿函数（Desirability）**曲线、基于 Gauss-Legendre + Halton QMC 的**变量重要性（独立均匀输入）**与红三角重排/着色菜单、带真实数据点与异常值标记的**边际模型图（Marginal Model Plots）**以及“记住的设置”对比表
    - 多响应**合意性优化（Optimization）**：三标签控制面板（`Responses / Factors / Maximization Options`），支持因子上下限、锁定、阶段等式锁定组与线性约束（$\sum a_i X_i \le b$）
    - 实时 2D **等高线刻画器（Contour Profiler）**：Marching-Squares 等高线、平滑三角形裁剪阴影（留白即为可行 **Design Space** 并显示边界与当前点 `★` 标记），以及支持独立鼠标旋转的真 **3D 响应曲面图**
    - 交互式矢量诊断图（`Actual by Predicted`、`Effect Leverage`、各类残差图）：支持坐标轴直接拖拽缩放、点击内联编辑标题、右下角拖动缩放与行状态异常值标记；内联 **`Remove` / `Exclude` / `Add`** 与 **`Edit Model`**、逐步回归（Pruned Forward + AICc + Strong Heredity）、独立验证集对照、保存列、一键 **`Save Report...`** HTML 导出与持久化图表缓存
  - **预测建模与专业分析**：神经网络、分割树、Bootstrap 森林、提升树、KNN、朴素贝叶斯、支持向量机 SVM、函数数据分析、高斯过程、**贝叶斯优化**（按需加载 `Turing.jl` MAP/NUTS 扩展 + 内置 **Bayes 优化模拟器**）、时间序列与预测、结构方程模型 SEM、多元分析与聚类、质量与过程控制图、可靠性与生存分析、消费者研究与生命科学分析
- **多窗口交互式数据表与工作区**
  - 原生 Apache Arrow IPC（`.qf`）数据表格式，单文件完整保存列属性（`Coding`、`DesignRole`、`ResponseLimits`、`Units`、`SpecLimits`、`Formula`、`Notes`）、表变量（`Design`、`Source`、`Notes`）、分组脚本与行状态
  - 完整 13 项**表操作**（含可视化 **QingFeng 查询生成器** `SELECT/WHERE/GROUP BY/ORDER BY/LIMIT` 与 SQL 预览）、**Excel 导入向导**、**批量导入多个文件**，支持 SQLite / PostgreSQL / ODBC / HDF5 / Parquet 连接器
  - 原生系统剪贴板多行多列复制/粘贴（`Ctrl+V` / `Ctrl+Shift+V` 带列名粘贴）与全输入框右键菜单、**列分布迷你直方图点击刷选并自动重算 `Σ` 统计量**、交互式绘图工具、自包含 HTML 报告发布、12 页首选项，以及完整生物工艺案例 **[`examples/depth-filtration.qf`](examples/README.md)** 与 **[`examples/bioprocess-timing.qf`](examples/README.md)**
  - 内置 **QingFeng 脚本** 与 **Julia 脚本** 编辑器，配备实时脚本索引、代码段库、括号匹配、代码块折叠与逐句脚本调试器

---

## 试用药学统计案例

在 **首页 → 样本索引** 搜索 `pharma-`，双击打开数据表。展开 **脚本 → QingFeng** 可直接运行示例，也可按[案例指南和视频时间点](examples/README.md#5-pharmaceutical-sciences--药学统计教学)逐步操作。

| 数据表 | 建议操作 |
| --- | --- |
| [片剂生产](examples/pharma-tablet-production.qf) | 单击 `Dissolution` 旁的 **✳**，查看规格下限 70。在 **分析 → 质量和过程 → 控制图生成器** 中拖入该列。90 条记录中有 14 条低于规格下限，注意区分规格限和由数据估计的控制限。 |
| [溶出度试验设计](examples/pharma-dissolution-doe.qf) | 通过 **Design → DOE Dialog** 在通用的 **定制设计** 中重新打开方案，或直接用实测数据分析随机截距、F2 相似度和 Weibull 生长曲线。每批 6 片是批内取样，不是 6 次独立试验。 |
| [生物测定](examples/pharma-bioassay.qf) | 分组拟合四参数 Logistic 曲线，以 `standard` 为参比比较相对效价。 |
| [稳定性检验](examples/pharma-stability.qf) | 比较不同批次的回归模型，查看单侧置信界何时到达规格限。 |

在控制图内拖动可平移，滚轮可缩放，按住 **Shift** 拖框可局部放大，双击可复位坐标轴。右键选择 **控制限 → Sigma**，可切换移动极差、移动极差中位数或 Levey Jennings。数据和分析设置未变时，**完成** 会复用仍有效的预览；切换到 **完整报告** 或导出 HTML 时才按需生成静态图。

## 系统架构

```mermaid
flowchart TB
    subgraph Desktop["Rust / egui 原生多窗口桌面端 (desktop/)"]
        UI["独立操作系统窗口: 主窗口 · 数据表 · 报告 · 刻画器 · DOE 设计器 · 脚本编辑器"]
        Bridge["jlrs local-rt 引擎线程 (零 JSON 原生 FFI)"]
        UI <--> Bridge
    end

    subgraph Root["根 Julia 服务包 (src/QingFeng.jl)"]
        Dispatch["desktop_dispatch() — 表驱动操作路由器"]
        Services["会话管理 · 表/行/列服务 · 拟合模型 · DOE · 工作区操作"]
        LazyExt["按需懒加载扩展: QFGraphExt · QFExcelExt · QFStatsTuringExt"]
        Dispatch --> Services
        Services -. 按需 require .-> LazyExt
    end

    subgraph Headless["无头 Julia 核心计算栈 (packages/)"]
        Core["QFCore\n报告树契约 · AnalysisReport · Session"]
        Data["QFData\nDataTable · .qf Arrow IPC · 公式引擎 · 13 项表操作"]
        Stats["QFStats\n基于 StatsBase/Distributions/Optim/GLM/MultivariateStats/Clustering/[weakdep: Turing]"]
        Platforms["QFPlatforms\n102 个分析、图形与 DOE 平台"]
        Graph["QFGraph\n62 种 CairoMakie 图形"]
        Script["QFScript\n脚本词法/语法解析 · 解释执行 · 平台回放"]
        Doc["QFDoc\n记录 · 项目 · 工作流 · 笔记本 · 应用/仪表板 · 插件"]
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

### 目录结构

```text
QingFeng/
├── desktop/                 Rust egui/eframe 多窗口桌面外壳（通过 jlrs 嵌入 Julia）
├── src/                     根 Julia 包 `QingFeng`（桌面服务层与启动预编译）
├── ext/                     按需加载的 Julia 扩展（CairoMakie 绘图、Excel 等）
├── packages/                8 个可独立无头使用的核心 Julia 子包
│   ├── QFCore/            报告树契约（`ReportNode` / `AnalysisReport`）与 `Session`
│   ├── QFData/            `DataTable`、`.qf` Arrow I/O、公式求值与 13 项表操作
│   ├── QFStats/           统计与实验设计数值内核 + 按需加载 `QFStatsTuringExt`
│   ├── QFPlatforms/       102 个统计、质量、可靠性、预测与 DOE 平台
│   ├── QFGraph/           62 种 CairoMakie 图形（PNG / SVG / PDF）
│   ├── QFScript/          脚本解析器、解释器与平台脚本回放
│   ├── QFDoc/             记录、项目、工作流、笔记本、仪表板与插件包
│   └── QFConnectors/      Excel、SQLite、PostgreSQL、ODBC、HDF5 与 Parquet 连接器
├── scripts/                 构建、启动、测试、sysimage 与跨平台安装包打包脚本
├── test/                    根包集成测试与桌面桥接单测
├── examples/                示例数据集、生物工艺与药学统计案例
└── docs/                    中英文开发路线图（`ROADMAP.md` / `ROADMAP_CN.md`）与设计规格
```

### 核心设计原则

- **结构化报告树**：每个平台均返回纯数据 `AnalysisReport` 树与可复现脚本，计算与渲染彻底解耦。
- **零 JSON 原生通信**：Rust 与 Julia 通过 `jlrs` 直接交换原生字典、字符串与数值数组。
- **无头优先与单向依赖**：`packages/` 下全部计算层可脱离 GUI 直接用于 Julia 脚本、笔记本或 CI 流水线。
- **快速冷启动**：重型组件（`CairoMakie`、`QFDoc`、`QFConnectors`、`Turing`）均按需懒加载。

---

## 快速开始

### 直接下载安装包（推荐，全自包含离线即用）

前往 [GitHub Releases](https://github.com/rzhli/QingFeng/releases) 下载对应平台安装包：
- **Windows**：`qingfeng-*-windows-x86_64-setup.exe`（安装向导，安装末尾自动离线预编译）或便携 `.zip`
- **Linux**：`qingfeng-*-1-x86_64.pkg.tar.zst`（Arch Linux / CachyOS / Manjaro，使用 `sudo pacman -U` 安装）、`qf_*_amd64.deb`（Debian/Ubuntu）或便携 `.tar.gz`（安装包均在安装时自动离线预编译）

发行版安装包均已内置匹配的 **Julia 1.13 运行时**与**全部统计/绘图依赖包**，无需提前安装 Julia，也无需联网下载依赖。

### 从源码编译

#### 环境依赖

- **Julia** `>= 1.11`（已在 `1.13.5` 完整验证）
- **Rust** stable 工具链 `>= 1.97`（`rustup` + `cargo`）
- **Python 3**（运行启动、测试与打包脚本）
- Linux 图形运行库（`libxkbcommon`、`libwayland`/`libX11`、`libGL`、`fontconfig`）或 Windows 10/11（MSVC）

### 编译并启动桌面端

```bash
# 1. 首次初始化环境（实例化 Julia 依赖并拉取 Cargo 依赖）
python3 scripts/run_egui.py --setup --release

# 2. 启动 QingFeng 桌面工作台
python3 scripts/run_egui.py --offline --release
```

### 运行测试

```bash
# Rust 桌面端单元测试
python3 scripts/test_desktop.py

# Julia 全量引擎与桥接测试
julia --project=. scripts/test_all.jl

# 发布版编译与启动预热检查
python3 scripts/run_egui.py --prepare --release
```

### 无头 Julia 调用示例

```julia
using QFData, QFStats, QFPlatforms

dt = load_table("examples/depth-filtration.qf")
rep = run_platform(:Distribution, dt, RoleSpec(y = [:Capacity]))
println(render_text(rep))
```

---

## 路线图与待实现功能

详见中文路线图 **[docs/ROADMAP_CN.md](docs/ROADMAP_CN.md)** 与英文路线图 **[docs/ROADMAP.md](docs/ROADMAP.md)**。

---

## 开源协议与免责声明

- 本项目基于 **[MIT License](LICENSE)** 开源。
- 官方网站：**[https://jdoe.dpdns.org](https://jdoe.dpdns.org)**
- **独立开源声明**：QingFeng 是一个完全独立的开源实验设计与统计分析工作台项目，与任何商业统计软件厂商无任何从属、背书或赞助关系。仓库内全部源码、矢量图标与文档均基于开源 Julia 与 Rust 生态独立编写。
