# ---------------------------------------------------------------------------
# Role mapping: which columns play which part in an analysis
# ---------------------------------------------------------------------------

"""
    RoleSpec(; y, x, by, weight, freq, group)

Role assignment for a platform. Any role accepts a single `Symbol` or a vector
of `Symbol`s; `nothing` means the role is empty.
"""
struct RoleSpec
    y::Vector{Symbol}
    x::Vector{Symbol}
    by::Vector{Symbol}
    weight::Vector{Symbol}
    freq::Vector{Symbol}
    group::Vector{Symbol}
end

_role(::Nothing) = Symbol[]
_role(s::Symbol) = Symbol[s]
_role(s::AbstractString) = Symbol[Symbol(s)]
_role(xs::AbstractVector) = Symbol[Symbol(x) for x in xs]

function RoleSpec(; y = nothing, x = nothing, by = nothing, weight = nothing,
                  freq = nothing, group = nothing)
    return RoleSpec(_role(y), _role(x), _role(by), _role(weight),
                    _role(freq), _role(group))
end

isempty_role(role::Vector{Symbol}) = isempty(role)

_script_literal(value) = "\"" * replace(string(value), "\\" => "\\\\", "\"" => "\\\"") * "\""
_script_column(name) = occursin(r"^[a-zA-Z_]\w*$", string(name)) ? ":$name" : ":Name( $(_script_literal(name)) )"
_script_slot(label, names) = "$label( " * join(_script_column.(names), ", ") * " )"

"""
    check_roles!(dt, roles; allow_weight = false, ...)

Validate that every assigned role names an existing column, and reject roles
this platform cannot honour yet.
"""
function check_roles!(dt::DataTable, roles::RoleSpec; allow_weight::Bool = false,
                      allow_freq::Bool = false, allow_by::Bool = false,
                      allow_group::Bool = false)
    for (name, cols) in (("Y", roles.y), ("X", roles.x), ("By", roles.by),
                         ("Weight", roles.weight), ("Freq", roles.freq),
                         ("Group", roles.group))
        for c in cols
            QFData.has_column(dt, c) ||
                throw(ArgumentError("$(name) role names unknown column $(c)."))
        end
    end
    allow_weight || isempty(roles.weight) ||
        throw(ArgumentError("Weighted analyses are not implemented yet."))
    allow_freq || isempty(roles.freq) ||
        throw(ArgumentError("Frequency (Freq) analyses are not implemented yet."))
    allow_by || isempty(roles.by) ||
        throw(ArgumentError("By-group analyses are not implemented yet."))
    allow_group || isempty(roles.group) ||
        throw(ArgumentError("Group analyses are not implemented yet."))
    return nothing
end

# Script rendering of role columns -------------------------------------------

_role_call(role::Symbol, cols::Vector{Symbol}) =
    isempty(cols) ? "" : string(role, "( ",
                                join((":" * String(c) for c in cols), ", "), " )")

"""
    roles_script(roles; include_x = true) -> Vector{String}

Script fragments for the assigned roles, e.g. `"Y( :Yield )"`.
"""
function roles_script(roles::RoleSpec; include_x::Bool = true)
    parts = String[]
    !isempty(roles.y) && push!(parts, _role_call(:Y, roles.y))
    include_x && !isempty(roles.x) && push!(parts, _role_call(:X, roles.x))
    isempty(roles.weight) || push!(parts, _role_call(:Weight, roles.weight))
    isempty(roles.freq) || push!(parts, _role_call(:Freq, roles.freq))
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    isempty(roles.group) || push!(parts, _role_call(:Group, roles.group))
    return parts
end

# By groups --------------------------------------------------------------------

"""
    by_groups(dt, by) -> Vector{Tuple{String,DataTable}}

One `(suffix, subtable)` per combination of the `by` column values, in sorted
order; the suffix reads `"g=a, h=1"`. An empty `by` gives the whole table once
with an empty suffix.
"""
function by_groups(dt::DataTable, by::Vector{Symbol})
    isempty(by) && return [("", dt)]
    n = QFData.n_rows(dt)
    keys_ = unique([Tuple(column(dt, b).data[i] for b in by) for i in 1:n])
    keys_ = try
        sort(keys_)
    catch
        sort(keys_; by = string)
    end
    out = Tuple{String,DataTable}[]
    for key in keys_
        rows = Int[i for i in 1:n if all(isequal(column(dt, by[j]).data[i], key[j]) for j in eachindex(by))]
        suffix = join((String(by[j]) * "=" * string(key[j]) for j in eachindex(by)), ", ")
        push!(out, (suffix, subset_table(dt; rows = rows)))
    end
    return out
end
