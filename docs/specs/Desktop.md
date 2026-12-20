# Desktop front end (P8) — egui with an embedded Julia engine

The default QingFeng desktop is now Rust/egui, connected to the existing Julia
services through jlrs. The P0–P7 computation, data, script, graphics, document
and connector packages remain the engine. P8 is still open: the migration
provides a working desktop structure across Home, Data Table, Report, Log, and DOE windows.

## 1. Window layout

Home, data table, report and log
are separate native eframe viewports. Opening a report or data table does not
replace Home with a tab. The desktop currently owns one active Julia session,
one table and its latest report; native windows do not yet imply independently
retained sessions for multiple open tables.

All windows are painted from the one UI thread, in the Home window's frame. On
Wayland a buffer swap that waits for vertical sync never returns for a window
the compositor does not show (Home minimized or on another virtual desktop),
which stopped every QingFeng window from answering. The desktop therefore turns
swap-waiting off on Wayland and limits its own frame rate
(`desktop/src/frame_pacer.rs`); X11 keeps vertical sync.

Toolbar icons are independently drawn vectors. Default language is English with
Simplified Chinese support, with native Julia Script support and the Julia three-dot
icon.

**Home and File menu — observed in the latest user screenshots:**

- Home menus, in order: **文件(F), 表(T), 实验设计(D), 分析(A), 图形(G), 工具(O),
  视图(V), 窗口(W), 帮助(H)**. The current Home reference has no 编辑, 行, 列 or
  Add-Ins menu. The shipped English Quick Start recordings include Add-Ins;
  that different configuration is secondary to the user's current screenshot.
- Compact toolbar begins **新建数据表, 打开, 样本索引**, then icon groups and the
  current-table selector **(无表)**. The UI uses a small menu/toolbar area and
  two equal-width content panes, with no large title, navigation rail or tab row.
- Left pane **最近使用的文件** has **过滤器 (Ctrl+F)** and the centered empty-state
  sentence **打开现有数据文件或创建一个新数据文件。** Right pane **窗口列表** includes
  **日志**, the current table and report when available.
- File-menu order, separators, shortcuts and empty-Home disabled states follow
  the supplied expanded-menu screenshot. Supported flows include new table,
  open/quick open, save/save as/revert, separate export, local SQLite table import,
  independent Julia/JSL documents, recent files, preferences, session-script save
  and quit. Other workflows remain disabled, including import wizards, remote
  database/ODBC/Historian connections, publishing and printing.

**Window-list settings and Tables menu — 2026-11-06 screenshot follow-up:**

- The Window List gear opens Display → All Files (checked), Sort by Name,
  Sort by Recent Use, Switch Layout, Show Large Icons, and Refresh, with the
  reference separators and independently drawn icons. The list contains open
  table/report/log windows and independent Julia/JSL documents; clicking an
  entry focuses that window. Recent use follows explicit activation and native
  focus transitions. Refresh rebuilds from live UI state without Julia work.
- The user confirmed that Switch Layout toggles **Recent Files and Window List
  between side-by-side and stacked panes**. It does not change the entries to
  an icon grid. Sorting, pane layout and large-icon preference persist under
  `window_list` in the existing desktop preferences, retaining locale and zoom.
- Tables now follows the supplied 13-entry menu: Summary, Subset, Sort, Stack,
  Split, Transpose; Join, Update, Concatenate, QingFeng Query Builder; Missing Data
  Pattern, Compare Data Tables, Anonymize. Every entry opens a data-file picker
  labeled with that operation. Selecting a supported file uses the existing
  `open` request and unsaved-change guard. **The user explicitly scoped this
  pass to menus and selecting/opening files; operation-specific parameter
  dialogs and execution are wired in the Tables dialog module.**
- Top menu/status panel IDs include the viewport and view. Previously, Home's
  shorter menu-panel height repeatedly clipped Data's toolbar in the shared
  egui context. Columns now has a full-width scroll viewport and selection hit
  area; Rows counts have a nine-point inner margin. The compact table header
  and row-number gutter and unrestricted positive zoom remain in place.

See [verification and screenshots](../evidence/window-settings-and-tables-20261106.md).

**Table, launcher and report — structure observed in shipped resources:**

- Table, Columns and Rows panels sit down the left side with modeling-type controls,
  script execution, and row-state counts. The grid supports cell/row/column
  selection, double-click column-title editing, right-click actions, and header
  statistics/graphs.
- Platform launchers provide **Select Columns / Cast Selected Columns into Roles / Action** groups. Column selection feeds
  role boxes; action buttons occupy the right side.
- Shipped report frames show shallow gray outline headings, distinct disclosure
  and options controls, and inline plots/statistical tables. QingFeng renders the
  existing report tree in its own report window.

The 2026-11-20 menu-bar pass covers every document top-level menu, its cascades,
separators, shortcuts, check/radio marks, dynamic window entries and reference
enabled states. `menu_tree.rs` owns the menu declarations and `menu_bar.rs` the
custom popup layout and independently drawn glyphs. Existing row/column commands
are shared with their red-triangle menus; entries without an implementation stay
disabled. Exact native font rasterization/DPI, platform-specific red-triangle
menus, DOE Custom Design and every platform's options still need further
refinement. The captures establish the recorded structure, not full application
fidelity.

## 2. Runtime architecture

`desktop/src/app.rs` owns presentation and Rust view state.
`desktop/src/engine.rs` starts an embedded Julia runtime through jlrs and sends
requests serially from a background owner. The egui thread never runs statistical
kernels. Julia's session is guarded by `desktop_dispatch`; no Julia object or
borrowed pointer is retained in Rust UI state.

The boundary passes native values through jlrs to `QingFeng.desktop_dispatch`.
`desktop/src/payload.rs` holds owned Rust records, arrays, strings, booleans and
64-bit numbers. `desktop/src/native_bridge.rs` creates rooted Julia objects;
homogeneous numeric buffers become typed Julia arrays. Julia returns native
`DesktopObject` records with public name/value vectors, avoiding dependencies
on the internal layout of Julia's hash tables. Rust reads these records and
arrays directly and copies results into owned `Reply`/`Snapshot` structures
before the GC frame ends. JSON encoding and parsing are absent from this path.
The JSON libraries remain in use for document metadata, Rust preferences and
the standalone `--startup-check` timing report.
Column names, paths, cells and roles stay data; they are never interpolated into
Julia source. The fixed startup expression loads `QingFeng`. JSL documents use the
existing `QFScript` subset. Only the explicit `run_julia_script` operation runs
Julia source with `Base.include_string` in a new module for each run, capturing
stdout/stderr and a result. That module isolates variable names, not process or
filesystem access. Julia scripts have normal in-process access and cannot yet
be cancelled or timed out.

The runtime has a single serialized request owner even though Julia may use
threads inside a calculation. UI commands are disabled while a request is busy;
calculation cancellation is not implemented.

Startup is not such a request. Julia loads (and, after a source or Julia
update, rebuilds its package cache) on the engine thread while the window is
already usable: menus, toolbars, preferences, file pickers, script editors and
the DOE dialogs respond immediately, and Home lists the recent files it reads
from `recent.txt` itself. Commands that need Julia — New Data Table, Open, a
script run, Make Design — wait in the request queue and run in order once the
first reply arrives; the status bar names the background stage and the number
of queued actions, and after eight seconds says that a cache rebuild is the
likely cause. An identical command clicked twice during startup is queued
once. Closing the window during startup discards the queue and leaves at once
(the process itself ends when Julia finishes loading, so a cache rebuild is not
wasted). A startup failure cancels the queue, reports the error and disables
the engine commands as before. The table itself cannot be edited before Julia
answers: the document lives in the Julia session.

The engine thread wakes the UI when it queues a result, so a reply is shown on
the frame it arrives instead of on the next 50 ms poll (kept as a fallback),
and the engine polls a running Julia task every 0.5 ms for its first 50 ms
before falling back to 10 ms. Initialization and runtime failures
return an error event. The worker also watches the runtime thread so a startup
failure does not leave an enqueued request waiting indefinitely.

Home and table editing load without QFGraph/CairoMakie or QFConnectors.
Plotting and extended import/export enter through a cached module loader and
`Base.invokelatest`, so the long-lived jlrs task can call newly loaded methods.
CSV/text and native `.qf` open directly through QFData. A PrecompileTools
workload exercises the native object boundary during package-cache generation,
then clears all temporary sessions, identities and reports; it uses isolated
configuration. This removes most first-request compilation on later launches.
The startup benchmark is `--startup-check`; `QF_STARTUP_TIMING=1` additionally
logs runtime and package-load durations. See
[`startup-and-grid-20261106.md`](../evidence/startup-and-grid-20261106.md).

**Dependency system image (optional).** `python3 scripts/run_egui.py --sysimage`
builds `.runtime/sysimage/qingfeng-deps.so` with PackageCompiler
(`scripts/sysimage/build.jl`, in its own environment `scripts/sysimage/`): the
registry packages the QingFeng packages depend on, CairoMakie and the file drivers
included, at the versions of the root Manifest. The QingFeng packages are *not* in
it, so editing their sources never leaves the application running old code;
they keep loading from ordinary package caches built against the image. The
launcher names the image to the executable (`QF_SYSIMAGE`) only while it
matches the Manifest, the local `Project.toml` files, the build script and the
installed Julia libraries (contents for the project files, so a resolve that
changes nothing keeps it). A stale image is ignored and the ordinary caches are
used until `--prepare` rebuilds it; `--prepare` rebuilds only when an image was
built before. `--no-sysimage` removes it and `QF_NO_SYSIMAGE=1` skips it for
one launch. An image the embedded runtime cannot start from is withdrawn by the
build step's own startup check. The image is specific to this machine's CPU,
platform and Julia build; it is not a distributable artifact.

With the image, `QingFeng.desktop_preload!()` (called once after `using QingFeng`)
loads `QFConnectors` and `QFGraph` on a worker thread. It chooses a package
only when every dependency of that package is already loaded, which is the case
under the image. Without the image those packages bring CairoMakie and the
drivers into the running session, whose methods invalidate compiled desktop
code: measured 2026-11-17, the request after such a load stalled for 8.6 s, so
nothing is preloaded and they load on first use as before. The connector
extension's cache workload now also compiles cell entry and column statistics
with the connector methods present (they were recompiled, 0.1–0.2 s each, on
the first edit after the connectors loaded), and the graphics extensions launch
fourteen platform/role combinations while their cache is built, so a
platform's first report no longer compiles its analysis and plots in the user's
session. `--prepare` loads every optional back end (`QF_PREPARE_OPTIONAL`) so
these caches exist before the first launch.

Measured on this machine 2026-11-17 (debug executable, warm disk, no window):

| | No image | Dependency image |
| --- | ---: | ---: |
| Julia runtime start | 0.50–0.56 s | 1.18–1.39 s |
| `using QingFeng` | 2.4 s | 0.51–0.66 s |
| Engine ready | 3.1 s | 2.0–2.3 s |
| First report (Distribution, 2 plots) | 9.7–10.3 s (34–36 s before the report workload) | 1.2–1.4 s |
| Image build / size | — | 33 min (swapping on 15 GB RAM) / 1.25 GB |

The image moves package loading into runtime start (mapping 1.25 GB and
running 137 module initialisers), so the engine is ready about one second
sooner, not instantly; its larger effect is on the first report and on Excel
import, which no longer load or compile in the session.

The Julia service keeps the existing `SESSION` and `LAST_REPORT`. Opening another
table resets the report. Mutating operations invalidate report/plot caches before
execution, because a script can change data before encountering an error.
Reports are rendered to PNG once per report identity; paging, refresh and
selection reuse those paths. A renderer failure is reported alongside the
numeric report instead of discarding the analysis.

## 3. Dependencies and launch

| Component | Current version / source |
| --- | --- |
| Rust | 1.99.1 tested; jlrs requires at least 1.97 |
| Julia | 1.13.x / 1.14.x supported by jlrs 0.25.0 |
| egui / eframe / egui_extras | 0.33.3, resolved by `desktop/Cargo.lock` |
| jlrs | 0.25.0 (crates.io, `jl-sys 0.29.0`, `jlrs-sys 0.4.0`, `jlrs-macros 0.8.0`) |
| JlrsCore | 0.8.0 / API 6, resolved by root `Project.toml` |
| Launcher | Python 3, with optional `julia scripts/run.jl` wrapper |

`JlrsCore = "0.8.0"` (API v6) is pinned in the root Julia `Project.toml` to stay
aligned with `jlrs 0.25.0` (`JLRS_API_VERSION = 6`). The Rust runtime uses
`InstallJlrsCore::No`, so it does not replace the selected dependency at startup.
Do not independently upgrade either side without verifying API compatibility.

```bash
python3 scripts/run_egui.py --setup  # new-machine dependencies, build, launch
python3 scripts/run_egui.py          # reuse current build, rebuild when needed
julia scripts/run.jl                # equivalent default frontend
python3 scripts/run_egui.py --offline --demo
python3 scripts/run_egui.py --offline --smoke-test
python3 scripts/run_egui.py --offline --render-check .runtime/visual-check
python3 scripts/run_egui.py --build-only
python3 scripts/run_egui.py --offline --prepare # build, warm Julia cache, exit
python3 scripts/run_egui.py --offline --render-table-check .runtime/visual-empty-grid
```

`--setup` instantiates/precompiles the root Julia project and fetches the locked
Cargo dependencies before building. `--offline` applies to Cargo and assumes
those dependencies have already been cached; it does not perform Julia setup.
`--demo` opens the built-in sample after initialization. `--smoke-test` runs the
real Rust → jlrs → Julia path without creating a window. `--release` selects a
release build; `--build-only` stops after compilation.
`--build` forces Cargo to check the build. Ordinary launches compare saved
build inputs (Cargo dep-info, local manifests/configuration, build options and
Julia runtime files) and reuse the current executable. PATH changes alone do
not trigger a rebuild. `--prepare` forces the build check and runs the real
embedded startup check with temporary settings, preparing its Julia cache
without opening a window or changing the user's session. Cache state is kept
under `.runtime/desktop-build/`; missing or invalid state falls back to Cargo.
`--render-check DIR` uses the actual egui layout, font atlas and tessellation
with real Julia snapshots to write English/Chinese Home, File/New menus,
preferences, Julia editor/output, empty/data tables, launcher and report PNGs. This is a software rasterization check, not an emulated window manager.

The launcher resolves `dirname(Sys.BINDIR)` from the selected Julia executable,
so a juliaup shim is not mistaken for the actual header/library directory. The
answer is kept in `.runtime/desktop-build/julia.json` and reused while the
resolved command, juliaup's `juliaup.json`, `JULIAUP_CHANNEL` and the working
directory (juliaup overrides are per directory) are unchanged and the directory
still holds `bin/julia`; `--setup`, `--build`, `--build-only` and `--prepare`
always ask Julia again. It
sets `JLRS_JULIA_DIR`, `JULIA_PROJECT`, `QF_ROOT` and the library search path
(`LD_LIBRARY_PATH` on Linux). Runtime caches default to ignored
`.runtime/cargo` and `.runtime/julia-depot`; user-supplied `CARGO_HOME` and
`JULIA_DEPOT_PATH` take precedence. Recent files continue to use `$XDG_CONFIG_HOME/qingfeng/`. Rust preferences are saved
atomically to `$XDG_CONFIG_HOME/qingfeng/desktop.json` (or `$HOME/.config/qingfeng/desktop.json`).
These preferences own desktop scale. The Julia engine handles data and
analysis through `desktop_dispatch`; display preferences stay in Rust.

## 4. UI operations and bridge contract

`desktop_dispatch(request)` accepts a native dictionary with
an `op` field. Names/paths must be strings; integer, boolean, role-array and
operation checks reject wrong types and unknown names. Successful replies have
`ok`, `message` and `snapshot`; failures have `ok: false`, `error`, `message` and
an updated snapshot when available. Column statistics, database table lists and
Julia script output additionally return operation-specific `data`.
Errors from validation or calculation are surfaced as responses rather than
escaping the FFI boundary.

| Operations | Behavior |
| --- | --- |
| `init`, `refresh`, `page` | Session snapshot and page offset/limit; page size is bounded to 1–500 |
| `new`, `sample`, `open`, `save`, `close` | Table lifecycle and native `.qf` round trip; New starts with 0 rows and one continuous Column 1; closing clears session/report |
| `export`, `revert` | Separate export to supported formats; reread a saved `.qf` completely before replacing the session |
| `database_tables`, `database_open` | List and import tables from a local SQLite file, opened read-only |
| `set_cell`, `new_column`, `add_rows` | Typed edits; `set_cell` accepts optional `grow: true` to append rows after validation; formula columns remain read-only |
| `ensure_rows`, `select_row_range` | Immediate absolute row growth and atomic range selection with replace/add modes |
| `custom_design_spec`, `custom_design_preview`, `custom_design_evaluate`, `custom_design_table` | Validated specifications, independent preview, evaluation of the same design, guarded table creation |
| `ensure_columns`, `delete_rows` | Fill through an absolute column count; delete context, explicit or selected rows while preserving surviving metadata and recalculating formulas |
| `row_state`, `rows_action` | Selection, exclusion, visibility and labeling |
| `rename_column`, `sort_rows`, `delete_columns`, `cycle_modeling_type` | Existing data/column services |
| `launch` | Validated role arrays and existing platform defaults |
| `run_table_script`, `run_script` | Execute the supported `QFScript` language and update session/report |
| `run_julia_script` | Execute explicit Julia source; return captured output/result, including output preceding an error |
| `column_stats` | Header statistics |

Snapshots carry title/loaded state, column metadata, current page/row states,
Rows-panel counts, table scripts, platform metadata, recent files, sample index,
report tree/text, plot paths/render errors and session script. The UI
uses snapshots after success and recoverable failures rather than recomputing
statistics itself. `table_generation` tracks table identity; a replacement clears
the old native save destination and column selection, including partial script
failures.

**Data and scripts.** The grid pages through all rows instead of truncating the
table to 500. Empty spreadsheet space extends across and down the visible data
area; it does not create records or extra columns. Grid strokes lie inside each
cell clip rectangle so row separators remain visible. The focused
`--render-table-check` verifies real Julia New replies and grid coverage at
700×450, 1120×760 and 1600×900 using the data viewport identity. It also sends
pointer and keyboard events through egui to enter a value in a blank cell,
then verifies row creation and a native save/close/reopen through jlrs.

The data window follows the supplied empty-table screenshot and subsequent
size feedback: a 30-point header, 46-point row gutter, compact icon
toolbar, a resizable Scripts/Columns split with Rows anchored below, a single
row-number gutter, and teal selected headers. The sidebar split retains its
proportion as the window resizes. At large zoom the sidebar scrolls instead of
collapsing its panels. A full opaque backdrop covers each viewport while panels
resize, avoiding exposure of the immediate Glow viewport's transparent clear
buffer. No duplicate table title or paging strip
appears above the grid; paging controls appear below when needed.

Click a cell and type to replace its contents, or double-click / press F2 or
Enter to edit. Enter commits and selects the next row; Tab / Shift+Tab commits
and selects the next / previous cell. Esc cancels. Clicking elsewhere commits
the current edit. A single click in a blank cell or blank row gutter immediately
creates all missing rows through that position, before any typing or Enter.
`ensure_rows` uses an absolute target, retains table identity and existing data,
and stages formula evaluation before committing. Keyboard navigation alone
still does not create rows. Clicking the unlabeled grid on the right now adds
all missing numeric columns through the clicked position: two existing columns
plus a click in the eighth virtual column creates columns 3–8 in one request.
Names use unused localized defaults. The absolute target count makes repeated
requests idempotent, and existing resized widths survive the count change.
The clicked cell is selected after Julia confirms the batch. Any current edit
must succeed first. A single-cell paste is supported; rectangular clipboard paste is pending.
Arrow navigation loads the next/previous page as needed.

Row-number context menus include Delete Row, or Delete Selected Rows when the
clicked row belongs to a multi-row selection. An unselected context row deletes
only itself; selection-based deletion uses the complete Julia selection across
pages. Rows → Delete Rows deletes the selected rows, or the active real cell's
row when no rows are selected; it is disabled without a target. Deletion stages
surviving column values, all six row-state fields and formula recalculation
before committing to the existing table identity. Deleting all rows preserves
column definitions and storage types. The snapshot remaps the active row and
paging offset and invalidates stale statistics/reports. Save uses the existing
file association and includes the deletion.

**Home Recent Files pane — 2026-11-27, from the reference's managed shell
libraries** ([`home-recent-files-20261127.md`](../evidence/home-recent-files-20261127.md),
which supersedes the gear placement and menu wording above):

- Title row: heading left; Open Selected (only with a selection) and the
  Settings tool right. The Settings tool belongs to Recent Files, not to the
  Window List. Its menu is Show → file kinds, Sort by Name, Sort by Recently
  Used, Toggle Layout, Show Large/Small Icons, Refresh, and Remove Missing
  Items when a listed file no longer exists.
- Filter words: `word` name contains, `-word` name excludes, `.word` name
  starts with, `word.` name without extension ends with, `/word` folder
  contains, `-/word` folder excludes. A footer reads "Showing N of MAX" while a
  word or kind filter is active. Escape clears the filter.
- Rows: pinned files first under a separator, extended selection (Ctrl/Shift),
  pin toggle at the row's right edge on hover, missing files at half opacity,
  16 pt icons or 32 pt icons with 20 pt names. Double-click or Enter opens,
  Delete removes (several files ask first). Right-click: Open, Pin/Unpin,
  Remove From List, Copy As Path, Open Containing Folder, then the view items.
- Opening a listed file that has vanished asks whether to drop it from the
  list and sends nothing to Julia. Removal is the `recent_remove` operation
  (`paths`: list of strings); it never touches the files.
- Sort order, icon size and pins persist under `recent_files` in the desktop
  preferences; the pane layout stays under `window_list.stacked`.

**Home Window List pane — 2026-11-27, same source:**

- Title row: heading left, Filter Window List tool right (tooltip says whether
  the filter is active). Its menu: All Windows, then Data Tables, Reports,
  Scripts, Designed Experiments; kinds toggle the same way as the Recent Files
  Show menu. The Data Filter window counts as a report (Inferred).
- A click selects (Ctrl/Shift extend); a double-click brings the window
  forward. Right-click: View, Close, Close All But This (one row selected),
  then Select All and Clear Selections. Close goes through each window's own
  close path, so unsaved scripts and tables still ask.
- Order: the Log first, then the most recently created window first. The
  Recent Files sort setting does not affect it.

- Rows: a report is listed, indented, under the data table it belongs to
  (the Data Filter window likewise). Right-click adds Minimize, Restore, Hide
  and Unhide for the rows they apply to, and Select Group with Select Siblings
  or Select Children on grouped rows. A hidden window keeps its state, stays in
  the list at half opacity and returns when viewed or unhidden.
- The gap between the two Home panes is a splitter; its position persists as
  `window_list.split` (share given to Recent Files, 0.15–0.85).

**Toolbars — 2026-11-28** ([`toolbars-20261128.md`](../evidence/toolbars-20261128.md)):
button lists follow the built-in definitions recovered from the reference
executable. Home shows Getting Started, Home (New Script, New Julia Script,
Query Builder, Open Database Table, Search), the current-table list, and Data
Table (Data Filter, Tabulate, Graph Builder, Distribution, Fit Y by X, Fit
Model, Recode). Commands QingFeng lacks are drawn disabled.

**Main menu bar — 2026-12-05** ([`menus-20261205.md`](../evidence/menus-20261205.md)):
all 15 built-in menu tables, window-class menu bar filters
(`includeTopLevelMenu`), and per-item visibility rules (`includeItem`)
govern menu visibility across window classes (`Home` hides `Edit`/`Rows`/`Cols`;
`Script`/`Log` keeps `Edit` and hides `Rows`/`Cols`; `Data`, `Report`, and DOE
windows show all 12 menus). `File` includes `Connect To > ODBC` (`Query Builder`
wired to the database dialog, `Open Database Table`, `Save Table...`),
`Connect To > Historian`, and `Internet Open...` cascades, with QingFeng/Script
branding throughout. `Edit` filters Data/Dialog vs Report vs Script commands
(`Copy As Text`, `Capture to Notebook`, `Properties`, script-editor commands)
and completes the 9-item `Search` cascade. `Analyze` renames `Consumer Studies`
to `Consumer Research`. `View` adds context-gated `Associated Data` (wired to
focus the data table), `Thumbnail Panel` (Data Table), and `SAS Log`/`SAS Output`
(Script/Log). `Window` hides `Redraw`/`Set Title` on `Home`, adds `Arrange With
Data Table` on Reports, renames `Show` to `Reveal`, and wires `Close All`,
`Minimize All`, `Restore All`, `Hide`, and `Unhide` (`Unhide All` plus hidden
window entries). `Format` (App Builder) and `Project` (inside a Project) remain
documented in evidence and are not shown because QingFeng has no App Builder or
Project container window yet.

**Startup, precompilation and system image — 2026-12-06**
([`startup-sysimage-20261206.md`](../evidence/startup-sysimage-20261206.md)):
`_desktop_operation` uses table-driven dispatch and normalizes requests to
`DesktopObject` once at `desktop_dispatch`, cutting `QingFeng.so` from 46–61 MiB to
5.8 MiB and `using QingFeng` from 0.48–1.14 s to 65–68 ms while moving heavier
precompile workloads into `ext/graph_data_filter_precompile.jl`. `desktop/src/engine.rs`
uses `jlrs`'s `local-rt` (`start_local` + `WithStack` + GC-safe channel receive)
and triggers precompiled `desktop_preload!()` only when the request queue goes
idle after the first reply (5–7 ms). `desktop_build.py` omits `cwd` from the
Julia probe key unless `juliaup.json` defines directory overrides. Installed
desktop shortcuts launch the `--release` binary (14 MiB vs 93 MiB debug; 5×
faster offscreen GUI/font rendering). `scripts/sysimage/build.jl` enables Julia
1.13 `compress_sysimage=true`, includes vendored `JlrsCore`, and strips DWARF
debug sections.

**Custom Design → Simulate Responses — 2026-11-28:** Distribution is Normal
(with Error Std.), Binomial (with N) or Poisson. `custom_design_table` takes
`simulation_distribution` (`normal`/`binomial`/`poisson`) and
`simulation_trials`; binomial adds a `<response> N Trials` column. The links
(logit, log) are Inferred: the reference's formula builder was not readable.

**Status bar — 2026-11-27, same source:** status text at the left. Every
window except Home has a Home button at the right edge; report windows with a
loaded table also have View Associated Data, outermost. The data table's
navigation strip no longer carries its own Home button.

Home's duplicate folder/settings controls have been removed per the latest
screenshot request; the Window List retains one settings gear. Evidence:
[`grid-batch-and-row-delete-20261106.md`](../evidence/grid-batch-and-row-delete-20261106.md).

Cells commit through Julia's existing conversions: blank means missing, numeric
columns require a valid number, formula columns reject direct edits. With
`grow: true`, expansion and formula refresh are staged before publication;
invalid input leaves row count unchanged and restores the editor. The default
`grow: false` preserves existing-row-only protocol behavior. Expansion records
`Add Rows` followed by the cell assignment. Cell-edit script recording uses
`:Col[row] = value;` or
`:Name( "Two Words" )[row] = value;` and replays through P5. Row-state, sort,
rename and delete replay remain deferred. `.qf` opens use `load_table`
explicitly so Arrow files do not enter the generic text-import fallback.

UI requests are queued in order. An active cell edit commits before sorting,
paging or saving; rejected edits restore the entered value and cancel dependent
actions. New/open/sample, closing a table and quitting check for unsaved changes
after pending mutations complete. Save/discard/cancel preserves the current
document on cancellation or save failure. Native Save reuses the last successful
`.qf` destination; file-picker overwrite confirmation applies only to the
selected path. Export has its own format-aware picker and preserves the native
save path and dirty state. Revert asks before discarding unsaved changes.
Script errors conservatively mark a remaining table as changed because earlier
statements may already have mutated or created it. Scripts replacing a table
clear the old destination before a later Save can run.

Row-number and column-header drags show a range while the pointer is down.
Releasing a row drag submits one `select_row_range` request (including reverse
ranges); releasing a column drag updates the local column set and sidebar
count. Ctrl/Cmd adds a drag range, Shift-click extends from the anchor. Column
context deletion consumes the selected set when invoked on a selected header.
Column borders retain their resizing behavior.

**Custom Design.** DOE → Custom Design opens an independent window even without
an active table. The supplied `实验设计-定制设计.mp4` establishes Responses,
Factors, Model, Alias Terms, Make Design, Design Evaluation and Output Options.
Responses support goals, limits, importance, detection-limit metadata and units;
continuous, categorical and discrete numeric factors have editable levels and
batch addition. Continue validates the specifications in Julia, returning minimum
and recommended run counts. Model macros, powers and selected-term crosses feed
the existing D/I coordinate-exchange engine. Seed, starts and run count are editable.
Preview preserves the active table. Power, conditional prediction-variance curves,
FDS, estimation efficiency, correlation colors and D/G/A diagnostics use Julia
values. Average prediction variance integrates the uniform independent region;
FDS uses 2,048 deterministic sample points. See the evidence file for limitations.
Make Table uses the existing save/discard/cancel protection and supports run
ordering, X-matrix columns and a run-order column. `.qf` retains the specification,
output settings and DOE Dialog / Model scripts. Unspecified response limits are
stored as JSON null, not NaN. The November 10 update adds natural-unit linear
inequalities and disallowed combinations, fixed center points and complete extra
replicates, per-parameter anticipated coefficients and editable anticipated
responses (least-squares projection onto the model), conditional variance settings,
alias-matrix display, and seeded model-response simulation. Three run-count choices
are available: minimum, recommended and user specified. Back preserves the model;
factor removal drops affected terms and clears constraints whose meaning changed.
Clicking a saved table's DOE Dialog restores its editor without rerunning its script
or replacing measured data. Constrained-region I optimization and variance/FDS use
2,048 uniform feasible-region samples; very narrow regions fail explicitly.
Center points currently require all-continuous factors. Hard-to-change factors,
blocking, covariates/candidate-file import, mixture and constraint scripts remain
disabled. Extension settings are restored through table metadata, not general JSL
script replay. Evidence: [`custom-design-complete-20261110.md`](../evidence/custom-design-complete-20261110.md).

**Easy DOE.** DOE → Easy DOE opens an independent native window with guided and
flexible modes and seven pages: Definition, Model, Design, Data Entry, Analysis,
Prediction and Report. Response goals/limits/units and continuous, categorical,
or discrete numeric factors feed the existing Julia D/I design engine. Main
effects, pairwise interactions and response-surface models are available.
Recommendations use twice the parameter count (at least two error degrees of
freedom). Preview and measured
data are isolated from both the current document and Custom Design.

Flexible Mode includes count/type controls for adding responses and factors in
batches, with each batch forming one undo step. The Design page accepts factor
cell edits and synchronizes coded rows, Pattern, diagnostics and the response
entry table, preserving measurements and invalidating fitted results. Invalid
values remain as retryable drafts. Temporarily singular designs remain editable
and reloadable, with an explicit message and no obsolete diagnostic values.
See [design editing verification](../evidence/easy-flexible-edit-20261109.md).

Response and design cells commit on Enter or focus loss (including Tab); failed edits remain retryable.
Loading responses from the current table requires matching factor settings,
row count and run order before any values are copied. Analysis uses the selected
model and measured values, rejects insufficient/rank-deficient fits, and returns
ANOVA, coefficient intervals and effect tests. Prediction reports the fitted
mean and its 95% confidence interval. Export Data uses save/discard/cancel
protection and preserves the specification, data, analysis text and scripts in
`.qf`. Report text can be copied. Simulation, automatic response optimization,
the reference's partial-interaction screening model and reopening a saved table
directly into the wizard are not implemented. See
[`easy-doe-and-case-20261107.md`](../evidence/easy-doe-and-case-20261107.md).

**Legacy binary table import.** Open accepts the verified uncompressed format-7
Float64/UTF-8 subset, importing rows, columns, and table scripts; a native `.qf`
save/reopen preserves them. Formula source is retained as metadata and cached
values are displayed. Import Notes explains that imported row states are not
automatically applied and cached formulas do not recalculate. Long numeric cells
use compact display text with the raw value on hover; editing/copying retain full
precision.

**Launcher.** `platform_roles`, `platform_display_name` and `platform_defaults`
provide presentation metadata; the dispatcher and platform kernels enforce role
counts/types and model validation. Selecting columns and assigning/removing
roles is implemented. The generic DOE launcher retains its full-factorial
default; Custom Design has its own window and typed workflow described above.
Other per-platform options and detailed layout refinement remain open.

**Reports, log and scripts.** The report window shows collapsible outline nodes,
tables and CairoMakie PNG plots, with copyable text. The log displays the read-only
session script/output; Edit Session Script creates an independent JSL document.
File > Save Session Script saves that recording. File > New > Script (Ctrl+T)
or Julia Script (Ctrl+Shift+Y) creates an independent native editor with its own
text, path, output/error and save/discard/cancel state. Open accepts `.jsl` and
`.jl`; Ctrl+S saves and Ctrl+R runs. Quit checks each dirty script after the table
save guard. Closing a running script window does not cancel its computation.

**Settings.** English is the default; File > Preferences > General also offers
Simplified Chinese. Apply/OK validates and persists changes, Cancel discards
unapplied drafts, and resets are staged until applied. Implemented settings:
locale, interface scale and font size, script font size/line numbers, startup
log, column statistics, log wrapping and default directory. The category list
follows the recording; unimplemented categories are disabled. Scale accepts
representable finite positive values without fixed bounds. Ctrl+Plus/Minus uses
QingFeng's own unclamped handlers, and Ctrl+0 restores 100% even during dialogs.
Data, existing report content and external diagnostics retain their own language.

Recent files remain newest first, deduplicated, capped at 15. Sample Index lists
supported `.qf` example tables.

## 5. Verification record

The 2026-11-07 native jlrs conversion passed 843 root Julia assertions, 25
fresh-process startup assertions, 57 default Rust tests and all five embedded
Julia tests run individually (four existing desktop workflows plus the native
value/GC regression). See [native bridge verification](../evidence/native-jlrs-20261107.md)
for the interface change and reproduction commands. The table below records
the earlier frontend migration.

The existing root Julia bridge suite covers paging, editing/conversion errors,
cell-edit recording/replay, platform launch roles, report tree/PNG rendering,
file saves, recent files and row/column operations. New desktop-dispatch coverage
adds native request validation, native `.qf` reopening, Unicode and comma-containing
column names, defaults/role validation, edits/row operations, report invalidation,
plot reuse, script execution and error recovery.

| Check | Migration record |
| --- | --- |
| Existing root bridge tests | 206/206 passed in the combined 2026-11-06 run |
| Desktop-dispatch tests | 322/322 passed; combined Julia count 528; includes blank-cell growth, rejected inputs, persistence and paging |
| Text export regression | 8 targeted checks passed for delimiter/quote/newline/Unicode headers |
| Rust regression tests | 33/33 passed; includes typed entry/navigation, rejected-edit protection for automatic columns, and responsive sidebar proportions |
| Fresh-process startup regression | 26/26 passed; unloaded optional dependencies, clean cached state, basic/native/CSV operations and late plotting/Excel calls from one task |
| Rust build / formatting | Offline locked build and `cargo fmt --check` passed |
| Embedded-runtime smoke | Passed through the default launcher and project caches, with no custom depot override |
| egui offscreen rendering | Current compact grid, click/type/Enter through Julia, native save/reopen, automatic columns/Tab, and opaque 300% drag frames; `.runtime/visual-compact-grid/` |
| Native-window interaction | Not verified: this sandbox cannot connect to the desktop Wayland/X11 session |
| Historical full Julia suite | 3680 assertions passed on 2026-11-05, before this migration |

The `--smoke-test` executable path exercises actual embedded Julia startup,
empty table creation, Julia script/output, sample loading, a numeric cell edit,
Distribution, report/table/PNG output, cached plot reuse, invalid-edit recovery,
native save/revert and separate CSV export. It complements headless Julia tests
and does not itself validate native-window layout or interaction. Window checks
must separately cover Home, open/new table, role launch, report and log behavior.
Current offscreen previews are reproducible under `.runtime/visual-video/` by
passing that directory to `--render-check`. They verify egui drawing and the exercised menu input; they do
not establish native focus, window decorations, clipboard or close-event behavior.

## 6. Remaining work and legacy frontend

P8 remains open. The migration does not mark these deferred features complete:

- Multiple independently retained table/report sessions and analysis cancellation.
- Current table/report/DOE screenshot refinement, complete per-platform option
  dialogs, drag-and-drop polish and platform presets.
- Comprehensive Tables/Cols/Edit/Graph dialogs, column-header graphs, Markers /
  Colors, interactive filters and linked plot selection.
- Full Query Builder, ODBC/server/Historian UI, Python/R interop, document editors
  beyond Julia/JSL, multi-file import, publishing, printing, comprehensive
  preferences and shell thumbnails/previews.
- Add-in installation/menu registration/`$ADDIN_HOME` and app execution.
- Session-script replay for row-state, sort, rename and delete messages.

The Quick Start tip window remains omitted by the user's prior choice. Plot zoom
and general export controls are not a complete interactive graph system.

### Fit Model 规格与报告

Fit Model 使用独立模型规格窗口；添加、交叉、宏、删除、运行及模型规格红三角的保存设置已接通。保存设置与运行分别对应 `fit_model_save` / `fit_model_run`，源数据和恢复设置通过 `fit_model_source` 获取。

标准最小二乘报告呈现拟合组／响应／整体模型和横向效应杠杆图。OutlineNode 的可选 `meta` 提供布局契约；效应汇总保留内部索引与 FDR 原始数据。`fit_model_delete` 只重新拟合选中响应并保留其他响应，`fit_model_source(from_report=true)` 从当前报告恢复规格。
