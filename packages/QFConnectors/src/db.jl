# ---------------------------------------------------------------------------
# Database clients — `Postgres.jl` for PostgreSQL and `ODBC.jl` for ODBC data
# sources.
# ---------------------------------------------------------------------------

function _postgres_params(spec; user = nothing, password = nothing, read_timeout = nothing)
    if read_timeout !== nothing
        read_timeout isa Integer && !(read_timeout isa Bool) && 0 <= read_timeout <= typemax(Int32) ||
            throw(ArgumentError("read_timeout must be an integer between 0 and $(typemax(Int32)) seconds."))
    end
    dsn = String(spec)
    user === nothing && password === nothing && read_timeout === nothing &&
        return Postgres.parse_dsn(dsn)
    if user !== nothing && !occursin(r"^postgres(?:ql)?://"i, dsn)
        escaped = replace(String(user), "\\" => "\\\\", "'" => "\\'")
        dsn *= ";user='$escaped'"
    end
    params = Postgres.parse_dsn(dsn)
    options = (; (key => getproperty(params, key) for key in propertynames(params))...)
    return Postgres.ConnectionParams(; options...,
        user = user === nothing ? params.user : String(user),
        password = password === nothing ? params.password : String(password),
        read_timeout = read_timeout === nothing ? params.read_timeout : Int(read_timeout))
end

"""
    db_connect(kind, spec; user = nothing, password = nothing, read_timeout = nothing)

Open a database connection. `kind = :postgres` takes a libpq-style
connection string or PostgreSQL URI. `user` and `password` override the DSN.
`read_timeout` limits each wait for more reply data in whole seconds. Omit it
to use the DSN setting (unlimited if unset), or pass `0` to disable it. On
timeout Postgres closes the connection and raises error `08006`. A write may
have completed; check the database before retrying.

`kind = :odbc` takes a DSN or
`DSN=...;...` string with optional `user` / `password` (credentials go
through `Base.SecretBuffer` handling in ODBC.jl). Returns the `DBInterface`
connection; close it with `db_close`.
"""
function db_connect(kind::Symbol, spec::AbstractString;
                    user = nothing, password = nothing, read_timeout = nothing)
    if kind === :postgres
        params = _postgres_params(spec; user, password, read_timeout)
        return DBInterface.connect(Postgres.Connection, params)
    elseif kind === :odbc
        read_timeout === nothing || throw(ArgumentError("read_timeout is only supported for PostgreSQL."))
        if user === nothing && password === nothing
            return ODBC.Connection(String(spec))
        end
        return ODBC.Connection(String(spec); user = something(user, ""),
                               password = something(password, ""))
    end
    throw(ArgumentError("Unknown database kind: $(kind) (use :postgres or :odbc)."))
end

"Close a database connection from `db_connect`."
db_close(conn) = (DBInterface.close!(conn); nothing)

"""
    db_tables(connection) -> Vector{String}

Table names visible through `information_schema` (PostgreSQL and most ODBC
sources).
"""
function db_tables(conn)
    cur = DBInterface.execute(conn, "SELECT table_name FROM information_schema.tables")
    return [String(r.table_name) for r in cur]
end

"""
    db_readtable(connection, sql; name = "Query") -> DataTable

Run `sql` and materialize the result as a data table (NULLs become
`missing`).
"""
function db_readtable(conn, sql::AbstractString; name = "Query")
    ct = Tables.columntable(DBInterface.execute(conn, String(sql)))
    cols = Column[]
    for (n, v) in zip(keys(ct), values(ct))
        push!(cols, Column(String(n), v))
    end
    return DataTable(String(name); columns = cols)
end

function _db_type(vals)
    present = [v for v in vals if v !== missing]
    isempty(present) && return "TEXT"
    all(v -> v isa Integer || v isa Bool, present) && return "INTEGER"
    any(v -> v isa Real, present) && return "DOUBLE PRECISION"
    return "TEXT"
end

# Postgres.jl speaks the extended protocol with `$n` placeholders; ODBC.jl
# (and most DBInterface drivers) expect `?`.
function _param_placeholders(conn, n::Int)
    if conn isa Postgres.Connection
        return join(("\$" * string(i) for i in 1:n), ", ")
    end
    return join(fill("?", n), ", ")
end

"""
    db_write_table(connection, table, name; replace = false) -> name

Create `name` from `table` and insert its rows (`missing` becomes NULL).
Existing tables are replaced only when `replace = true`.
"""
function db_write_table(conn, dt::DataTable, name::AbstractString; replace::Bool = false)
    tn = String(name)
    replace && DBInterface.execute(conn, "DROP TABLE IF EXISTS " * _sql_quote(tn))
    names_ = String[String(n) for n in column_names(dt)]
    cols = [column(dt, Symbol(n)) for n in names_]
    defs = join((_sql_quote(n) * " " * _db_type(c.data) for (n, c) in zip(names_, cols)), ", ")
    DBInterface.execute(conn, "CREATE TABLE " * _sql_quote(tn) * " (" * defs * ")")
    nrow = isempty(cols) ? 0 : length(cols[1].data)
    nrow == 0 && return tn
    stmt = "INSERT INTO " * _sql_quote(tn) * " VALUES (" *
           _param_placeholders(conn, length(cols)) * ")"
    for r in 1:nrow
        DBInterface.execute(conn, stmt, ntuple(i -> cols[i].data[r], length(cols)))
    end
    return tn
end
