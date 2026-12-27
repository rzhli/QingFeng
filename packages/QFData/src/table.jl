# ---------------------------------------------------------------------------
# DataTable
# ---------------------------------------------------------------------------

"""
    TableScript(name, source)

A script stored on a table (table script or column script). Derived tables
carry their provenance as a script named `"Source"` (see
[`source_script`](@ref)); the interpreter arrives in P5.
"""
struct TableScript
    name::String
    source::String
end

"""
    DataTable(name; columns = Column[], table_variables, table_scripts,
              metadata, row_states)

A QingFeng data table: ordered columns, per-row state, table variables, table
scripts and metadata. All columns must have the same number of rows and
unique names; `row_states` (default: all-default) must match the row count.
"""
mutable struct DataTable
    name::String
    columns::Vector{Column}
    table_variables::Dict{String,Any}
    table_scripts::Vector{TableScript}
    metadata::Dict{String,Any}
    row_states::RowStates
end

function DataTable(name::AbstractString; columns::AbstractVector{<:Column} = Column[],
                   table_variables::AbstractDict = Dict{String,Any}(),
                   table_scripts::AbstractVector{<:TableScript} = TableScript[],
                   metadata::AbstractDict = Dict{String,Any}(),
                   row_states::Union{Nothing,RowStates} = nothing)
    cols = Column[columns...]
    n = isempty(cols) ? 0 : length(cols[1].data)
    rs = row_states === nothing ? RowStates(n) : row_states
    dt = DataTable(String(name), cols, Dict{String,Any}(table_variables),
                   TableScript[table_scripts...], Dict{String,Any}(metadata), rs)
    _validate!(dt)
    return dt
end

function _validate!(dt::DataTable)
    names = [c.name for c in dt.columns]
    allunique(names) ||
        throw(ArgumentError("Duplicate column name(s): $(join(_duplicates(names), ", "))."))
    lengths = unique(length(c.data) for c in dt.columns)
    length(lengths) <= 1 ||
        throw(ArgumentError("Columns have different lengths: $(lengths)."))
    n = isempty(lengths) ? 0 : lengths[1]
    length(dt.row_states) == n ||
        throw(ArgumentError("Row states cover $(length(dt.row_states)) rows; table has $n."))
    return dt
end

_duplicates(xs) = [x for x in unique(xs) if count(==(x), xs) > 1]

n_rows(dt::DataTable) = isempty(dt.columns) ? 0 : length(dt.columns[1].data)
n_cols(dt::DataTable) = length(dt.columns)
column_names(dt::DataTable) = [c.name for c in dt.columns]

function _add_column_group!(metadata, name, members)
    isempty(members) && return
    attrs = get!(metadata, "desktop_columns", Dict{String,Any}())
    groups = get!(metadata, "desktop_column_groups", Dict{String,Any}())
    order = get!(metadata, "desktop_column_group_order", String[])
    haskey(groups, name) || push!(order, name)
    get!(groups, name, Dict{String,Any}("collapsed" => false))
    for member in members
        get!(attrs, member, Dict{String,Any}())["group"] = name
    end
end

has_column(dt::DataTable, name::Symbol) = has_column(dt, String(name))
has_column(dt::DataTable, name::AbstractString) =
    any(c -> c.name == name, dt.columns)

"""
    column(dt, name) -> Column

Look up a column by name; throws `ArgumentError` when absent.
"""
function column(dt::DataTable, name::Symbol)
    return column(dt, String(name))
end
function column(dt::DataTable, name::AbstractString)
    for c in dt.columns
        c.name == name && return c
    end
    throw(ArgumentError("No column named $(name) in table $(dt.name)."))
end

Base.getindex(dt::DataTable, name::Symbol) = column(dt, name).data
Base.getindex(dt::DataTable, name::AbstractString) = column(dt, name).data

"""
    add_column!(dt, col) -> DataTable

Append a column, checking length and uniqueness.
"""
function add_column!(dt::DataTable, col::Column)
    has_column(dt, col.name) &&
        throw(ArgumentError("Column $(col.name) already exists in table $(dt.name)."))
    if !isempty(dt.columns) && length(col.data) != n_rows(dt)
        throw(ArgumentError("Column $(col.name) has $(length(col.data)) rows; " *
                            "table has $(n_rows(dt))."))
    end
    # The first column fixes the row count.
    isempty(dt.columns) && (dt.row_states = RowStates(length(col.data)))
    push!(dt.columns, col)
    return dt
end

add_column!(dt::DataTable, name::AbstractString, data::AbstractVector; kwargs...) =
    add_column!(dt, Column(name, data; kwargs...))

"""
    delete_columns!(dt, names) -> DataTable

Remove the named columns.
"""
function delete_columns!(dt::DataTable, names::AbstractVector)
    wanted = Set(String.(names))
    absent = setdiff(wanted, Set(column_names(dt)))
    isempty(absent) ||
        throw(ArgumentError("No such column(s): $(join(sort!(collect(absent)), ", "))."))
    filter!(c -> !(c.name in wanted), dt.columns)
    isempty(dt.columns) && (dt.row_states = RowStates(0))
    return dt
end

"""
    set_modeling_type!(dt, name, mt) -> DataTable

Change a column's modeling type in place.
"""
function set_modeling_type!(dt::DataTable, name, mt::Symbol)
    mt in MODELING_TYPES ||
        throw(ArgumentError("Unknown modeling type $(mt); expected one of $(MODELING_TYPES)."))
    for i in eachindex(dt.columns)
        if dt.columns[i].name == String(name)
            c = dt.columns[i]
            dt.columns[i] = Column(c.name, c.data, mt, c.data_type, c.properties)
            return dt
        end
    end
    throw(ArgumentError("No column named $(name) in table $(dt.name)."))
end

"""
    set_property!(dt, name, prop) -> DataTable

Attach a column property in place.
"""
function set_property!(dt::DataTable, name, prop::ColumnProperty)
    for i in eachindex(dt.columns)
        if dt.columns[i].name == String(name)
            dt.columns[i] = set_property(dt.columns[i], prop)
            return dt
        end
    end
    throw(ArgumentError("No column named $(name) in table $(dt.name)."))
end

"""
    source_script(dt) -> Union{String,Nothing}

The `"Source"` table script of a derived table — the statement(s) that
produced it — or `nothing` for an original table.
"""
function source_script(dt::DataTable)
    for s in dt.table_scripts
        s.name == "Source" && return s.source
    end
    return nothing
end

# Conversions ---------------------------------------------------------------

"""
    to_dataframe(dt) -> DataFrame

A plain copy of the data, dropping column metadata and row state.
"""
function to_dataframe(dt::DataTable)
    isempty(dt.columns) && return DataFrame()
    n = length(dt.columns)
    vecs = Vector{AbstractVector}(undef, n)
    names = Vector{String}(undef, n)
    @inbounds for j in 1:n
        c = dt.columns[j]
        vecs[j] = copy(c.data)
        names[j] = c.name
    end
    return DataFrame(vecs, names; copycols = false)
end

# Same, but aliasing the column vectors (read-only use inside operations).
function _frame(dt::DataTable)
    isempty(dt.columns) && return DataFrame()
    n = length(dt.columns)
    vecs = Vector{AbstractVector}(undef, n)
    names = Vector{String}(undef, n)
    @inbounds for j in 1:n
        c = dt.columns[j]
        vecs[j] = c.data
        names[j] = c.name
    end
    return DataFrame(vecs, names; copycols = false)
end

"""
    from_dataframe(df; name = "Untitled") -> DataTable

Infer modeling types from Julia column types.
"""
from_dataframe(df::AbstractDataFrame; name::AbstractString = "Untitled") =
    DataTable(name; columns = [Column(String(n), df[!, n]) for n in propertynames(df)])

column_kinds(dt::DataTable) = [Symbol(c.name) => column_kind(c) for c in dt.columns]
numeric_columns(dt::DataTable) =
    Symbol[Symbol(c.name) for c in dt.columns if column_kind(c) === :continuous]
categorical_columns(dt::DataTable) =
    Symbol[Symbol(c.name) for c in dt.columns if column_kind(c) === :categorical]

# ---------------------------------------------------------------------------
# Preview for front ends
# ---------------------------------------------------------------------------

# Function barrier: specialize once per column vector type and traverse each
# column contiguously in memory order instead of dynamically dispatching per cell.
function _fill_preview_column!(
    rows::Vector{Vector{String}},
    col_idx::Int,
    data::AbstractVector,
    first::Int,
    shown::Int,
)
    @inbounds for i in 1:shown
        v = data[first + i]
        rows[i][col_idx] = ismissing(v) ? "" : (v isa String ? v : string(v))
    end
    return nothing
end

"""
    table_preview(dt; maxrows = 500, offset = 0)

Stringified view of the first `maxrows` rows: `(columns, rows, total)`.
Missing values become empty strings.
Pass `offset` (0-based) to window the rows (grid pages); the returned
`offset` is the clamped window start."""
function table_preview(dt::DataTable; maxrows::Integer = 500, offset::Integer = 0)
    total = n_rows(dt)
    first = clamp(offset, 0, total)
    shown = max(0, min(total - first, maxrows))
    cols = column_names(dt)
    nc = length(dt.columns)
    rows = Vector{Vector{String}}(undef, shown)
    @inbounds for i in 1:shown
        rows[i] = Vector{String}(undef, nc)
    end
    if shown > 0 && nc > 0
        @inbounds for j in 1:nc
            _fill_preview_column!(rows, j, dt.columns[j].data, first, shown)
        end
    end
    return (columns = cols, rows = rows, total = total, offset = first)
end

Base.show(io::IO, dt::DataTable) =
    print(io, "DataTable(\"", dt.name, "\", ", n_rows(dt), " rows × ",
          n_cols(dt), " columns)")
