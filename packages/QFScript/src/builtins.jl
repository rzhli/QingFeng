# ---------------------------------------------------------------------------
# Script builtins
#
# The distribution functions reuse Distributions.jl with the reference's
# argument orders (Observed in `Resources/Builtins/OCCurve-*.jsl`,
# `Sigma_Quality_Level.jsl`, `Power_ANOVA.jsl`):
#   Normal Distribution( x, mean, sd )     Normal Density( x, mean, sd )
#   Normal Quantile( p[, mean, sd] )       t Distribution( x, df ) …
#   F Quantile( p, df1, df2 )              ChiSquare Quantile( p, df )
#   Binomial Distribution( k, n, p )       Poisson Distribution( x, lambda )
#   Beta Density( x, a, b )                Gamma Density( x, alpha, beta )
# Missing arguments propagate to a missing result.
# ---------------------------------------------------------------------------

const _SCRIPT_BUILTINS = Dict{Symbol,Function}()

function _register_script!(f::Function, names::AbstractString...)
    for n in names
        _SCRIPT_BUILTINS[normalize_name(n)] = f
    end
    return f
end

_missing_any(vals) = any(v -> v isa Missing, vals)

function _nums(vals, n::Int, what::AbstractString)
    length(vals) == n ||
        throw(ArgumentError("$what takes $n arguments, got $(length(vals))."))
    out = Float64[]
    for v in vals
        v isa Real || throw(ArgumentError("$what expects numbers, got $(repr(v))."))
        push!(out, Float64(v))
    end
    return out
end

# Distribution functions ------------------------------------------------------

_register_script!("Normal Distribution") do env, vals
    _missing_any(vals) && return missing
    length(vals) == 1 && return cdf(Normal(), _nums(vals, 1, "Normal Distribution")[1])
    x, mu, sigma = _nums(vals, 3, "Normal Distribution")
    return cdf(Normal(mu, sigma), x)
end

_register_script!("Normal Density") do env, vals
    _missing_any(vals) && return missing
    length(vals) == 1 && return pdf(Normal(), _nums(vals, 1, "Normal Density")[1])
    x, mu, sigma = _nums(vals, 3, "Normal Density")
    return pdf(Normal(mu, sigma), x)
end

_register_script!("Normal Quantile") do env, vals
    _missing_any(vals) && return missing
    length(vals) == 1 && return quantile(Normal(), _nums(vals, 1, "Normal Quantile")[1])
    p, mu, sigma = _nums(vals, 3, "Normal Quantile")
    return quantile(Normal(mu, sigma), p)
end

_register_script!("t Distribution") do env, vals
    _missing_any(vals) && return missing
    x, df = _nums(vals, 2, "t Distribution")
    return cdf(TDist(df), x)
end

_register_script!("t Density") do env, vals
    _missing_any(vals) && return missing
    x, df = _nums(vals, 2, "t Density")
    return pdf(TDist(df), x)
end

_register_script!("t Quantile") do env, vals
    _missing_any(vals) && return missing
    p, df = _nums(vals, 2, "t Quantile")
    return quantile(TDist(df), p)
end

_register_script!("F Distribution") do env, vals
    _missing_any(vals) && return missing
    x, df1, df2 = _nums(vals, 3, "F Distribution")
    return cdf(FDist(df1, df2), x)
end

_register_script!("F Density") do env, vals
    _missing_any(vals) && return missing
    x, df1, df2 = _nums(vals, 3, "F Density")
    return pdf(FDist(df1, df2), x)
end

_register_script!("F Quantile") do env, vals
    _missing_any(vals) && return missing
    p, df1, df2 = _nums(vals, 3, "F Quantile")
    return quantile(FDist(df1, df2), p)
end

_register_script!("ChiSquare Distribution") do env, vals
    _missing_any(vals) && return missing
    x, df = _nums(vals, 2, "ChiSquare Distribution")
    return cdf(Chisq(df), x)
end

_register_script!("ChiSquare Quantile") do env, vals
    _missing_any(vals) && return missing
    p, df = _nums(vals, 2, "ChiSquare Quantile")
    return quantile(Chisq(df), p)
end

_register_script!("Binomial Distribution") do env, vals
    _missing_any(vals) && return missing
    k, n, p = _nums(vals, 3, "Binomial Distribution")
    n >= 0 || throw(ArgumentError("Binomial Distribution needs n >= 0."))
    return cdf(Binomial(round(Int, n), p), k)
end

_register_script!("Poisson Distribution") do env, vals
    _missing_any(vals) && return missing
    x, lambda = _nums(vals, 2, "Poisson Distribution")
    return cdf(Poisson(max(lambda, 0.0)), x)
end

_register_script!("Beta Density") do env, vals
    _missing_any(vals) && return missing
    x, a, b = _nums(vals, 3, "Beta Density")
    return pdf(Beta(a, b), x)
end

_register_script!("Gamma Density") do env, vals
    _missing_any(vals) && return missing
    x, alpha, beta = _nums(vals, 3, "Gamma Density")
    return pdf(Gamma(alpha, beta), x)
end

# List and utility functions --------------------------------------------------

_register_script!("List") do env, vals
    return Any[vals...]
end

function _n_items(v)
    v isa Missing && return missing
    v isa AbstractVector && return Float64(length(v))
    v isa AbstractMatrix && return Float64(length(v))
    return 1.0
end

_register_script!("N Items") do env, vals
    _missing_any(vals) && return missing
    length(vals) in (1, 2) ||
        throw(ArgumentError("N Items takes one or two arguments, got $(length(vals))."))
    return sum(_n_items(v) for v in vals)
end

_register_script!("J") do env, vals
    if length(vals) == 3 && vals[3] isa Missing
        r, c = round.(Int, _nums(vals[1:2], 2, "J"))
        return fill(missing, r, c)
    end
    _missing_any(vals) && return missing
    if length(vals) == 1
        n = round(Int, _nums(vals, 1, "J")[1])
        return fill(1.0, n, n)
    elseif length(vals) == 2
        r, c = round.(Int, _nums(vals, 2, "J"))
        return fill(1.0, r, c)
    elseif length(vals) == 3
        r, c = round.(Int, _nums(vals[1:2], 2, "J"))
        return fill(Float64(vals[3]), r, c)
    end
    throw(ArgumentError("J takes 1, 2 or 3 arguments, got $(length(vals))."))
end

_register_script!("Is Empty") do env, vals
    length(vals) == 1 || throw(ArgumentError("Is Empty takes one argument."))
    v = vals[1]
    empty = v isa Missing || (v isa AbstractString && isempty(v)) ||
            (v isa AbstractVector && isempty(v)) || (v isa AbstractMatrix && isempty(v))
    return empty ? 1.0 : 0.0
end

_register_script!("Insert") do env, vals
    length(vals) in (2, 3) ||
        throw(ArgumentError("Insert takes ( list, item ) or ( list, item, position )."))
    list = vals[1]
    list isa AbstractVector ||
        throw(ArgumentError("Insert expects a list as its first argument."))
    pos = length(vals) == 3 ? round(Int, _nums(vals[3:3], 1, "Insert")[1]) : length(list) + 1
    1 <= pos <= length(list) + 1 ||
        throw(ArgumentError("Insert position $pos is out of range."))
    out = Any[list...]
    insert!(out, pos, vals[2])
    return out
end

_register_script!("Ceiling") do env, vals
    _missing_any(vals) && return missing
    return ceil(_nums(vals, 1, "Ceiling")[1])
end

_register_script!("Wait") do env, vals
    if length(vals) == 1 && vals[1] isa Real && Float64(vals[1]) > 0
        sleep(Float64(vals[1]))
    end
    return missing
end

# Session statements ----------------------------------------------------------

_register_script!("Sample Data") do env, vals
    isempty(vals) || throw(ArgumentError("Sample Data takes no arguments."))
    return sample_table()
end

_register_script!("Open") do env, vals
    length(vals) == 1 ||
        throw(ArgumentError("Open( path ) with import settings is not supported yet."))
    path = vals[1]
    path isa AbstractString || throw(ArgumentError("Open expects a path string."))
    occursin("\$SAMPLE_DATA", path) &&
        throw(ArgumentError("Sample-data path variables are not translated yet."))
    return read_table(String(path))
end

_register_script!("Random Linearly Constrained Uniform") do _, vals
    length(vals) >= 8 || throw(ArgumentError(
        "Random Linearly Constrained Uniform requires at least 8 arguments: (n, A, b, L, U, neq, nle, nge, [warmup, stride, tol, G, LC, UC])."))
    n_pts = round(Int, Float64(vals[1]))
    raw_A = vals[2]
    A = raw_A isa AbstractMatrix ? Matrix{Float64}(raw_A) :
        raw_A isa AbstractVector ? reshape(Float64.(raw_A), 1, :) :
        throw(ArgumentError("Constraint matrix A must be a numeric matrix."))
    b = Float64.(vec(vals[3]))
    L = Float64.(vec(vals[4]))
    U = Float64.(vec(vals[5]))
    neq = round(Int, Float64(vals[6]))
    nle = round(Int, Float64(vals[7]))
    nge = round(Int, Float64(vals[8]))
    warmup = length(vals) >= 9 && vals[9] isa Real ? round(Int, Float64(vals[9])) : 200
    stride = length(vals) >= 10 && vals[10] isa Real ? round(Int, Float64(vals[10])) : 25
    tol = length(vals) >= 11 && vals[11] isa Real ? Float64(vals[11]) : 1e-8
    G = length(vals) >= 12 && vals[12] isa AbstractArray ? Int[round(Int, Float64(v)) for v in vec(vals[12])] : Int[]
    LC = length(vals) >= 13 && vals[13] isa AbstractArray ? Int[round(Int, Float64(v)) for v in vec(vals[13])] : Int[]
    UC = length(vals) >= 14 && vals[14] isa AbstractArray ? Int[round(Int, Float64(v)) for v in vec(vals[14])] : Int[]
    return QFStats.random_linearly_constrained_uniform(
        n_pts, A, b, L, U, neq, nle, nge;
        warmup = warmup, stride = stride, tol = tol,
        groups = G, lower_card = LC, upper_card = UC)
end

_register_script!("Transpose") do _, vals
    length(vals) == 1 || throw(ArgumentError("Transpose expects one matrix or vector."))
    x = vals[1]
    x isa AbstractMatrix && return Matrix(transpose(x))
    x isa AbstractVector && return reshape(Float64.(x), 1, :)
    return x
end

_register_script!("As Table") do env, vals
    length(vals) >= 1 || throw(ArgumentError("As Table expects a matrix or vector."))
    x = vals[1]
    M = x isa AbstractMatrix ? x :
        x isa AbstractVector ? reshape(x, :, 1) :
        throw(ArgumentError("As Table expects a numeric matrix or vector."))
    cols = Column[Column("Col$j", Float64[Float64(M[i, j]) for i in axes(M, 1)]) for j in axes(M, 2)]
    dt = DataTable("Untitled"; columns = cols)
    env.table = dt
    return dt
end
