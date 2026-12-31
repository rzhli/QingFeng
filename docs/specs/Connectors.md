# Connector and integration layer (P7) — `QFConnectors`: text, Excel, SQLite, HDF5, Parquet, databases, automation

P7 adds the packages the reference ships around its data readers: Excel,
SQLite and HDF5 import, database connectivity (PostgreSQL / ODBC), an
export side for delimited text and Parquet, and the external automation API
(build plan L1 tail + L6). Delimited-text *import* already lives in
`QFData` (P1); this layer mirrors the reference's dialogs and script
settings, and turns every operation into recorded script so a driven session
stays replayable. Where the installed tree is silent the choice is marked
*Inferred*; the Python / R bridges are deferred by user decision
(2026-11-03, reasons below).

## 1. Evidence (Observed, from the vault)

- **Excel**: the `.xlsx` samples under `Samples/Import Data/`; the string
  table documents the open methods (Open All Sheets / Select Individual
  Worksheets / Use Excel Wizard) and the `Create Excel Workbook` export
  (multi-table worksheets, sheet-name constraints). Quirk: a sample
  (`Restaurant Tips.xlsx`, 158 rows, 1106 cells) carries no `r` attribute on
  its `<row>` / `<c>` elements — readers that key on it fail — so the file
  is repacked with the attributes inserted before parsing.
- **SQLite**: dialog vocabulary "Open SQLite Database" / "Create a SQLite
  database file from the data in the table" in the string table.
- **HDF5**: "Import HDF5 Tables" (with a 50+ pages prompt and 3-dimension /
  column-count limits); backed by `HDF5.jl`.
- **Databases**: PostgreSQL and ODBC data connectors (double-quoted
  identifiers, lowercase names, `ORDER BY RANDOM() LIMIT n`).
- **Parquet**: write-only convenience via `Parquet2.jl`.
- **Automation**: object-model API (`Application`, `OpenDocument`, `RunScript`,
  `RunScriptFile`, `GetDataTable`, `SetCellVal`, `NewColumn`, `SetColumnType`,
  `SelectRows`, `SaveAs`, `Quit`) for programmatic control.

## 2. Decisions (Inferred unless noted)

- **Packages** (user decision 2026-11-03): XLSX.jl, SQLite.jl, HDF5.jl,
  Parquet2.jl, DBInterface with **ODBC.jl** for the ODBC family and
  **Postgres.jl** for PostgreSQL (LibPQ.jl rejected — poorly maintained).
  `QFConnectors` (uuid `...1008`) depends on `QFCore`, `QFData`,
  `QFPlatforms` and `QFScript`: the automation model drives platforms
  and the script interpreter, so this layer sits above them.
- **Parquet export only** (user decision 2026-11-03).
- **Python / R deferred** (user decision 2026-11-03): the local Python is
  3.14.9 without numpy/pandas; R is not installed. The bridges
  (PythonCall.jl / RCall.jl) resume in a later pass.
- **Excel semantics**: blank cells read as `missing`; Excel numerics are
  Float64, so round trips compare by value; sheet names on write are
  truncated to 31 characters, `[ ] : * ? / \` replaced with `_`, and
  deduplicated.
- **SQLite**: parameters use `?`; NULL becomes `missing`; `read_sqlite`
  defaults to the first table; type map TEXT / INTEGER / REAL.
- **HDF5** (*Inferred*): a 1-D dataset becomes one column, a 2-D dataset
  rows × columns; unnamed columns are `Column j`; one dataset per read.
- **Databases**: one connection per session —
  `db_connect(:postgres, dsn; user, password, read_timeout)` or
  `db_connect(:odbc, dsn; user, password)`. For PostgreSQL, `read_timeout`
  limits each wait for reply data in whole seconds, not the total query time.
  Omitting it inherits the connection string or URI setting (unlimited if
  unset); `0` explicitly disables the limit. In Open/Save Database, enable
  **Override DSN** to set it for listing, opening and saving tables. Allow
  time for server-side cancellation, e.g. `statement_timeout=30000` (ms)
  with `read_timeout=40` (s). On timeout the driver closes the connection
  and raises `08006`; verify the outcome of a write before retrying.
  Postgres.jl speaks the v3
  extended protocol with `$n` placeholders, ODBC.jl expects `?`; the writer
  picks per driver. `db_tables` reads `information_schema`; identifiers are
  double-quoted. Tests: the PostgreSQL testset runs live against the locally
  installed server (`QF_TEST_POSTGRES_DSN`, default
  `host=127.0.0.1;port=5432;user=postgres;password=postgres;dbname=postgres`),
  ODBC is compile-checked only (no drivers/DSNs on this machine).
- **Automation**: the COM transport is Windows-only and is not replicated;
  the object model is the same design in Julia — an `Application` owns the
  open documents and one scripting environment. `open_document` picks a
  reader by extension (`.xlsx` / `.xlsm`, `.sqlite` / `.sqlite3` / `.db`,
  `.h5` / `.hdf5`, else the `QFData` reader for `.qf` and delimited
  text), makes the table current and records `dt = Open( ... );`. `run_jsl`
  returns the last statement value and records every report it produced, so
  `export_script` reproduces a driven session; `launch_platform` is the
  `IAutoAnalysis` counterpart. `visible` is accepted for parity and has no
  effect. A small RPC for cross-process driving is deferred.

## 3. API

- Delimited text export: `write_csv(dt, path; end_of_field = ",", headers = true, end_of_line = "\n", missing = "")`
  (mirrors `Export Settings( End Of Field( ... ), Export Table Headers( ... ) )`).
- Excel: `read_excel(path; sheet = 1, headers = true, column_names = nothing)`;
  `write_excel(dt, path; sheet_name = nothing)` and
  `write_excel(path, tables; sheet_names = nothing)` for multi-table workbooks.
- SQLite: `list_sqlite_tables(path)`, `read_sqlite(path; table = nothing)`,
  `write_sqlite(dt, path; table = "", replace = false)`.
- HDF5: `hdf5_datasets(path)`, `read_hdf5(path; dataset = nothing, column_names = nothing)`.
- Parquet: `save_parquet(dt, path)`.
- Databases: `db_connect(kind, spec; user, password, read_timeout = nothing)`, `db_close(conn)`,
  `db_tables(conn)`, `db_readtable(conn, sql; name = "Query")`,
  `db_write_table(conn, dt, name; replace = false)`.
- Automation: `Application()`; `open_document(app, path)` returns an
  `AppDocument`; `n_documents`, `documents`, `get_document`,
  `current_document`, `set_current_document!`, `close_document!`;
  `get_data_table` (document and application), `get_cell`, `set_cell!`,
  `add_column!` plus `column` / `column_names` / `n_rows` / `n_cols`
  methods on `AppDocument`; `save_as(doc, path)` (the extension picks the
  writer); `run_jsl`, `run_jsl_file`,
  `launch_platform(app, name; roles, options)`, `export_script`, `quit!`.

## 4. Tests

`packages/QFConnectors/test/runtests.jl` — Reference
`.xlsx` samples read (vault-guarded) and Excel / SQLite / HDF5 / Parquet
round-trip synthetic fixtures (values compared with `isequal`, `missing`
included). The QFConnectors CI job runs the round trip and a `pg_sleep`
read-timeout check against PostgreSQL 17. Supplying `QF_TEST_POSTGRES_DSN`
makes a failed connection a test failure; without it an unavailable local
server is skipped. The ODBC path is compile-checked.
The automation testset drives a whole session: open → edit cells and add a
column → `run_jsl` arithmetic and recorded-report replay → `launch_platform`
→ `save_as` round trips (`.qf`, `.csv`, `.xlsx` via extension dispatch) →
multi-document switching → `export_script` → `quit!`.

## 5. Deferred

- Python interop (`PythonCall.jl`) and R interop (`RCall.jl`) — user
  decision 2026-11-03 (environment reasons above).
- The COM transport and the small RPC for the automation API.
- A read-only legacy binary table importer.
- Snowflake / SAS connector specifics beyond the ODBC path.
