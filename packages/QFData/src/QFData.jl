"""
    QFData

Data layer: `Column`, `DataTable`, row state, modeling types, column
properties, text import, table operations and the native `.qf` table
format. This is the package that owns what a QingFeng data table *is*;
statistics and platforms read it but do not define it.
"""
module QFData

using Arrow
using CSV
using CodecZlib
using DataFrames
using JSON
using Printf
using Random
using SHA
using Statistics

include("columns.jl")
include("rowstate.jl")
include("table.jl")
include("io_import.jl")
include("io.jl")
include("io_text.jl")
include("io_jmp.jl")
include("io_qf.jl")
include("operations.jl")
include("formula/lexer.jl")
include("formula/parser.jl")
include("formula/evaluator.jl")
include("formula/functions.jl")
include("formula/api.jl")

export Column, ColumnProperty,
       ValueLabels, Formula, SpecLimits, Units, Notes, ValueOrder, ValueColors,
       Coding, DesignRole, ResponseLimits, DESIGN_ROLES, RESPONSE_GOALS,
       DataTable, TableScript, source_script,
       RowStates, row_states, selected_rows, excluded_rows, hidden_rows,
       labeled_rows, n_selected,
       add_column!, delete_columns!, column, column_names, has_column,
       n_rows, n_cols, to_dataframe, from_dataframe,
       modeling_type, data_type, set_modeling_type!, set_property, set_property!,
       get_property, has_property,
       read_table, read_jmp, sample_table, table_preview,
       TextImportOptions, import_settings_script, resolved_data_starts,
       save_table, load_table, QF_FORMAT_VERSION, QF_EXTENSION,
       select_where!, set_selected!, select_rows!, invert_selection!,
       clear_selection!, exclude!, hide!, label!,
       set_name!, add_rows!, delete_rows!, move_rows!, rename_column!, sort_rows!,
       subset_table, concatenate, concatenate!, stack_table, split_table,
       transpose_table, join_tables, summarize, missing_data_pattern,
       update_table!, compare_tables, anonymize_table,
       parse_formula, evaluate_formula, add_formula_column!, refresh_formulas!,
       list_formula_functions, normalize_name,
       tokenize, Token, lookup_formula_function,
       column_kind, column_kinds, numeric_columns, categorical_columns,
       url_to_path

end # module
