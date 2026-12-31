# Document layer (P6) — `QFDoc`: journals, projects, workflows, notebooks, apps, add-ins

QingFeng supports five document families beside data tables: journals
(`.qfjrn`), projects (`.qfprj`), workflows (`.qfflow`), notebooks
(`.qfnb`), plus packaging formats for add-ins (`.qfaddin`) and the
Application Builder (`.qfapp`). Most document families are stored as plain
script-dialect text (except the add-in and packed project, which are ZIP
archives), so the P5 parser handles reading. `QFDoc` gives each family a
model, a reader, a writer, and round-trip tests.

## 1. Document Grammars

- **Journal** (`.qfjrn`, UTF-8): a serialized display tree whose
  segments are separated by U+2028; the separator doubles as an *omitted
  comma* (it may stand for `,`, or for nothing after an opening bracket),
  and the document contains several top-level box roots, not one. Box
  types: `TextEditBox`, `tFrameBox`, `ListBox`,
  `OutlineBox` (`open(0), title("..."), closeOrient(1), sub( ... )`),
  `ButtonBox`, `ScaleBox`, `PictureBox`, `BorderBox`,
  `ParallelScaleBox`, `OwnerBox`. Pictures are
  `PictureBox(sub(PictBox(picture(size(w,h), png(nbytes, "chunk",
  "chunk", ...)))))` where the decoded payload is a zlib stream of the PNG.
  Inside strings U+2028 becomes a line break; `\"` / `\\` / `\!x` escapes occur.
- **Project** (`.qfprj`): `New Project( Run Script( Open( "$SAMPLE_DATA/…",
  Set Window ID( "a9d8…" ) ); … ), Set Layout( H Splitter Box(
  <<Set Sizes( {0.48, 0.52} ), V Splitter Box( … Tab Page Box( Title( "…" ),
  Window ID( "…" ) ) … ) ) ) )`. Tables are referenced by path (not
  embedded). ZIP-packed projects store the document text in `project.jsl`
  alongside `contents/`.
- **Workflow** (`.qfflow`):
  `Workflow( Names Default To Here( 1 ), Show_Action_History( 0 ),
  Run_On_Open( 0 ), Allow_Data_Prompting( 1 ), References( Ref_Table(
  Ref_Table_Name( … ), Ref_Mode( "If Necessary" ), Ref_Columns(
  Ref_Column( Ref_Column_Name( … ), Ref_Mode( … ) ) ) ) ), Assets( Asset(
  Asset_Name( "$TEMP/…" ), Asset_FileName( … ), Asset_Data( <base64> ) ) ),
  Export_Configs( Config( Paths, Presentation_Mode( 0 ) ) ), Steps(
  Workflow_Step( Type( "Script" ), Display_Name( … ), Notes( … ),
  ID( … ) / Time_Updated( … ) or Time_Added( … ), Script( "\[ … ]\" ),
  Event_Handlers ), Workflow_Group( Workflow_Step( Type( "ForEach" ),
  Source_ID( … ), … ), … ) ) )`. Step bodies use the `\[ … ]\` literal
  string form (with embedded quotes and newlines).
- **App** (`.qfapp`): `QF App( Set Name( … ), Set Description( … ),
  Auto Launch( 1 ), … , Parameters` (bare, or `( { "yVar", "Y", 1, 99,
  "Numeric", "Continuous" } )`), `Tables( DataTable1 = GuiTable( Set Path(
  "$SAMPLE_DATA/…" ), Set Label( … ), Set Location( "Current Data Table" ),
  Set Invisible( 0 ) ) ), Thumbnail( New Image( Char To Blob( "<base64>",
  "base64compressed" ) ) ), <module tree: `Name = Outline Box( … )`
  assignments with `<<` setters, `Initialize( … )` blocks, `Script( "\[ … ]\" )`,
  `Allocate( … )`>`).
- **Add-In** (`.qfaddin`): a ZIP with
  `addin.def` (`id="..."` / `name="..."`),
  `addin.qfcust` (menu customisation XML),
  the script and the icon.
- **Notebook** (`.qfnb`): a block-sequence document supporting New Notebook,
  Capture to Notebook, blocks with an embedded log, run-all, section numbers,
  reorder, and export to script or workflow.

### Teaching journals (`.jrn`)

Use **File → Open** with a JMP text journal. Expand **Teaching statistics
through pharma cases → 1. Is the process stable?** and click **Tablet
Production.jmp**. Browsing does not replace the current table. Clicking a
table button imports a new, unsaved table; use **Save As** to keep a `.qf`
copy. The original journal remains read-only.

There are two distinct analysis paths in this lesson:

- For the paired charts, choose **Control Chart**, put **Dissolution** in Y,
  leave X and Phase blank, and use Auto or IMR. Leave capability enabled.
  Column Info → Spec Limits has only **LSL = 70**. The optional specification
  line is independent of the statistical control limits. For the 90 rows,
  14 observations fall below 70 even though they are inside the individual
  control limits. The observed percentage counts strict violations, not
  points on a limit.
- The table script **Exploration → Control Chart and Distribution** uses
  **Disso** with **API Lot No** as labels, explicitly supplies LSL = 70,
  requests a normal probability plot and disables the second Shewhart chart.
  Its single chart is intentional.

Within sigma defaults to the mean successive absolute difference divided
by `2 / sqrt(π)`; overall sigma is the sample standard deviation. Stability
index is overall divided by within. Both expected percentages assume normal
data. One-sided capability intervals use noncentral t inversion, with
moment-matched effective degrees of freedom for overlapping two-point moving
ranges. This approximation need not reproduce another application's rounding.

`journal_catalog(path)` reads sections, text and table buttons without
executing JSL, following web links or decoding pictures. Pass the selected
`catalog.sources[index]` to `journal_table` to import numeric/character
columns with literal values. Localized names prefer English to keep column
references consistent. Table scripts are stored, not automatically run;
only the supported script subset can be replayed. Formula expressions are
retained as text, and cells with no saved values remain missing. Only the
recognized palette and marker codes are mapped, not arbitrary row-state
encodings, custom colors, filter views or the original page layout.

## 2. Decisions (Inferred where the tree is silent)

- **Package `QFDoc`** depends on `QFCore` / `QFData` / `QFScript`
  plus **`CodecZlib` and `ZipArchives`**, chosen from presented options on
  2026-11-03 (both were already in the dependency graph, so adopting them
  needed no downloads). `CodecZlib` decodes the journals' zlib picture
  streams; `ZipArchives` reads/writes add-in packages and the zip-packed
  project. `Base` in Julia 1.13 exposes no libdeflate / zlib entry points,
  which is why a library is needed at all.
- **File extensions are QingFeng-branded**:
  `.qfjrn`, `.qfprj`, `.qfflow`, `.qfnb`, `.qfapp`, `.qfaddin`.
  The *grammar* mirrors the observed text dialects, with our header comment
  (`// QingFeng journal` style) replacing the reference version header.
- **Journal model**: `Journal` = ordered items; each item is a `ReportNode`
  (any platform report's root), a `TextNode`, a `PictureNode` (decoded PNG
  bytes) or an `OpaqueNode` (re-parseable source text of a box outside the
  modeled subset); `append!` accepts reports, nodes and strings. Reading
  normalizes U+2028 (comma insertion / statement breaks, with in-string
  conversion to newlines), accepts several top-level roots and any mix of
  glued `)sub(` siblings. Writing re-compresses pictures with
  `CodecZlib.ZlibCompressor` and emits `png( <decompressed size>,
  "<base64>" )`; `OpaqueNode`/`PictureNode` `show` methods truncate so
  diagnostics stay short.
- **Project model**: `Project` = named tables (path + window id) plus a
  layout tree (`SplitterBox` / `TabBox` / `TabPageBox` / `OpaqueLayout`);
  statements inside `Run Script` other than `Open` are kept verbatim in
  `extra_script`, and unknown top-level arguments (`Set Bookmarks( … )`,
  `Size( … )` …) in `extra_project`. `load_project` reads the `project.jsl`
  entry of zip-packed containers.
- **Workflow model**: `Workflow` = four flags + `references` +
  `assets` (decoded bytes) + `steps` + `extra` (e.g. `Export_Configs`);
  `WorkflowStep` carries type / display name / notes / id / source id /
  time key + value / script / extra / children (a `"Group"` step with
  children represents `Workflow_Group`). Writing emits `\[ … ]\` literals
  for step bodies. `run_workflow` executes the `"JSL"` steps through one
  shared `ScriptEnv`; group children run once and assets are not
  materialized (*Inferred*: the reference's ForEach semantics belong to the
  P8 desktop).
- **Add-In model**: `AddIn` = `id` / `name` / `files` (every non-directory
  entry name → bytes, verbatim). `save_addin` regenerates `addin.def` from
  the fields and stores the rest unchanged; `addin_commands` returns
  `(name, caption, action)` triples with a regex view over
  `addin.qfcust` (installing menus and resolving `$ADDIN_HOME` is P8).
- **App model**: `AppSource` = name / description / header `settings`
  (re-parseable text) / `Parameters` text / `tables` (`AppTable` with
  pretty `Set …` props) / `thumbnail` bytes / `body` (the module tree as
  re-parseable opaque text). The thumbnail takes only the first
  `Char To Blob` argument, filters to the base64 alphabet and drops the
  reference's one-flag-character prefix when the length says so
  (`length % 4 == 1`); the `"base64compressed"` marker is read but not
  re-emitted. Execution is P8.
- **Notebook model** (*Inferred*, no sample): `Notebook` = title + ordered
  `NotebookBlock`s (`:script` / `:text` / `:report`) with a rendered
  `output` snapshot; the format is our text grammar
  `Notebook( "title", Block( kind, "source", "output" ), … )`.
  `run_all!` evaluates `:script` blocks through `run_script` in one shared
  environment; `notebook_script` joins the script blocks.
- **Script-layer additions** (shared lexer / parser; all additive, formula
  mode unchanged): `\[ … ]\` literal strings, C-style `\"` / `\\` inside
  strings, `::` / `|=` / `|/=` / elementwise `:+ :- :* :/ :^`, postfix
  backtick transpose, `:Name( "…" )` quoted columns, postfix application
  `f( … )( … )` (see `docs/specs/Script.md` §1 "P6 additions").

## 3. API (exports)

- Journals: `Journal`, `PictureNode`, `OpaqueNode`, `journal_text`,
  `journal_from_text`, `save_journal`, `load_journal`, `journal_catalog`,
  `journal_table`.
- Projects: `Project`, `ProjectTable`, `ProjectLayout`, `SplitterBox`,
  `TabBox`, `TabPageBox`, `OpaqueLayout`, `add_table!`, `project_script`,
  `project_from_text`, `save_project`, `load_project`.
- Workflows: `Workflow`, `WorkflowStep`, `WorkflowAsset`,
  `WorkflowRefTable`, `WorkflowRefColumn`, `workflow_text`,
  `workflow_from_text`, `save_workflow`, `load_workflow`, `run_workflow`,
  `workflow_steps`.
- Add-ins: `AddIn`, `load_addin`, `save_addin`, `addin_definition`,
  `addin_commands`.
- Apps: `AppSource`, `AppTable`, `app_text`, `app_from_text`, `save_app`,
  `load_app`.
- Notebooks: `Notebook`, `NotebookBlock`, `add_block!`, `run_all!`,
  `notebook_script`, `notebook_text`, `notebook_from_text`,
  `save_notebook`, `load_notebook`.

## 4. Tests

`packages/QFDoc/test/runtests.jl` covers synthetic round trips for Journal,
Project, Workflow, Dashboard/App templates, and Notebook.

## 5. Deferred (also in ROADMAP P6)

- Add-In install/uninstall lifecycle, menu registration and
  `$ADDIN_HOME` resolution (P8 desktop).
- Application execution (windows, modules, data binding; P8); the P6 model
  is parse/emit plus field access.
- Workflow loop semantics beyond "group children run once" and asset
  materialization for new files (the samples' assets round-trip).
- `.ipynb` load and Python export (P7 connectors); `.jrp` (no sample — the
  format is dropped per the reference-only scope).
- Exact byte-level journal fidelity beyond the observed box subset (unknown
  boxes are preserved as opaque, re-parseable text).
