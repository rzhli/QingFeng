# ---------------------------------------------------------------------------
# Bayesian Optimization Engine
#
# Supports:
#   - Heterogeneous Gaussian Process surrogates over continuous, mixture,
#     nominal, and ordinal factors (Matérn 5/2, Matérn 3/2, Gaussian, Cubic;
#     Equal Correlations / Gaussian categorical kernels) with exact LOO CV.
#   - Hit-and-Run linearly & cardinality constrained uniform candidate sampler
#     (Smith 1984) for single-mixture, multi-mixture, and sparse formulation
#     spaces.
#   - Uncertainty-propagated Bayesian Desirability and all 6 acquisition
#     functions (Bayesian Desirability, Bayesian Desirability Std Dev,
#     Expected Improvement, Upper Confidence Bound, Multimodel Prediction
#     Variance, MaxPro Space Filling).
#   - Three-phase automatic batch selection (Space Filling -> Refine Model ->
#     Confirm & Challenge) with Kriging-believer batch diversity, plus custom
#     interactive batch construction and candidate-set tracking.
# ---------------------------------------------------------------------------

struct BOFactorSpec
    name::Symbol
    kind::Symbol              # :continuous, :mixture, :nominal, :ordinal
    low::Float64
    high::Float64
    levels::Vector{String}
    mixture_group::Int        # 0 = non-mixture, >= 1 = mixture subgroup ID
end

struct BOResponseSpec
    name::Symbol
    goal::Symbol              # :maximize, :minimize, :match_target, :none
    lower::Float64
    middle::Float64
    upper::Float64
    importance::Float64
    low_d::Float64
    mid_d::Float64
    high_d::Float64
end

struct BOLinearConstraint
    coeffs::Vector{Float64}
    sense::Symbol             # :eq, :le, :ge
    rhs::Float64
end

struct HeterogeneousGPModel
    response::Symbol
    factors::Vector{BOFactorSpec}
    cont_kernel::Symbol       # :matern52, :matern32, :gaussian, :exponential, :cubic
    nom_kernel::Symbol        # :equal, :anisotropic
    ord_kernel::Symbol        # :equal, :gaussian, :anisotropic
    X_train::Matrix{Float64}  # d x n (column-major: each column is one training point)
    y_train::Vector{Float64}
    theta::Vector{Float64}
    cat_corr::Vector{Matrix{Float64}} # length d: K x K PD correlation for categoricals (0x0 for continuous)
    nugget::Float64
    intercept::Float64
    sigma2::Float64
    chol_L::Matrix{Float64}
    alpha::Vector{Float64}
    y_loo::Vector{Float64}
    s_loo::Vector{Float64}
    loo_r2::Float64
    loo_rmse::Float64
    main_effects::Vector{Float64}
    total_sensitivities::Vector{Float64}
    nll::Float64
end

struct BOCandidateScores
    X_cand::Matrix{Float64}          # d x m
    raw_values::Vector{Vector{Any}}  # length d, each length m
    pred_mean::Matrix{Float64}       # M x m
    pred_sd::Matrix{Float64}         # M x m
    bayes_desirability::Vector{Float64}
    bayes_desirability_sd::Vector{Float64}
    expected_improvement::Vector{Float64}
    ucb::Vector{Float64}
    multimodel_var::Vector{Float64}
    maxpro_score::Vector{Float64}
    used::BitVector
    conforms::BitVector
end

struct BOAnalysisResult
    responses::Vector{BOResponseSpec}
    factors::Vector{BOFactorSpec}
    constraints::Vector{BOLinearConstraint}
    train_rows::Vector{Int}
    train_iterations::Vector{Int}
    obs_desirability::Vector{Float64}
    best_obs_desirability::Float64
    best_train_row::Int
    models::Vector{HeterogeneousGPModel}
    candidates::BOCandidateScores
    candidate_source::String
    selected_indices::Vector{Int}
    selected_reasons::Vector{String}
    phase::String
    min_r2::Float64
    ucb_eta::Float64
    cont_kernel::Symbol
    nom_kernel::Symbol
    ord_kernel::Symbol
    include_nonconforming::Bool
    seed::Int
end

# ---------------------------------------------------------------------------
# 1. Hit-and-Run Linearly & Cardinality Constrained Uniform Sampler
# ---------------------------------------------------------------------------

function _hr_nullspace_and_pinv(Aeq::Matrix{Float64}; tol::Float64 = 1e-10)
    m_eq, d = size(Aeq)
    if m_eq == 0
        return Matrix{Float64}(I, d, d), zeros(Float64, d, 0)
    end
    F = LinearAlgebra.svd(Aeq; full = true)
    smax = isempty(F.S) ? 0.0 : F.S[1]
    thresh = max(tol, smax * max(m_eq, d) * eps(Float64) * 100.0)
    r = count(s -> s > thresh, F.S)
    Z = r < d ? Matrix{Float64}(F.Vt[(r + 1):d, :]') : zeros(Float64, d, 0)
    # Pseudoinverse Aeq^+ = V_r * diag(1/S_r) * U_r'
    Apinv = zeros(Float64, d, m_eq)
    if r > 0
        @inbounds for k in 1:r
            inv_s = 1.0 / F.S[k]
            for j in 1:m_eq, i in 1:d
                Apinv[i, j] += F.Vt[k, i] * inv_s * F.U[j, k]
            end
        end
    end
    return Z, Apinv
end

function _hr_find_feasible_point(Aeq::Matrix{Float64}, beq::Vector{Float64},
                                 Cineq::Matrix{Float64}, hineq::Vector{Float64},
                                 L::Vector{Float64}, U::Vector{Float64},
                                 Apinv::Matrix{Float64};
                                 tol::Float64 = 1e-8, max_iter::Int = 4000)
    d = length(L)
    m_eq = size(Aeq, 1)
    m_in = size(Cineq, 1)
    x = Float64[0.5 * (L[j] + U[j]) for j in 1:d]
    # Precompute squared row norms of Cineq
    row_n2 = Float64[sum(abs2, @view Cineq[i, :]) for i in 1:m_in]
    res_eq = zeros(Float64, m_eq)
    delta = zeros(Float64, d)

    for iter in 1:max_iter
        max_viol = 0.0
        # 1. Project onto Aeq * x = beq
        if m_eq > 0
            LinearAlgebra.mul!(res_eq, Aeq, x)
            @inbounds for i in 1:m_eq
                res_eq[i] -= beq[i]
                v = abs(res_eq[i])
                v > max_viol && (max_viol = v)
            end
            LinearAlgebra.mul!(delta, Apinv, res_eq)
            @inbounds for j in 1:d
                x[j] -= delta[j]
            end
        end
        # 2. Project onto inequalities Cineq * x <= hineq
        @inbounds for i in 1:m_in
            n2 = row_n2[i]
            n2 <= 1e-24 && continue
            s = 0.0
            for j in 1:d
                s += Cineq[i, j] * x[j]
            end
            viol = s - hineq[i]
            if viol > 0.0
                viol > max_viol && (max_viol = viol)
                scale = viol / n2
                for j in 1:d
                    x[j] -= scale * Cineq[i, j]
                end
            end
        end
        # 3. Project onto box bounds L <= x <= U
        @inbounds for j in 1:d
            if x[j] < L[j]
                v = L[j] - x[j]
                v > max_viol && (max_viol = v)
                x[j] = L[j]
            elseif x[j] > U[j]
                v = x[j] - U[j]
                v > max_viol && (max_viol = v)
                x[j] = U[j]
            end
        end
        if max_viol <= tol
            # Final equality polish inside box
            if m_eq > 0
                LinearAlgebra.mul!(res_eq, Aeq, x)
                res_eq .-= beq
                if maximum(abs, res_eq; init = 0.0) <= tol * 10.0
                    return true, x
                end
            else
                return true, x
            end
        end
    end
    # Final check
    ok = true
    @inbounds for j in 1:d
        (x[j] < L[j] - tol * 10 || x[j] > U[j] + tol * 10) && (ok = false; break)
    end
    if ok && m_eq > 0
        LinearAlgebra.mul!(res_eq, Aeq, x)
        @inbounds for i in 1:m_eq
            abs(res_eq[i] - beq[i]) > tol * 10 && (ok = false; break)
        end
    end
    if ok && m_in > 0
        @inbounds for i in 1:m_in
            s = 0.0
            for j in 1:d; s += Cineq[i, j] * x[j]; end
            s > hineq[i] + tol * 10 && (ok = false; break)
        end
    end
    return ok, x
end

function _hr_step!(x::Vector{Float64}, Z::Matrix{Float64},
                   Cineq::Matrix{Float64}, hineq::Vector{Float64},
                   L::Vector{Float64}, U::Vector{Float64},
                   xi::Vector{Float64}, u::Vector{Float64},
                   rng::AbstractRNG)
    d = length(x)
    r = size(Z, 2)
    r == 0 && return nothing
    @inbounds for k in 1:r
        xi[k] = randn(rng)
    end
    LinearAlgebra.mul!(u, Z, xi)
    nrm = LinearAlgebra.norm(u)
    nrm <= 1e-15 && return nothing
    inv_nrm = 1.0 / nrm
    @inbounds for j in 1:d
        u[j] *= inv_nrm
    end
    tmin = -Inf
    tmax = Inf
    # Box bounds
    @inbounds for j in 1:d
        uj = u[j]
        if uj > 1e-14
            hi = (U[j] - x[j]) / uj
            lo = (L[j] - x[j]) / uj
            hi < tmax && (tmax = hi)
            lo > tmin && (tmin = lo)
        elseif uj < -1e-14
            hi = (L[j] - x[j]) / uj
            lo = (U[j] - x[j]) / uj
            hi < tmax && (tmax = hi)
            lo > tmin && (tmin = lo)
        end
    end
    # Linear inequality constraints Cineq * (x + t u) <= hineq
    m_in = size(Cineq, 1)
    @inbounds for i in 1:m_in
        ax = 0.0
        au = 0.0
        for j in 1:d
            cij = Cineq[i, j]
            ax += cij * x[j]
            au += cij * u[j]
        end
        slack = hineq[i] - ax
        if au > 1e-14
            b = slack / au
            b < tmax && (tmax = b)
        elseif au < -1e-14
            b = slack / au
            b > tmin && (tmin = b)
        end
    end
    if isfinite(tmin) && isfinite(tmax) && tmax > tmin
        t = tmin + rand(rng) * (tmax - tmin)
        @inbounds for j in 1:d
            x[j] = clamp(x[j] + t * u[j], L[j], U[j])
        end
    end
    return nothing
end

"""
    random_linearly_constrained_uniform(n_points, A, b, L, U, neq, nle, nge;
                                        warmup=50, stride=50, tol=1e-8,
                                        groups=Int[], lower_card=Int[], upper_card=Int[],
                                        seed=42) -> Matrix{Float64}

Generate `n_points × d` uniform random points inside a bounded convex polytope
defined by linear equalities (`Ax = b`, first `neq` rows), `<=` inequalities
(next `nle` rows), `>=` inequalities (last `nge` rows), and box bounds `L <= x <= U`,
using the Hit-and-Run Markov chain sampler.

Optional cardinality constraints partition variables into subgroups via `groups`
(`0` = unconstrained, `1..K` = subgroup IDs), enforcing between `lower_card[g]`
and `upper_card[g]` active (non-zero) components in subgroup `g` by locking
unselected subgroup components to zero.
"""
function random_linearly_constrained_uniform(
    n_points::Integer,
    A::AbstractMatrix{<:Real},
    b::AbstractVector{<:Real},
    L::AbstractVector{<:Real},
    U::AbstractVector{<:Real},
    neq::Integer,
    nle::Integer,
    nge::Integer;
    warmup::Integer = 50,
    stride::Integer = 50,
    tol::Real = 1e-8,
    groups::AbstractVector{<:Integer} = Int[],
    lower_card::AbstractVector{<:Integer} = Int[],
    upper_card::AbstractVector{<:Integer} = Int[],
    seed::Integer = 42
)
    np = Int(n_points)
    np >= 1 || throw(ArgumentError("n_points must be >= 1."))
    d = length(L)
    length(U) == d || throw(ArgumentError("L and U must have the same length."))
    all(j -> isfinite(L[j]) && isfinite(U[j]) && L[j] <= U[j], 1:d) ||
        throw(ArgumentError("Bounds must be finite with L[j] <= U[j]."))
    m_total = Int(neq) + Int(nle) + Int(nge)
    if m_total > 0
        size(A, 1) == m_total || throw(ArgumentError("Row count of A must equal neq + nle + nge."))
        size(A, 2) == d || throw(ArgumentError("Column count of A must equal length(L)."))
        length(b) == m_total || throw(ArgumentError("Length of b must equal neq + nle + nge."))
    end
    Amat = m_total > 0 ? Matrix{Float64}(A) : zeros(Float64, 0, d)
    bvec = m_total > 0 ? Vector{Float64}(b) : Float64[]
    Lvec = Vector{Float64}(L)
    Uvec = Vector{Float64}(U)
    tol_f = Float64(tol)
    rng = Random.MersenneTwister(Int(seed))

    Aeq_full = neq > 0 ? Amat[1:neq, :] : zeros(Float64, 0, d)
    beq_full = neq > 0 ? bvec[1:neq] : Float64[]
    m_in = Int(nle) + Int(nge)
    Cineq_full = zeros(Float64, m_in, d)
    hineq_full = zeros(Float64, m_in)
    if nle > 0
        Cineq_full[1:nle, :] .= @view Amat[(neq + 1):(neq + nle), :]
        hineq_full[1:nle] .= @view bvec[(neq + 1):(neq + nle)]
    end
    if nge > 0
        Cineq_full[(nle + 1):m_in, :] .= -(@view Amat[(neq + nle + 1):m_total, :])
        hineq_full[(nle + 1):m_in] .= -(@view bvec[(neq + nle + 1):m_total])
    end

    out = Matrix{Float64}(undef, np, d)
    has_card = !isempty(groups) && any(>(0), groups)

    if !has_card
        Z, Apinv = _hr_nullspace_and_pinv(Aeq_full)
        ok, x = _hr_find_feasible_point(Aeq_full, beq_full, Cineq_full, hineq_full, Lvec, Uvec, Apinv; tol = tol_f)
        ok || throw(ArgumentError("No feasible point found for the specified linear and bound constraints."))
        r = size(Z, 2)
        xi = zeros(Float64, r)
        u = zeros(Float64, d)
        res_eq = zeros(Float64, Int(neq))
        delta = zeros(Float64, d)
        for _ in 1:max(Int(warmup), 1)
            _hr_step!(x, Z, Cineq_full, hineq_full, Lvec, Uvec, xi, u, rng)
        end
        st = max(Int(stride), 1)
        for row in 1:np
            if row > 1
                for _ in 1:st
                    _hr_step!(x, Z, Cineq_full, hineq_full, Lvec, Uvec, xi, u, rng)
                end
                if neq > 0 && (row % 25 == 0)
                    LinearAlgebra.mul!(res_eq, Aeq_full, x)
                    res_eq .-= beq_full
                    LinearAlgebra.mul!(delta, Apinv, res_eq)
                    x .-= delta
                    @inbounds for j in 1:d
                        x[j] = clamp(x[j], Lvec[j], Uvec[j])
                    end
                end
            end
            @inbounds for j in 1:d
                out[row, j] = x[j]
            end
        end
        return out
    end

    # Cardinality-constrained Hit-and-Run
    length(groups) == d || throw(ArgumentError("groups must have length d=$d."))
    n_groups = maximum(groups)
    length(lower_card) == n_groups && length(upper_card) == n_groups ||
        throw(ArgumentError("lower_card and upper_card must have length $n_groups."))
    group_members = [Int[j for j in 1:d if groups[j] == g] for g in 1:n_groups]
    free_vars = Int[j for j in 1:d if groups[j] == 0]
    for g in 1:n_groups
        ng = length(group_members[g])
        (0 <= lower_card[g] <= upper_card[g] <= ng) ||
            throw(ArgumentError("Invalid cardinality bounds [$(lower_card[g]), $(upper_card[g])] for group $g of size $ng."))
    end

    # Cache active-subspace Hit-and-Run state by sorted active index tuple
    SubspaceState = NamedTuple{(:active, :Z, :Apinv, :Aeq_s, :Cineq_s, :L_s, :U_s, :x, :xi, :u, :feasible),
                               Tuple{Vector{Int},Matrix{Float64},Matrix{Float64},Matrix{Float64},Matrix{Float64},
                                     Vector{Float64},Vector{Float64},Vector{Float64},Vector{Float64},Vector{Float64},Bool}}
    cache = Dict{Vector{Int},SubspaceState}()

    function get_subspace(active::Vector{Int})
        st = get(cache, active, nothing)
        st !== nothing && return st
        da = length(active)
        Aeq_s = neq > 0 ? Aeq_full[:, active] : zeros(Float64, 0, da)
        Cineq_s = m_in > 0 ? Cineq_full[:, active] : zeros(Float64, 0, da)
        L_s = Lvec[active]
        U_s = Uvec[active]
        Z, Apinv = _hr_nullspace_and_pinv(Aeq_s)
        ok, x0 = _hr_find_feasible_point(Aeq_s, beq_full, Cineq_s, hineq_full, L_s, U_s, Apinv; tol = tol_f)
        r = size(Z, 2)
        xi = zeros(Float64, r)
        u = zeros(Float64, da)
        if ok && r > 0
            for _ in 1:max(Int(warmup), 10)
                _hr_step!(x0, Z, Cineq_s, hineq_full, L_s, U_s, xi, u, rng)
            end
        end
        entry = (active = active, Z = Z, Apinv = Apinv, Aeq_s = Aeq_s, Cineq_s = Cineq_s,
                 L_s = L_s, U_s = U_s, x = x0, xi = xi, u = u, feasible = ok)
        if length(cache) < 2048
            cache[active] = entry
        end
        return entry
    end

    step_n = max(min(Int(stride), 30), 5)
    generated = 0
    attempts = 0
    max_attempts = max(np * 25, 2000)
    while generated < np && attempts < max_attempts
        attempts += 1
        active = copy(free_vars)
        for g in 1:n_groups
            members = group_members[g]
            kg = rand(rng, Int(lower_card[g]):Int(upper_card[g]))
            if kg > 0
                perm = Random.randperm(rng, length(members))
                for idx in 1:kg
                    push!(active, members[perm[idx]])
                end
            end
        end
        sort!(active)
        sub = get_subspace(active)
        sub.feasible || continue
        if size(sub.Z, 2) > 0
            for _ in 1:step_n
                _hr_step!(sub.x, sub.Z, sub.Cineq_s, hineq_full, sub.L_s, sub.U_s, sub.xi, sub.u, rng)
            end
        end
        generated += 1
        @inbounds begin
            for j in 1:d
                out[generated, j] = 0.0
            end
            for (pos, j) in enumerate(sub.active)
                out[generated, j] = sub.x[pos]
            end
        end
    end
    generated == np || throw(ArgumentError(
        "Could only generate $generated of $np feasible points under the linear and cardinality constraints."))
    return out
end

# ---------------------------------------------------------------------------
# 2. Heterogeneous Gaussian Process Surrogate (Continuous/Mixture/Categorical)
# ---------------------------------------------------------------------------

@inline function _bo_factor_corr(f::BOFactorSpec, u::Float64, v::Float64, θ::Float64,
                                 cont_kernel::Symbol, nom_kernel::Symbol, ord_kernel::Symbol,
                                 cc::Matrix{Float64} = Matrix{Float64}(undef, 0, 0))
    if f.kind === :continuous || f.kind === :mixture
        ad = abs(u - v)
        ad == 0.0 && return 1.0
        if cont_kernel === :matern52
            r = sqrt(5.0 * θ) * ad
            return (1.0 + r + (r * r) / 3.0) * exp(-r)
        elseif cont_kernel === :matern32
            r = sqrt(3.0 * θ) * ad
            return (1.0 + r) * exp(-r)
        elseif cont_kernel === :exponential
            return exp(-sqrt(θ) * ad)
        elseif cont_kernel === :cubic
            r = sqrt(θ) * ad
            r >= 1.0 && return 0.0
            return r <= 0.5 ? (1.0 - 6.0 * r * r + 6.0 * r * r * r) : 2.0 * (1.0 - r)^3
        else # :gaussian
            return exp(-θ * ad * ad)
        end
    elseif (f.kind === :nominal && nom_kernel === :anisotropic) ||
           (f.kind === :ordinal && ord_kernel === :anisotropic)
        u == v && return 1.0
        if !isempty(cc)
            iu = clamp(round(Int, u), 1, size(cc, 1))
            iv = clamp(round(Int, v), 1, size(cc, 2))
            return cc[iu, iv]
        end
        return exp(-θ)
    elseif f.kind === :ordinal && ord_kernel === :gaussian
        L = max(length(f.levels) - 1, 1)
        ad = abs(u - v) / L
        return ad == 0.0 ? 1.0 : exp(-θ * ad * ad)
    else # :nominal or :ordinal with :equal
        return u == v ? 1.0 : exp(-θ)
    end
end

function _bo_anisotropic_corr_matrix(K::Int, raw_angles::AbstractVector{Float64})
    # Hyperspherical Cholesky parameterization guarantees symmetric PD with unit diagonal
    L = zeros(Float64, K, K)
    L[1, 1] = 1.0
    pos = 1
    @inbounds for i in 2:K
        rem_sin = 1.0
        for j in 1:(i - 1)
            # Map unconstrained param into (0.05, pi - 0.05) -> positive/negative PD correlations
            ang = 0.05 + (pi - 0.10) / (1.0 + exp(-clamp(raw_angles[pos], -6.0, 6.0)))
            pos += 1
            L[i, j] = rem_sin * cos(ang)
            rem_sin *= sin(ang)
        end
        L[i, i] = max(rem_sin, 1e-4)
    end
    C = L * L'
    @inbounds for i in 1:K
        C[i, i] = 1.0
    end
    return C
end

function _bo_fill_corr!(R::Matrix{Float64}, X::Matrix{Float64}, factors::Vector{BOFactorSpec},
                        theta::Vector{Float64}, nugget::Float64,
                        cont_kernel::Symbol, nom_kernel::Symbol, ord_kernel::Symbol,
                        cat_corr::Vector{Matrix{Float64}} = Matrix{Float64}[])
    d, n = size(X)
    has_cc = length(cat_corr) == d
    empty_m = Matrix{Float64}(undef, 0, 0)
    @inbounds for j in 1:n
        R[j, j] = 1.0 + nugget
        for i in (j + 1):n
            prod_k = 1.0
            for k in 1:d
                cc = has_cc ? cat_corr[k] : empty_m
                prod_k *= _bo_factor_corr(factors[k], X[k, i], X[k, j], theta[k],
                                          cont_kernel, nom_kernel, ord_kernel, cc)
            end
            R[i, j] = prod_k
            R[j, i] = prod_k
        end
    end
    return R
end

function _bo_corr_vec!(r_vec::Vector{Float64}, X_train::Matrix{Float64}, x_col::AbstractVector{Float64},
                       factors::Vector{BOFactorSpec}, theta::Vector{Float64},
                       cont_kernel::Symbol, nom_kernel::Symbol, ord_kernel::Symbol,
                       cat_corr::Vector{Matrix{Float64}} = Matrix{Float64}[])
    d, n = size(X_train)
    has_cc = length(cat_corr) == d
    empty_m = Matrix{Float64}(undef, 0, 0)
    @inbounds for i in 1:n
        prod_k = 1.0
        for k in 1:d
            cc = has_cc ? cat_corr[k] : empty_m
            prod_k *= _bo_factor_corr(factors[k], X_train[k, i], x_col[k], theta[k],
                                      cont_kernel, nom_kernel, ord_kernel, cc)
        end
        r_vec[i] = prod_k
    end
    return r_vec
end

function _bo_encode_value(f::BOFactorSpec, raw)
    if f.kind === :continuous || f.kind === :mixture
        v = Float64(raw)
        span = f.high - f.low
        return span > 0.0 ? (v - f.low) / span : 0.5
    else
        s = string(raw)
        idx = findfirst(==(s), f.levels)
        return idx === nothing ? 1.0 : Float64(idx)
    end
end

function _bo_decode_value(f::BOFactorSpec, encoded::Float64)
    if f.kind === :continuous || f.kind === :mixture
        return f.low + encoded * (f.high - f.low)
    else
        idx = clamp(round(Int, encoded), 1, length(f.levels))
        return f.levels[idx]
    end
end

function _bo_gp_sensitivities(X_train::Matrix{Float64}, factors::Vector{BOFactorSpec},
                              theta::Vector{Float64}, alpha::Vector{Float64},
                              intercept::Float64, cont_kernel::Symbol, nom_kernel::Symbol, ord_kernel::Symbol,
                              cat_corr::Vector{Matrix{Float64}} = Matrix{Float64}[])
    d, n = size(X_train)
    # Fast deterministic Sobol/Halton-like sensitivity estimation over [0,1]^d
    n_mc = 192
    rng = Random.MersenneTwister(20260401)
    A = Matrix{Float64}(undef, d, n_mc)
    B = Matrix{Float64}(undef, d, n_mc)
    for k in 1:d
        f = factors[k]
        if f.kind === :continuous || f.kind === :mixture
            for s in 1:n_mc
                A[k, s] = rand(rng)
                B[k, s] = rand(rng)
            end
        else
            nl = max(length(f.levels), 1)
            for s in 1:n_mc
                A[k, s] = Float64(rand(rng, 1:nl))
                B[k, s] = Float64(rand(rng, 1:nl))
            end
        end
    end
    r_buf = Vector{Float64}(undef, n)
    function eval_mat(M::Matrix{Float64})
        out = Vector{Float64}(undef, n_mc)
        @inbounds for s in 1:n_mc
            _bo_corr_vec!(r_buf, X_train, @view(M[:, s]), factors, theta, cont_kernel, nom_kernel, ord_kernel, cat_corr)
            out[s] = intercept + LinearAlgebra.dot(r_buf, alpha)
        end
        return out
    end
    yA = eval_mat(A)
    yB = eval_mat(B)
    var_y = Statistics.var(vcat(yA, yB))
    if !isfinite(var_y) || var_y <= 1e-18
        return zeros(Float64, d), zeros(Float64, d)
    end
    main_eff = zeros(Float64, d)
    tot_eff = zeros(Float64, d)
    AB = copy(A)
    for k in 1:d
        AB .= A
        @views AB[k, :] .= B[k, :]
        yAB = eval_mat(AB)
        # Saltelli / Jansen estimators
        s_tot = 0.5 * mean((yA .- yAB).^2) / var_y
        s_main = mean(yB .* (yAB .- yA)) / var_y
        tot_eff[k] = clamp(s_tot, 0.0, 1.0)
        main_eff[k] = clamp(s_main, 0.0, tot_eff[k])
    end
    # Normalize if sum exceeds 1 for clean reporting
    return main_eff, tot_eff
end

function fit_bo_gp(response::Symbol, factors::Vector{BOFactorSpec},
                   X_train::Matrix{Float64}, y_train::Vector{Float64};
                   cont_kernel::Symbol = :matern52,
                   nom_kernel::Symbol = :equal,
                   ord_kernel::Symbol = :equal,
                   starting_theta::Union{Nothing,Vector{Float64}} = nothing,
                   starting_nugget::Union{Nothing,Float64} = nothing)
    d, n = size(X_train)
    length(y_train) == n || throw(ArgumentError("X_train columns must match length(y_train)."))
    n >= 2 || throw(ArgumentError("Gaussian Process requires at least 2 complete training runs."))
    cont_kernel in (:matern52, :matern32, :gaussian, :exponential, :cubic) ||
        throw(ArgumentError("Unsupported continuous kernel: $cont_kernel"))

    # Parameter layout: [log_theta (1..d), log_nugget (d+1), optional anisotropic angles...]
    aniso_ranges = Vector{UnitRange{Int}}(undef, d)
    n_aniso = 0
    for k in 1:d
        f = factors[k]
        is_aniso = (f.kind === :nominal && nom_kernel === :anisotropic) ||
                   (f.kind === :ordinal && ord_kernel === :anisotropic)
        K = length(f.levels)
        if is_aniso && K >= 3
            m_ang = div(K * (K - 1), 2)
            aniso_ranges[k] = (d + 2 + n_aniso):(d + 1 + n_aniso + m_ang)
            n_aniso += m_ang
        else
            aniso_ranges[k] = 1:0
        end
    end
    cat_corr_buf = [Matrix{Float64}(undef, 0, 0) for _ in 1:d]

    function build_cat_corr!(params::AbstractVector{Float64})
        for k in 1:d
            rng_k = aniso_ranges[k]
            if !isempty(rng_k)
                cat_corr_buf[k] = _bo_anisotropic_corr_matrix(length(factors[k].levels), @view(params[rng_k]))
            end
        end
        return cat_corr_buf
    end

    ones_n = ones(Float64, n)
    Rbuf = Matrix{Float64}(undef, n, n)
    Rinv1 = Vector{Float64}(undef, n)
    Rinvy = Vector{Float64}(undef, n)
    resid = Vector{Float64}(undef, n)
    Rinvr = Vector{Float64}(undef, n)
    theta_buf = Vector{Float64}(undef, d)

    # Weak log-normal regularization prevents degeneracy when n <= d
    reg_weight = n <= d + 2 ? 0.15 : 0.02
    log_theta_prior = log(0.5)
    log_nug_prior = log(5e-3)

    function eval_nll(params::AbstractVector{Float64}; penalized::Bool = true)
        @inbounds for k in 1:d
            lt = clamp(params[k], -6.5, 4.5)
            theta_buf[k] = exp(lt)
        end
        lnug = clamp(params[d + 1], -11.5, 0.5)
        nug = exp(lnug)
        n_aniso > 0 && build_cat_corr!(params)
        _bo_fill_corr!(Rbuf, X_train, factors, theta_buf, nug, cont_kernel, nom_kernel, ord_kernel, cat_corr_buf)
        F = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(Rbuf); check = false)
        LinearAlgebra.issuccess(F) || return (obj = 1e12, nll = Inf, μ = NaN, σ2 = NaN, ok = false)
        LinearAlgebra.ldiv!(Rinv1, F, ones_n)
        LinearAlgebra.ldiv!(Rinvy, F, y_train)
        denom = LinearAlgebra.dot(ones_n, Rinv1)
        (isfinite(denom) && denom > 1e-14) || return (obj = 1e12, nll = Inf, μ = NaN, σ2 = NaN, ok = false)
        μ = LinearAlgebra.dot(ones_n, Rinvy) / denom
        @inbounds for i in 1:n
            resid[i] = y_train[i] - μ
        end
        LinearAlgebra.ldiv!(Rinvr, F, resid)
        quad = LinearAlgebra.dot(resid, Rinvr)
        σ2 = max(quad / n, 1e-12)
        logdetR = 0.0
        @inbounds for i in 1:n
            logdetR += log(Rbuf[i, i])
        end
        logdetR *= 2.0
        nll = 0.5 * (n * log(σ2) + logdetR)
        pen = 0.0
        if penalized
            @inbounds for k in 1:d
                lt = clamp(params[k], -6.5, 4.5)
                pen += reg_weight * ((lt - log_theta_prior) / 2.5)^2
            end
            pen += reg_weight * ((lnug - log_nug_prior) / 3.0)^2
            if n_aniso > 0
                @inbounds for idx in (d + 2):(d + 1 + n_aniso)
                    pen += reg_weight * (params[idx] / 3.0)^2
                end
            end
        end
        return (obj = nll + pen, nll = nll, μ = μ, σ2 = σ2, ok = true)
    end

    # Multi-start isotropic initialization
    aniso_init = zeros(Float64, n_aniso)
    best_p = vcat(fill(log(0.5), d), log(5e-3), aniso_init)
    best_val = eval_nll(best_p).obj
    if starting_theta !== nothing && length(starting_theta) == d
        p0 = vcat(Float64[log(clamp(t, 1e-3, 80.0)) for t in starting_theta],
                  log(clamp(starting_nugget === nothing ? 5e-3 : starting_nugget, 1e-5, 1.0)),
                  aniso_init)
        v0 = eval_nll(p0).obj
        if v0 < best_val
            best_val = v0
            best_p = p0
        end
    end
    for nug0 in (5e-4, 5e-3, 5e-2), th0 in (0.05, 0.3, 1.2, 4.0)
        p_try = vcat(fill(log(th0), d), log(nug0), aniso_init)
        v_try = eval_nll(p_try).obj
        if v_try < best_val
            best_val = v_try
            best_p = p_try
        end
    end

    # Continuous optimization via Optim.LBFGS
    lo_b = vcat(fill(-6.5, d), -11.5, fill(-5.0, n_aniso))
    hi_b = vcat(fill(4.5, d), 0.5, fill(5.0, n_aniso))
    opt_p = copy(best_p)
    res_opt = Optim.optimize(p -> eval_nll(p).obj, lo_b, hi_b, best_p,
                             Optim.Fminbox(Optim.LBFGS()),
                             Optim.Options(iterations = 45, outer_iterations = 2, g_tol = 1e-4,
                                           allow_f_increases = true))
    cand_p = Optim.minimizer(res_opt)
    if Optim.minimum(res_opt) < best_val && all(isfinite, cand_p)
        opt_p = cand_p
        best_val = Optim.minimum(res_opt)
    end

    # Final Cholesky, inverse, and exact LOO cross-validation
    theta_opt = Float64[exp(clamp(opt_p[k], -6.5, 4.5)) for k in 1:d]
    nugget_opt = exp(clamp(opt_p[d + 1], -11.5, 0.5))
    n_aniso > 0 && build_cat_corr!(opt_p)
    cat_corr_final = [copy(m) for m in cat_corr_buf]
    _bo_fill_corr!(Rbuf, X_train, factors, theta_opt, nugget_opt, cont_kernel, nom_kernel, ord_kernel, cat_corr_final)
    F = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(Rbuf); check = false)
    if !LinearAlgebra.issuccess(F)
        nugget_opt = max(nugget_opt, 1e-2)
        _bo_fill_corr!(Rbuf, X_train, factors, theta_opt, nugget_opt, cont_kernel, nom_kernel, ord_kernel, cat_corr_final)
        F = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(Rbuf))
    end
    chol_L = Matrix{Float64}(F.L)
    LinearAlgebra.ldiv!(Rinv1, F, ones_n)
    LinearAlgebra.ldiv!(Rinvy, F, y_train)
    μ = LinearAlgebra.dot(ones_n, Rinvy) / LinearAlgebra.dot(ones_n, Rinv1)
    resid .= y_train .- μ
    alpha = F \ resid
    σ2 = max(LinearAlgebra.dot(resid, alpha) / n, 1e-12)
    logdetR = 2.0 * sum(log(chol_L[i, i]) for i in 1:n)
    nll = 0.5 * (n * log(σ2) + logdetR)

    # Exact Dubrule LOO predictions & LOO predictive standard deviations
    Rinv = LinearAlgebra.inv(F)
    y_loo = Vector{Float64}(undef, n)
    s_loo = Vector{Float64}(undef, n)
    @inbounds for i in 1:n
        rii = max(Rinv[i, i], 1e-12)
        y_loo[i] = y_train[i] - alpha[i] / rii
        s_loo[i] = sqrt(max(σ2 / rii, 1e-12))
    end
    sse_loo = sum(abs2, y_train .- y_loo)
    ybar = Statistics.mean(y_train)
    sst = sum(abs2, y_train .- ybar)
    loo_r2 = sst > 1e-15 ? (1.0 - sse_loo / sst) : 0.0
    loo_rmse = sqrt(sse_loo / n)

    main_eff, tot_sens = _bo_gp_sensitivities(X_train, factors, theta_opt, alpha, μ,
                                              cont_kernel, nom_kernel, ord_kernel, cat_corr_final)

    return HeterogeneousGPModel(response, factors, cont_kernel, nom_kernel, ord_kernel,
                                X_train, y_train, theta_opt, cat_corr_final, nugget_opt, μ, σ2,
                                chol_L, alpha, y_loo, s_loo, loo_r2, loo_rmse,
                                main_eff, tot_sens, nll)
end

function bo_gp_predict(gp::HeterogeneousGPModel, x_encoded::AbstractVector{Float64})
    n = length(gp.y_train)
    r_vec = Vector{Float64}(undef, n)
    _bo_corr_vec!(r_vec, gp.X_train, x_encoded, gp.factors, gp.theta,
                  gp.cont_kernel, gp.nom_kernel, gp.ord_kernel, gp.cat_corr)
    μ = gp.intercept + LinearAlgebra.dot(r_vec, gp.alpha)
    v = LinearAlgebra.LowerTriangular(gp.chol_L) \ r_vec
    s2 = max(gp.sigma2 * (1.0 + gp.nugget - LinearAlgebra.dot(v, v)), 1e-12)
    return μ, sqrt(s2)
end

function bo_gp_predict_batch!(means::AbstractVector{Float64}, sds::AbstractVector{Float64},
                              gp::HeterogeneousGPModel, X_cand::Matrix{Float64})
    d, m = size(X_cand)
    n = length(gp.y_train)
    r_vec = Vector{Float64}(undef, n)
    v_vec = Vector{Float64}(undef, n)
    Ltri = LinearAlgebra.LowerTriangular(gp.chol_L)
    base_var = 1.0 + gp.nugget
    @inbounds for c in 1:m
        _bo_corr_vec!(r_vec, gp.X_train, @view(X_cand[:, c]), gp.factors, gp.theta,
                      gp.cont_kernel, gp.nom_kernel, gp.ord_kernel, gp.cat_corr)
        means[c] = gp.intercept + LinearAlgebra.dot(r_vec, gp.alpha)
        copyto!(v_vec, r_vec)
        LinearAlgebra.ldiv!(Ltri, v_vec)
        s2 = max(gp.sigma2 * (base_var - LinearAlgebra.dot(v_vec, v_vec)), 1e-12)
        sds[c] = sqrt(s2)
    end
    return means, sds
end

# ---------------------------------------------------------------------------
# 3. Factor / Response / Table-Constraint Spec Extraction
# ---------------------------------------------------------------------------

function _bo_extract_factor_specs(dt::DataTable, xs::AbstractVector{Symbol}, train_rows::Vector{Int};
                                  candidate_table::Union{Nothing,DataTable} = nothing)
    specs = BOFactorSpec[]
    for x in xs
        col = column(dt, x)
        dr = get_property(col, DesignRole)
        role_str = dr === nothing ? "" : dr.role
        mt = modeling_type(col)
        is_num = col.data_type === :Numeric
        cand_col = (candidate_table !== nothing && has_column(candidate_table, String(x))) ?
                   column(candidate_table, x) : nothing
        if role_str == "Mixture"
            cd = get_property(col, Coding)
            vals = Float64[Float64(col.data[r]) for r in train_rows if col.data[r] isa Real && isfinite(col.data[r])]
            lo = cd !== nothing ? cd.low : (isempty(vals) ? 0.0 : min(0.0, minimum(vals)))
            hi = cd !== nothing ? cd.high : (isempty(vals) ? 1.0 : max(1.0, maximum(vals)))
            if cd === nothing && cand_col !== nothing
                for v in cand_col.data
                    if v isa Real && isfinite(v)
                        fv = Float64(v)
                        fv < lo && (lo = fv)
                        fv > hi && (hi = fv)
                    end
                end
            end
            lo >= hi && (hi = lo + 1.0)
            push!(specs, BOFactorSpec(x, :mixture, lo, hi, String[], 1))
        elseif is_num && mt === :Continuous && role_str != "Categorical"
            cd = get_property(col, Coding)
            vals = Float64[Float64(col.data[r]) for r in train_rows if col.data[r] isa Real && isfinite(col.data[r])]
            lo = cd !== nothing ? cd.low : (isempty(vals) ? 0.0 : minimum(vals))
            hi = cd !== nothing ? cd.high : (isempty(vals) ? 1.0 : maximum(vals))
            if !isempty(vals)
                lo = min(lo, minimum(vals))
                hi = max(hi, maximum(vals))
            end
            if cd === nothing && cand_col !== nothing
                for v in cand_col.data
                    if v isa Real && isfinite(v)
                        fv = Float64(v)
                        fv < lo && (lo = fv)
                        fv > hi && (hi = fv)
                    end
                end
            end
            lo >= hi && (lo -= 1.0; hi += 1.0)
            push!(specs, BOFactorSpec(x, :continuous, lo, hi, String[], 0))
        else
            kind = mt === :Ordinal ? :ordinal : :nominal
            vo = get_property(col, ValueOrder)
            obs = String[]
            for r in train_rows
                v = col.data[r]
                v === missing && continue
                s = string(v)
                s in obs || push!(obs, s)
            end
            if cand_col !== nothing
                for v in cand_col.data
                    v === missing && continue
                    s = string(v)
                    isempty(strip(s)) && continue
                    s in obs || push!(obs, s)
                end
            end
            levels = if vo !== nothing && !isempty(vo.order)
                lv = copy(vo.order)
                for s in obs
                    s in lv || push!(lv, s)
                end
                lv
            else
                sort!(obs)
            end
            isempty(levels) && (levels = ["Level 1"])
            push!(specs, BOFactorSpec(x, kind, NaN, NaN, levels, 0))
        end
    end
    return specs
end

function _bo_extract_response_specs(dt::DataTable, ys::AbstractVector{Symbol}, train_rows::Vector{Int};
                                    goal_overrides::Dict{Symbol,Symbol} = Dict{Symbol,Symbol}())
    specs = BOResponseSpec[]
    for y in ys
        col = column(dt, y)
        vals = Float64[Float64(col.data[r]) for r in train_rows if col.data[r] isa Real && isfinite(col.data[r])]
        vmin = isempty(vals) ? 0.0 : minimum(vals)
        vmax = isempty(vals) ? 1.0 : maximum(vals)
        vmin >= vmax && (vmin -= 1.0; vmax += 1.0)
        rl = get_property(col, ResponseLimits)
        if rl !== nothing
            gstr = lowercase(strip(rl.goal))
            goal = gstr == "minimize" ? :minimize :
                   gstr == "match target" ? :match_target :
                   gstr == "none" ? :none : :maximize
            if haskey(goal_overrides, y)
                goal = goal_overrides[y]
            end
            lo = rl.lower === nothing ? vmin : rl.lower
            up = rl.upper === nothing ? vmax : rl.upper
            lo >= up && (lo = vmin; up = vmax)
            mi = rl.middle === nothing ? 0.5 * (lo + up) : clamp(rl.middle, lo, up)
            imp = rl.importance === nothing ? 1.0 : max(rl.importance, 0.0)
            def1, def2, def3 = _default_desirability_points(goal)
            ld = rl.low_d === nothing ? def1 : rl.low_d
            md = rl.mid_d === nothing ? def2 : rl.mid_d
            hd = rl.high_d === nothing ? def3 : rl.high_d
            push!(specs, BOResponseSpec(y, goal, lo, mi, up, imp, ld, md, hd))
        else
            goal = get(goal_overrides, y, :maximize)
            def1, def2, def3 = _default_desirability_points(goal)
            push!(specs, BOResponseSpec(y, goal, vmin, 0.5 * (vmin + vmax), vmax, 1.0, def1, def2, def3))
        end
    end
    return specs
end

function _bo_parse_linear_constraints(dt::DataTable, factors::Vector{BOFactorSpec}, train_rows::Vector{Int})
    d = length(factors)
    name_to_idx = Dict(String(f.name) => j for (j, f) in enumerate(factors))
    constraints = BOLinearConstraint[]

    # 1. Explicit Mixture group equality constraint from DesignRole("Mixture")
    mix_idx = Int[j for (j, f) in enumerate(factors) if f.kind === :mixture]
    if length(mix_idx) >= 2
        # Infer mixture total (typically 1.0 or 100.0) from training data
        sums = Float64[]
        for r in train_rows
            s = 0.0
            ok = true
            for j in mix_idx
                v = column(dt, factors[j].name).data[r]
                if v isa Real && isfinite(v)
                    s += Float64(v)
                else
                    ok = false; break
                end
            end
            ok && push!(sums, s)
        end
        target_sum = isempty(sums) ? 1.0 : round(Statistics.median(sums); digits = 6)
        abs(target_sum - 1.0) < 1e-3 && (target_sum = 1.0)
        abs(target_sum - 100.0) < 1e-2 && (target_sum = 100.0)
        cvec = zeros(Float64, d)
        for j in mix_idx; cvec[j] = 1.0; end
        push!(constraints, BOLinearConstraint(cvec, :eq, target_sum))
    end

    # 2. Parse table "Constraint" script if present: {a * :X1 + b * :"X2"n <= rhs, ...}
    for sc in dt.table_scripts
        lowercase(strip(sc.name)) == "constraint" || continue
        src = strip(sc.source)
        startswith(src, "{") && endswith(src, "}") && (src = src[2:end-1])
        # Split on commas outside quotes
        parts = String[]
        in_q = false
        buf = IOBuffer()
        for ch in src
            if ch == '"'
                in_q = !in_q
                write(buf, ch)
            elseif ch == ',' && !in_q
                push!(parts, strip(String(take!(buf))))
            else
                write(buf, ch)
            end
        end
        rem_s = strip(String(take!(buf)))
        isempty(rem_s) || push!(parts, rem_s)

        for expr in parts
            m = match(r"^(.*?)(<=|>=|=)(.*)$", expr)
            m === nothing && continue
            lhs_s = strip(m.captures[1])
            op_s = strip(m.captures[2])
            rhs = tryparse(Float64, strip(m.captures[3]))
            rhs === nothing && continue
            sense = op_s == "=" ? :eq : (op_s == "<=" ? :le : :ge)
            cvec = zeros(Float64, d)
            matched_any = false
            for tm in eachmatch(r"([+-]?\s*(?:[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)\s*\*\s*)?:(?:\"([^\"]+)\"n|([A-Za-z_][A-Za-z0-9_]*))", lhs_s)
                coeff_str = tm.captures[1]
                coeff = 1.0
                if coeff_str !== nothing
                    cs = replace(coeff_str, r"\s|\*" => "")
                    if cs == "-"
                        coeff = -1.0
                    elseif cs == "+" || isempty(cs)
                        coeff = 1.0
                    else
                        parsed = tryparse(Float64, cs)
                        parsed === nothing && continue
                        coeff = parsed
                    end
                end
                cname = tm.captures[2] !== nothing ? String(tm.captures[2]) : String(tm.captures[3])
                idx = get(name_to_idx, cname, nothing)
                if idx !== nothing
                    cvec[idx] += coeff
                    matched_any = true
                end
            end
            if matched_any
                # Avoid duplicating an identical constraint already inferred from Mixture role
                dup = any(c -> c.sense === sense && isapprox(c.rhs, rhs; atol = 1e-6) &&
                               all(j -> isapprox(c.coeffs[j], cvec[j]; atol = 1e-6), 1:d), constraints)
                dup || push!(constraints, BOLinearConstraint(cvec, sense, rhs))
            end
        end
    end
    return constraints
end

function _bo_check_conforms(raw_values::Vector{Vector{Any}}, m::Int,
                            factors::Vector{BOFactorSpec}, constraints::Vector{BOLinearConstraint};
                            tol::Float64 = 1e-4)
    d = length(factors)
    conforms = trues(m)
    for c in 1:m
        ok = true
        for j in 1:d
            f = factors[j]
            if f.kind === :continuous || f.kind === :mixture
                v = Float64(raw_values[j][c])
                span = max(f.high - f.low, 1.0)
                if !isfinite(v) || v < f.low - tol * span || v > f.high + tol * span
                    ok = false; break
                end
            end
        end
        if ok && !isempty(constraints)
            for con in constraints
                s = 0.0
                for j in 1:d
                    con.coeffs[j] == 0.0 && continue
                    s += con.coeffs[j] * Float64(raw_values[j][c])
                end
                scale = max(abs(con.rhs), 1.0)
                if con.sense === :eq
                    abs(s - con.rhs) > tol * scale && (ok = false; break)
                elseif con.sense === :le
                    s > con.rhs + tol * scale && (ok = false; break)
                else
                    s < con.rhs - tol * scale && (ok = false; break)
                end
            end
        end
        conforms[c] = ok
    end
    return conforms
end

# ---------------------------------------------------------------------------
# 4. Candidate Set Generation (Continuous + Mixture + Categorical + Constraints)
# ---------------------------------------------------------------------------

function generate_bo_candidate_set(factors::Vector{BOFactorSpec},
                                   constraints::Vector{BOLinearConstraint},
                                   n_candidates::Int;
                                   seed::Int = 42)
    d = length(factors)
    m = max(n_candidates, 10)
    rng = Random.MersenneTwister(seed)
    num_idx = Int[j for (j, f) in enumerate(factors) if f.kind === :continuous || f.kind === :mixture]
    cat_idx = Int[j for (j, f) in enumerate(factors) if f.kind === :nominal || f.kind === :ordinal]

    raw_values = Vector{Vector{Any}}(undef, d)
    for j in 1:d
        raw_values[j] = Vector{Any}(undef, m)
    end

    # Numeric + mixture variables
    if !isempty(num_idx)
        dn = length(num_idx)
        num_pos = Dict(j => p for (p, j) in enumerate(num_idx))
        L = Float64[factors[j].low for j in num_idx]
        U = Float64[factors[j].high for j in num_idx]
        eq_rows = Vector{Float64}[]; eq_b = Float64[]
        le_rows = Vector{Float64}[]; le_b = Float64[]
        ge_rows = Vector{Float64}[]; ge_b = Float64[]
        for con in constraints
            row = zeros(Float64, dn)
            nz = false
            for j in num_idx
                cj = con.coeffs[j]
                if cj != 0.0
                    row[num_pos[j]] = cj
                    nz = true
                end
            end
            nz || continue
            if con.sense === :eq
                push!(eq_rows, row); push!(eq_b, con.rhs)
            elseif con.sense === :le
                push!(le_rows, row); push!(le_b, con.rhs)
            else
                push!(ge_rows, row); push!(ge_b, con.rhs)
            end
        end
        if !isempty(eq_rows) || !isempty(le_rows) || !isempty(ge_rows)
            all_rows = vcat(eq_rows, le_rows, ge_rows)
            A = zeros(Float64, length(all_rows), dn)
            for (r, rv) in enumerate(all_rows), c in 1:dn
                A[r, c] = rv[c]
            end
            b = vcat(eq_b, le_b, ge_b)
            pts = random_linearly_constrained_uniform(
                m, A, b, L, U, length(eq_rows), length(le_rows), length(ge_rows);
                warmup = 40, stride = 8, tol = 1e-7, seed = seed)
            for (p, j) in enumerate(num_idx)
                @inbounds for r in 1:m
                    raw_values[j][r] = pts[r, p]
                end
            end
        else
            # Stratified Latin Hypercube Sampling for fast space-filling unconstrained numeric factors
            for (p, j) in enumerate(num_idx)
                perm = Random.randperm(rng, m)
                lo, hi = L[p], U[p]
                span = hi - lo
                @inbounds for r in 1:m
                    u = (perm[r] - 1.0 + rand(rng)) / m
                    raw_values[j][r] = lo + u * span
                end
            end
        end
    end

    # Categorical (nominal / ordinal) variables: balanced random strata
    for j in cat_idx
        lv = factors[j].levels
        nl = length(lv)
        perm = Random.randperm(rng, m)
        @inbounds for r in 1:m
            raw_values[j][r] = lv[mod1(perm[r], nl)]
        end
    end

    X_cand = Matrix{Float64}(undef, d, m)
    @inbounds for j in 1:d
        f = factors[j]
        for r in 1:m
            X_cand[j, r] = _bo_encode_value(f, raw_values[j][r])
        end
    end
    return X_cand, raw_values
end

function _bo_load_candidate_table(cand_dt::DataTable, factors::Vector{BOFactorSpec})
    d = length(factors)
    for f in factors
        has_column(cand_dt, String(f.name)) ||
            throw(ArgumentError("Candidate set table is missing factor column '$(f.name)'."))
    end
    nr = QFData.n_rows(cand_dt)
    keep = Int[]
    for r in 1:nr
        ok = true
        for f in factors
            v = column(cand_dt, f.name).data[r]
            if f.kind === :continuous || f.kind === :mixture
                (v isa Real && isfinite(v)) || (ok = false; break)
            else
                (v !== missing && !isempty(strip(string(v)))) || (ok = false; break)
            end
        end
        ok && push!(keep, r)
    end
    isempty(keep) && throw(ArgumentError("Candidate set table contains no complete rows."))
    m = length(keep)
    raw_values = Vector{Vector{Any}}(undef, d)
    X_cand = Matrix{Float64}(undef, d, m)
    for j in 1:d
        f = factors[j]
        col_data = column(cand_dt, f.name).data
        rv = Vector{Any}(undef, m)
        for (i, r) in enumerate(keep)
            val = (f.kind === :continuous || f.kind === :mixture) ? Float64(col_data[r]) : string(col_data[r])
            rv[i] = val
            X_cand[j, i] = _bo_encode_value(f, val)
        end
        raw_values[j] = rv
    end
    return X_cand, raw_values
end

# ---------------------------------------------------------------------------
# 5. Desirability, Acquisition Scoring, and Three-Phase Batch Selection
# ---------------------------------------------------------------------------

function _bo_eval_response_desirability(v::Float64, r::BOResponseSpec)
    return desirability(v, r.goal; lower = r.lower, middle = r.middle, upper = r.upper,
                        low_d = r.low_d, mid_d = r.mid_d, high_d = r.high_d, smooth = true)
end

function _bo_joint_desirability(vals::AbstractVector{Float64}, responses::Vector{BOResponseSpec})
    M = length(responses)
    w_sum = 0.0
    log_sum = 0.0
    @inbounds for k in 1:M
        r = responses[k]
        (r.goal === :none || r.importance <= 0.0) && continue
        dk = _bo_eval_response_desirability(vals[k], r)
        isfinite(dk) || return NaN
        w_sum += r.importance
        log_sum += r.importance * log(max(dk, 1e-12))
    end
    w_sum <= 0.0 && return 1.0
    return exp(log_sum / w_sum)
end

@inline function _bo_pair_maxpro_dist2(X1::Matrix{Float64}, i1::Int, X2::Matrix{Float64}, i2::Int,
                                       factors::Vector{BOFactorSpec})
    d = length(factors)
    eps_mp = 0.05
    log_sum = 0.0
    @inbounds for k in 1:d
        if factors[k].kind === :continuous || factors[k].kind === :mixture
            diff = X1[k, i1] - X2[k, i2]
            log_sum += log(diff * diff + eps_mp)
        else
            log_sum += log((X1[k, i1] == X2[k, i2] ? 0.0 : 1.0) + eps_mp)
        end
    end
    # Dimension-normalized geometric mean distance^2 (numerically safe for large d)
    return exp(log_sum / d)
end

function _bo_mark_used_candidates(X_cand::Matrix{Float64}, X_train::Matrix{Float64},
                                  factors::Vector{BOFactorSpec}; tol::Float64 = 1e-5)
    d, m = size(X_cand)
    n = size(X_train, 2)
    used = falses(m)
    @inbounds for c in 1:m
        for i in 1:n
            same = true
            for k in 1:d
                if factors[k].kind === :continuous || factors[k].kind === :mixture
                    abs(X_cand[k, c] - X_train[k, i]) > tol && (same = false; break)
                else
                    X_cand[k, c] != X_train[k, i] && (same = false; break)
                end
            end
            if same
                used[c] = true
                break
            end
        end
    end
    return used
end

function _bo_normal_qmc_draws(M::Int, S::Int)
    # Deterministic low-discrepancy normal draws (Halton primes -> inverse normal CDF)
    primes = (2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59, 61, 67, 71)
    Z = Matrix{Float64}(undef, M, S)
    nd = Distributions.Normal()
    for k in 1:M
        base = primes[mod1(k, length(primes))]
        for s in 1:S
            # Halton sequence u in (0, 1)
            f = 1.0
            u = 0.0
            idx = s
            while idx > 0
                f /= base
                u += f * (idx % base)
                idx = div(idx, base)
            end
            Z[k, s] = Distributions.quantile(nd, clamp(u, 1e-4, 1.0 - 1e-4))
        end
    end
    return Z
end

function score_bo_candidates(models::Vector{HeterogeneousGPModel},
                             responses::Vector{BOResponseSpec},
                             factors::Vector{BOFactorSpec},
                             constraints::Vector{BOLinearConstraint},
                             X_train::Matrix{Float64},
                             X_cand::Matrix{Float64},
                             raw_values::Vector{Vector{Any}},
                             best_obs_des::Float64;
                             ucb_eta::Float64 = 1.96,
                             n_mc::Int = 48)
    M = length(models)
    m = size(X_cand, 2)
    n = size(X_train, 2)

    pred_mean = Matrix{Float64}(undef, M, m)
    pred_sd = Matrix{Float64}(undef, M, m)
    for k in 1:M
        bo_gp_predict_batch!(@view(pred_mean[k, :]), @view(pred_sd[k, :]), models[k], X_cand)
    end

    Z = _bo_normal_qmc_draws(M, n_mc)
    bdes = Vector{Float64}(undef, m)
    bdes_sd = Vector{Float64}(undef, m)
    ei = Vector{Float64}(undef, m)
    ucb = Vector{Float64}(undef, m)
    mvar = Vector{Float64}(undef, m)
    maxpro = Vector{Float64}(undef, m)

    # Precompute response weights
    w = Float64[(r.goal === :none || r.importance <= 0.0) ? 0.0 : r.importance for r in responses]
    w_sum = sum(w)
    inv_w = w_sum > 0.0 ? 1.0 / w_sum : 0.0
    sig2_inv = Float64[1.0 / max(models[k].sigma2, 1e-12) for k in 1:M]
    inv_S = 1.0 / n_mc

    @inbounds for c in 1:m
        # 1. Propagate GP uncertainty through smooth joint desirability
        sum_d = 0.0
        sum_d2 = 0.0
        sum_ei = 0.0
        if w_sum > 0.0
            for s in 1:n_mc
                log_prod = 0.0
                for k in 1:M
                    wk = w[k]
                    wk == 0.0 && continue
                    yk = pred_mean[k, c] + pred_sd[k, c] * Z[k, s]
                    dk = _bo_eval_response_desirability(yk, responses[k])
                    log_prod += wk * log(max(dk, 1e-12))
                end
                ds = exp(log_prod * inv_w)
                sum_d += ds
                sum_d2 += ds * ds
                imp = ds - best_obs_des
                imp > 0.0 && (sum_ei += imp)
            end
            mu_d = sum_d * inv_S
            var_d = max(sum_d2 * inv_S - mu_d * mu_d, 0.0)
            sd_d = sqrt(var_d)
            bdes[c] = mu_d
            bdes_sd[c] = sd_d
            ei[c] = sum_ei * inv_S
            ucb[c] = mu_d + ucb_eta * sd_d
        else
            bdes[c] = 1.0
            bdes_sd[c] = 0.0
            ei[c] = 0.0
            ucb[c] = 1.0
        end

        # 2. Multimodel normalized prediction variance
        mv = 0.0
        for k in 1:M
            s_kc = pred_sd[k, c]
            mv += (s_kc * s_kc) * sig2_inv[k]
        end
        mvar[c] = mv

        # 3. Initial MaxPro space-filling score vs training runs (higher = better)
        inv_dist_sum = 0.0
        for i in 1:n
            mp2 = _bo_pair_maxpro_dist2(X_cand, c, X_train, i, factors)
            inv_dist_sum += 1.0 / max(mp2 * mp2, 1e-12)
        end
        maxpro[c] = 1.0 / max(inv_dist_sum / max(n, 1), 1e-12)
    end

    used = _bo_mark_used_candidates(X_cand, X_train, factors)
    conforms = _bo_check_conforms(raw_values, m, factors, constraints)

    return BOCandidateScores(X_cand, raw_values, pred_mean, pred_sd,
                             bdes, bdes_sd, ei, ucb, mvar, maxpro, used, conforms)
end

function _bo_batch_diversity_factor(X_cand::Matrix{Float64}, c::Int, chosen::Vector{Int},
                                    factors::Vector{BOFactorSpec})
    isempty(chosen) && return 1.0
    min_d2 = Inf
    @inbounds for ch in chosen
        d2 = _bo_pair_maxpro_dist2(X_cand, c, X_cand, ch, factors)
        d2 < min_d2 && (min_d2 = d2)
    end
    # Smooth Kriging-believer-like correlation repulsion near already-selected batch points
    return 1.0 - exp(-6.0 * max(min_d2 - 0.05, 0.0))
end

function bo_select_next_candidate(candidates::BOCandidateScores,
                                  X_train::Matrix{Float64},
                                  factors::Vector{BOFactorSpec},
                                  criterion::AbstractString,
                                  chosen::Vector{Int};
                                  include_nonconforming::Bool = false,
                                  allow_used::Bool = false,
                                  ucb_eta::Float64 = 1.96)
    m = size(candidates.X_cand, 2)
    n = size(X_train, 2)
    chosen_set = Set(chosen)
    best_idx = 0
    best_val = -Inf
    crit = lowercase(strip(criterion))

    for c in 1:m
        c in chosen_set && continue
        (!include_nonconforming && !candidates.conforms[c]) && continue
        (!allow_used && candidates.used[c]) && continue
        val = if crit in ("maxpro", "maxpro space filling", "space filling")
            # True sequential MaxPro against training + already chosen batch points
            inv_sum = 0.0
            @inbounds for i in 1:n
                mp2 = _bo_pair_maxpro_dist2(candidates.X_cand, c, X_train, i, factors)
                inv_sum += 1.0 / max(mp2 * mp2, 1e-12)
            end
            @inbounds for ch in chosen
                mp2 = _bo_pair_maxpro_dist2(candidates.X_cand, c, candidates.X_cand, ch, factors)
                inv_sum += 1.0 / max(mp2 * mp2, 1e-12)
            end
            1.0 / max(inv_sum, 1e-12)
        elseif crit in ("bayesian desirability", "max bayesian desirability", "desirability")
            div_f = isempty(chosen) ? 1.0 : _bo_batch_diversity_factor(candidates.X_cand, c, chosen, factors)
            candidates.bayes_desirability[c] * (0.25 + 0.75 * div_f)
        elseif crit in ("bayesian desirability std dev", "max bayesian desirability std dev", "desirability std dev")
            div_f = _bo_batch_diversity_factor(candidates.X_cand, c, chosen, factors)
            candidates.bayes_desirability_sd[c] * div_f
        elseif crit in ("multimodel prediction variance", "max multimodel prediction variance", "multimodel variance")
            div_f = _bo_batch_diversity_factor(candidates.X_cand, c, chosen, factors)
            candidates.multimodel_var[c] * div_f
        elseif crit in ("upper confidence bound", "ucb")
            div_f = _bo_batch_diversity_factor(candidates.X_cand, c, chosen, factors)
            (candidates.bayes_desirability[c] + ucb_eta * candidates.bayes_desirability_sd[c]) * (0.15 + 0.85 * div_f)
        else # "expected improvement"
            div_f = isempty(chosen) ? 1.0 : _bo_batch_diversity_factor(candidates.X_cand, c, chosen, factors)
            candidates.expected_improvement[c] * div_f
        end
        if isfinite(val) && val > best_val
            best_val = val
            best_idx = c
        end
    end
    return best_idx
end

function bo_autoselect_batch(models::Vector{HeterogeneousGPModel},
                             candidates::BOCandidateScores,
                             X_train::Matrix{Float64},
                             factors::Vector{BOFactorSpec},
                             best_obs_des::Float64,
                             batch_size::Int;
                             min_r2::Float64 = 0.25,
                             augmentation_method::Symbol = :auto,
                             include_nonconforming::Bool = false,
                             ucb_eta::Float64 = 1.96)
    k = clamp(batch_size, 1, 50)
    chosen = Int[]
    reasons = String[]

    all_good_r2 = !isempty(models) && all(m -> isfinite(m.loo_r2) && m.loo_r2 >= min_r2, models)
    max_ei = 0.0
    m = size(candidates.X_cand, 2)
    for c in 1:m
        (!include_nonconforming && !candidates.conforms[c]) && continue
        candidates.used[c] && continue
        candidates.expected_improvement[c] > max_ei && (max_ei = candidates.expected_improvement[c])
    end

    phase = if augmentation_method === :space_filling
        "Space Filling"
    elseif augmentation_method === :refine_model
        "Refine Model"
    elseif augmentation_method === :confirm_challenge
        "Confirm & Challenge"
    elseif !all_good_r2
        "Space Filling"
    elseif max_ei > 0.004 * max(1.0 - best_obs_des, 0.05)
        "Refine Model"
    else
        "Confirm & Challenge"
    end

    if phase == "Space Filling"
        for _ in 1:k
            idx = bo_select_next_candidate(candidates, X_train, factors, "MaxPro", chosen;
                                           include_nonconforming = include_nonconforming, ucb_eta = ucb_eta)
            idx == 0 && break
            push!(chosen, idx)
            push!(reasons, "MaxPro Space Filling")
        end
    elseif phase == "Refine Model"
        # Run 1: Expected Improvement; up to 2 runs: Max Bayesian Desirability Std Dev; rest: Multimodel Variance
        idx1 = bo_select_next_candidate(candidates, X_train, factors, "Expected Improvement", chosen;
                                        include_nonconforming = include_nonconforming, ucb_eta = ucb_eta)
        if idx1 > 0
            push!(chosen, idx1)
            push!(reasons, "Max Expected Improvement")
        end
        for b in 2:k
            crit, lbl = b <= 3 ? ("Bayesian Desirability Std Dev", "Max Bayesian Desirability Std Dev") :
                                 ("Multimodel Prediction Variance", "Max Multimodel Prediction Variance")
            idx = bo_select_next_candidate(candidates, X_train, factors, crit, chosen;
                                           include_nonconforming = include_nonconforming, ucb_eta = ucb_eta)
            idx == 0 && break
            push!(chosen, idx)
            push!(reasons, lbl)
        end
    else
        # Confirm & Challenge: Run 1 = Max Bayesian Desirability (allow replicating best); rest = Max Desirability Std Dev
        idx1 = bo_select_next_candidate(candidates, X_train, factors, "Bayesian Desirability", chosen;
                                        include_nonconforming = include_nonconforming, allow_used = true, ucb_eta = ucb_eta)
        if idx1 > 0
            push!(chosen, idx1)
            push!(reasons, candidates.used[idx1] ? "Replicate Best Training Run" : "Max Bayesian Desirability")
        end
        for _ in 2:k
            idx = bo_select_next_candidate(candidates, X_train, factors, "Bayesian Desirability Std Dev", chosen;
                                           include_nonconforming = include_nonconforming, ucb_eta = ucb_eta)
            idx == 0 && break
            push!(chosen, idx)
            push!(reasons, "Max Bayesian Desirability Std Dev")
        end
    end
    return phase, chosen, reasons
end

# ---------------------------------------------------------------------------
# 6. Top-level Entrypoint: bayesian_optimization_analyze
# ---------------------------------------------------------------------------

function _bo_parse_kernel_sym(s::Union{Symbol,AbstractString}, default::Symbol)
    k = lowercase(replace(strip(String(s)), r"[\s/_-]+" => ""))
    k in ("matern52", "matern5/2", "matern25") && return :matern52
    k in ("matern32", "matern3/2", "matern15") && return :matern32
    k in ("gaussian", "rbf", "sqexp", "squaredexponential") && return :gaussian
    k in ("exponential", "exp", "matern12") && return :exponential
    k == "cubic" && return :cubic
    k in ("anisotropic", "allpairwisecorrelations", "pairwise", "unstructured") && return :anisotropic
    k in ("equal", "equalcorrelations", "isotropic") && return :equal
    return default
end

"""
    bayesian_optimization_analyze(dt, ys, xs; kwargs...) -> BOAnalysisResult

Run the complete Bayesian Optimization workflow:
1. Extract factor specs (continuous, mixture, nominal, ordinal), response limits,
   and linear/mixture constraints from `dt`.
2. Fit heterogeneous Gaussian Process surrogates for each response with exact
   LOO cross-validation and factor sensitivity analysis.
3. Generate a feasible candidate set (using Hit-and-Run for mixture/linear
   constraints) or score a user-supplied `candidate_table`.
4. Evaluate uncertainty-propagated Bayesian Desirability and all 6 acquisition
   functions, and optionally auto-select a batch via the 3-phase strategy.
"""
function bayesian_optimization_analyze(
    dt::DataTable,
    ys::AbstractVector{Symbol},
    xs::AbstractVector{Symbol};
    iteration_col::Union{Nothing,Symbol} = nothing,
    cont_kernel::Union{Symbol,AbstractString} = :matern52,
    nom_kernel::Union{Symbol,AbstractString} = :equal,
    ord_kernel::Union{Symbol,AbstractString} = :equal,
    auto_batch::Bool = true,
    batch_size::Int = 4,
    min_r2::Float64 = 0.25,
    candidate_size::Int = 2000,
    include_nonconforming::Bool = false,
    ucb_eta::Float64 = 1.96,
    candidate_table::Union{Nothing,DataTable} = nothing,
    candidate_source::AbstractString = "generated",
    goal_overrides::Dict{Symbol,Symbol} = Dict{Symbol,Symbol}(),
    seed::Int = 42
)
    (!isempty(ys) && !isempty(xs)) ||
        throw(ArgumentError("Bayesian Optimization requires at least one Y response and at least one X factor."))
    ck = _bo_parse_kernel_sym(cont_kernel, :matern52)
    nk = _bo_parse_kernel_sym(nom_kernel, :equal)
    ok_k = _bo_parse_kernel_sym(ord_kernel, :equal)

    excl = Set(QFData.excluded_rows(dt))
    nr = QFData.n_rows(dt)
    train_rows = Int[]
    for r in 1:nr
        r in excl && continue
        valid = true
        for y in ys
            v = column(dt, y).data[r]
            (v isa Real && isfinite(v)) || (valid = false; break)
        end
        valid || continue
        for x in xs
            col = column(dt, x)
            v = col.data[r]
            if col.data_type === :Numeric && modeling_type(col) === :Continuous
                (v isa Real && isfinite(v)) || (valid = false; break)
            else
                (v !== missing && !isempty(strip(string(v)))) || (valid = false; break)
            end
        end
        valid && push!(train_rows, r)
    end
    n = length(train_rows)
    n >= 2 || throw(ArgumentError("Bayesian Optimization requires at least 2 complete non-excluded training rows."))

    factors = _bo_extract_factor_specs(dt, xs, train_rows; candidate_table = candidate_table)
    responses = _bo_extract_response_specs(dt, ys, train_rows; goal_overrides = goal_overrides)
    constraints = _bo_parse_linear_constraints(dt, factors, train_rows)
    d = length(factors)
    M = length(responses)

    # Encode training matrix X_train (d x n)
    X_train = Matrix{Float64}(undef, d, n)
    for j in 1:d
        f = factors[j]
        col_data = column(dt, f.name).data
        for (i, r) in enumerate(train_rows)
            X_train[j, i] = _bo_encode_value(f, col_data[r])
        end
    end

    # Track training iteration labels
    train_iters = Vector{Int}(undef, n)
    if iteration_col !== nothing && has_column(dt, String(iteration_col))
        ic_data = column(dt, iteration_col).data
        for (i, r) in enumerate(train_rows)
            v = ic_data[r]
            train_iters[i] = (v isa Real && isfinite(v)) ? round(Int, Float64(v)) : 0
        end
    else
        fill!(train_iters, 0)
    end

    # Fit one heterogeneous GP per response
    models = HeterogeneousGPModel[]
    Y_mat = Matrix{Float64}(undef, M, n)
    for (k, resp) in enumerate(responses)
        yv = Float64[Float64(column(dt, resp.name).data[r]) for r in train_rows]
        Y_mat[k, :] .= yv
        push!(models, fit_bo_gp(resp.name, factors, X_train, yv;
                                cont_kernel = ck, nom_kernel = nk, ord_kernel = ok_k))
    end

    # Observed joint desirability across training runs
    obs_des = Float64[_bo_joint_desirability(@view(Y_mat[:, i]), responses) for i in 1:n]
    best_i = argmax([isfinite(v) ? v : -Inf for v in obs_des])
    best_obs_des = isfinite(obs_des[best_i]) ? obs_des[best_i] : 0.0
    best_train_row = train_rows[best_i]

    # Candidate set: load external table or generate feasible set
    X_cand, raw_values = if candidate_table !== nothing
        _bo_load_candidate_table(candidate_table, factors)
    else
        generate_bo_candidate_set(factors, constraints, clamp(candidate_size, 50, 25000); seed = seed)
    end

    candidates = score_bo_candidates(models, responses, factors, constraints, X_train, X_cand,
                                     raw_values, best_obs_des; ucb_eta = ucb_eta)

    phase, sel_idx, sel_reasons = if auto_batch
        bo_autoselect_batch(models, candidates, X_train, factors, best_obs_des, batch_size;
                            min_r2 = min_r2, include_nonconforming = include_nonconforming, ucb_eta = ucb_eta)
    else
        all_ok = all(m -> isfinite(m.loo_r2) && m.loo_r2 >= min_r2, models)
        (all_ok ? "Refine Model" : "Space Filling", Int[], String[])
    end

    return BOAnalysisResult(responses, factors, constraints, train_rows, train_iters,
                            obs_des, best_obs_des, best_train_row, models, candidates,
                            candidate_source, sel_idx, sel_reasons, phase,
                            min_r2, ucb_eta, ck, nk, ok_k, include_nonconforming, seed)
end

# ---------------------------------------------------------------------------
# 7. Interactive GP Profiler, Batch Export & Startup Script Helpers
# ---------------------------------------------------------------------------

function bo_profile_evaluate(res::BOAnalysisResult, settings::AbstractDict; n_grid::Int = 25)
    d = length(res.factors)
    M = length(res.models)
    # Build current encoded vector
    cur_raw = Vector{Any}(undef, d)
    cur_enc = Vector{Float64}(undef, d)
    for (j, f) in enumerate(res.factors)
        raw = get(settings, String(f.name), get(settings, f.name, nothing))
        if raw === nothing
            if f.kind === :continuous || f.kind === :mixture
                # Default to best observed training row
                best_pos = findfirst(==(res.best_train_row), res.train_rows)
                idx = best_pos === nothing ? 1 : best_pos
                cur_enc[j] = res.models[1].X_train[j, idx]
                cur_raw[j] = _bo_decode_value(f, cur_enc[j])
            else
                best_pos = findfirst(==(res.best_train_row), res.train_rows)
                idx = best_pos === nothing ? 1 : best_pos
                cur_enc[j] = res.models[1].X_train[j, idx]
                cur_raw[j] = _bo_decode_value(f, cur_enc[j])
            end
        else
            cur_raw[j] = (f.kind === :continuous || f.kind === :mixture) ? Float64(raw) : string(raw)
            cur_enc[j] = _bo_encode_value(f, cur_raw[j])
        end
    end

    # Point predictions at current settings
    cur_means = Vector{Float64}(undef, M)
    cur_sds = Vector{Float64}(undef, M)
    cur_des_each = Vector{Float64}(undef, M)
    for k in 1:M
        μ, σ = bo_gp_predict(res.models[k], cur_enc)
        cur_means[k] = μ
        cur_sds[k] = σ
        cur_des_each[k] = _bo_eval_response_desirability(μ, res.responses[k])
    end
    cur_joint_des = _bo_joint_desirability(cur_means, res.responses)

    # Identify mixture sum constraints for proportional adjustment when slicing mixture factors
    mix_idx = Int[j for (j, f) in enumerate(res.factors) if f.kind === :mixture]
    mix_total = if length(mix_idx) >= 2
        s = sum(Float64(cur_raw[j]) for j in mix_idx)
        s > 0.0 ? s : 1.0
    else
        1.0
    end

    slices = Vector{Dict{String,Any}}(undef, d)
    x_buf = copy(cur_enc)
    y_buf = Vector{Float64}(undef, M)
    for j in 1:d
        f = res.factors[j]
        if f.kind === :continuous || f.kind === :mixture
            ng = clamp(n_grid, 5, 81)
            xs_grid = collect(range(f.low, f.high; length = ng))
            resp_means = [Vector{Float64}(undef, ng) for _ in 1:M]
            resp_lo = [Vector{Float64}(undef, ng) for _ in 1:M]
            resp_hi = [Vector{Float64}(undef, ng) for _ in 1:M]
            des_grid = Vector{Float64}(undef, ng)
            other_mix = f.kind === :mixture ? Int[k for k in mix_idx if k != j] : Int[]
            other_sum = isempty(other_mix) ? 0.0 : sum(Float64(cur_raw[k]) for k in other_mix)
            for (gi, xv) in enumerate(xs_grid)
                copyto!(x_buf, cur_enc)
                x_buf[j] = _bo_encode_value(f, xv)
                if !isempty(other_mix)
                    rem = max(mix_total - xv, 0.0)
                    for k in other_mix
                        vk = other_sum > 1e-12 ? (Float64(cur_raw[k]) / other_sum) * rem : rem / length(other_mix)
                        vk = clamp(vk, res.factors[k].low, res.factors[k].high)
                        x_buf[k] = _bo_encode_value(res.factors[k], vk)
                    end
                end
                for k in 1:M
                    μ, σ = bo_gp_predict(res.models[k], x_buf)
                    resp_means[k][gi] = μ
                    resp_lo[k][gi] = μ - 1.96 * σ
                    resp_hi[k][gi] = μ + 1.96 * σ
                    y_buf[k] = μ
                end
                des_grid[gi] = _bo_joint_desirability(y_buf, res.responses)
            end
            slices[j] = Dict{String,Any}(
                "factor" => String(f.name), "kind" => String(f.kind),
                "x" => xs_grid, "current" => Float64(cur_raw[j]),
                "low" => f.low, "high" => f.high,
                "means" => resp_means, "lo95" => resp_lo, "hi95" => resp_hi,
                "desirability" => des_grid,
            )
        else
            nl = length(f.levels)
            resp_means = [Vector{Float64}(undef, nl) for _ in 1:M]
            resp_lo = [Vector{Float64}(undef, nl) for _ in 1:M]
            resp_hi = [Vector{Float64}(undef, nl) for _ in 1:M]
            des_grid = Vector{Float64}(undef, nl)
            for li in 1:nl
                copyto!(x_buf, cur_enc)
                x_buf[j] = Float64(li)
                for k in 1:M
                    μ, σ = bo_gp_predict(res.models[k], x_buf)
                    resp_means[k][li] = μ
                    resp_lo[k][li] = μ - 1.96 * σ
                    resp_hi[k][li] = μ + 1.96 * σ
                    y_buf[k] = μ
                end
                des_grid[li] = _bo_joint_desirability(y_buf, res.responses)
            end
            slices[j] = Dict{String,Any}(
                "factor" => String(f.name), "kind" => String(f.kind),
                "levels" => f.levels, "current" => string(cur_raw[j]),
                "means" => resp_means, "lo95" => resp_lo, "hi95" => resp_hi,
                "desirability" => des_grid,
            )
        end
    end

    return Dict{String,Any}(
        "current_factors" => Dict(String(res.factors[j].name) => cur_raw[j] for j in 1:d),
        "current_means" => cur_means,
        "current_sds" => cur_sds,
        "current_desirabilities" => cur_des_each,
        "current_joint_desirability" => cur_joint_des,
        "slices" => slices,
    )
end

function _bo_col_ref(name::Symbol)
    s = String(name)
    return occursin(r"^[A-Za-z_][A-Za-z0-9_]*$", s) ? ":" * s : ":\"" * replace(s, "\"" => "\\\"") * "\"n"
end

function _bo_kernel_display(k::Symbol)
    k === :matern52 && return "Matern 5/2"
    k === :matern32 && return "Matern 3/2"
    k === :gaussian && return "Gaussian"
    k === :exponential && return "Exponential"
    k === :cubic && return "Cubic"
    k === :anisotropic && return "All Pairwise Correlations"
    return "Equal Correlations"
end

function bo_startup_script(res::BOAnalysisResult;
                           iteration_col::Union{Nothing,Symbol} = :Iteration,
                           batch_size::Int = 4,
                           candidate_size::Int = 5000,
                           candidate_path::AbstractString = "")
    y_refs = join([_bo_col_ref(r.name) for r in res.responses], ", ")
    x_refs = join([_bo_col_ref(f.name) for f in res.factors], ", ")
    parts = String[
        "Y( $y_refs )",
        "X( $x_refs )",
    ]
    iteration_col !== nothing && push!(parts, "Iteration( $(_bo_col_ref(iteration_col)) )")
    push!(parts, "Continuous Correlation Type( \"$(_bo_kernel_display(res.cont_kernel))\" )")
    push!(parts, "Nominal Correlation Type( \"$(_bo_kernel_display(res.nom_kernel))\" )")
    push!(parts, "Ordinal Correlation Type( \"$(_bo_kernel_display(res.ord_kernel))\" )")
    push!(parts, "Automatically Generate a Batch( 1 )")
    push!(parts, "Automatic Batch Size( $batch_size )")
    push!(parts, "Minimum RSquare( $(res.min_r2) )")
    push!(parts, "Include Runs that Do Not Conform to Constraints( $(res.include_nonconforming ? 1 : 0) )")
    push!(parts, "Candidate Set Size( $candidate_size )")
    if !isempty(strip(candidate_path))
        esc = replace(candidate_path, "\\" => "\\\\", "\"" => "\\\"")
        push!(parts, "Candidate Set Path( \"$esc\" )")
    end
    return "Bayesian Optimization( " * join(parts, ", ") * " );"
end

function _bo_ensure_column!(dt::DataTable, name::AbstractString, default_val, ::Type{T};
                            modeling_type::Symbol = :Continuous, data_type::Symbol = :Numeric) where {T}
    if has_column(dt, name)
        return column(dt, name)
    end
    nr = QFData.n_rows(dt)
    vec = Vector{T}(undef, nr)
    fill!(vec, default_val)
    col = Column(name, vec; modeling_type = modeling_type, data_type = data_type)
    add_column!(dt, col)
    return column(dt, name)
end

function bo_export_batch!(dt::DataTable, res::BOAnalysisResult,
                          indices::AbstractVector{Int}, reasons::AbstractVector{String};
                          custom_points::Dict{Int,Vector{Any}} = Dict{Int,Vector{Any}}(),
                          location::Symbol = :append,
                          randomize::Bool = true,
                          include_candidate_index::Bool = false,
                          include_reason::Bool = true,
                          include_pred_responses::Bool = false,
                          include_pred_sd::Bool = false,
                          save_desirability::Bool = true,
                          save_startup_script::Bool = true,
                          iteration_col::Symbol = :Iteration,
                          batch_size::Int = 4,
                          candidate_size::Int = 5000,
                          candidate_path::AbstractString = "",
                          seed::Int = 42)
    isempty(indices) && throw(ArgumentError("Current batch is empty; select at least one candidate run to export."))
    k = length(indices)
    d = length(res.factors)
    M = length(res.responses)
    order = collect(1:k)
    if randomize && k > 1
        rng = Random.MersenneTwister(seed)
        Random.shuffle!(rng, order)
    end
    ord_idx = Int[indices[i] for i in order]
    ord_rsn = String[i <= length(reasons) ? reasons[i] : "Custom Selection" for i in order]

    # Resolve factor values + predicted metrics for both candidate-set rows (c > 0) and custom profiler points (c < 0)
    raw_rows = Vector{Vector{Any}}(undef, k)
    pred_m = Matrix{Float64}(undef, M, k)
    pred_s = Matrix{Float64}(undef, M, k)
    pred_des = Vector{Float64}(undef, k)
    pred_des_sd = Vector{Float64}(undef, k)
    cand_row_ids = Vector{Union{Missing,Float64}}(undef, k)
    empty_b = zeros(Float64, d, 0)
    augs0 = [bo_augmented_state(res.models[r], empty_b) for r in 1:M]
    for (bi, c) in enumerate(ord_idx)
        if c > 0
            raw_rows[bi] = Any[res.candidates.raw_values[j][c] for j in 1:d]
            for r in 1:M
                pred_m[r, bi] = res.candidates.pred_mean[r, c]
                pred_s[r, bi] = res.candidates.pred_sd[r, c]
            end
            pred_des[bi] = res.candidates.bayes_desirability[c]
            pred_des_sd[bi] = res.candidates.bayes_desirability_sd[c]
            cand_row_ids[bi] = Float64(c)
        else
            rv = get(custom_points, c, nothing)
            rv === nothing && throw(ArgumentError("Missing custom batch point #$c."))
            raw_rows[bi] = rv
            x_enc = Float64[_bo_encode_value(res.factors[j], rv[j]) for j in 1:d]
            pt = bo_point_acquisitions(res, augs0, x_enc, empty_b; ucb_eta = res.ucb_eta)
            for r in 1:M
                pred_m[r, bi] = pt.means[r]
                pred_s[r, bi] = pt.sds[r]
            end
            pred_des[bi] = pt.bayes_des
            pred_des_sd[bi] = pt.bayes_des_sd
            cand_row_ids[bi] = missing
        end
    end

    iter_name = String(iteration_col)
    next_iter = isempty(res.train_iterations) ? 1 : (maximum(res.train_iterations) + 1)

    if location === :new_table
        cols = Column[]
        for r in res.responses
            src_col = column(dt, r.name)
            push!(cols, Column(String(r.name), Vector{Union{Missing,Float64}}(fill(missing, k));
                               modeling_type = :Continuous, data_type = :Numeric,
                               properties = copy(src_col.properties)))
        end
        for (j, f) in enumerate(res.factors)
            src_col = column(dt, f.name)
            if f.kind === :continuous || f.kind === :mixture
                vals = Vector{Union{Missing,Float64}}([Float64(raw_rows[bi][j]) for bi in 1:k])
                push!(cols, Column(String(f.name), vals; modeling_type = :Continuous, data_type = :Numeric,
                                   properties = copy(src_col.properties)))
            else
                vals = String[string(raw_rows[bi][j]) for bi in 1:k]
                push!(cols, Column(String(f.name), vals; modeling_type = src_col.modeling_type,
                                   data_type = :Character, properties = copy(src_col.properties)))
            end
        end
        push!(cols, Column(iter_name, fill(Float64(next_iter), k); modeling_type = :Ordinal, data_type = :Numeric))
        if include_candidate_index
            push!(cols, Column("Candidate Set Row", cand_row_ids; modeling_type = :Ordinal, data_type = :Numeric))
        end
        if include_reason
            push!(cols, Column("Reason Added", ord_rsn; modeling_type = :Nominal, data_type = :Character))
        end
        if include_pred_responses
            for (r_i, r) in enumerate(res.responses)
                push!(cols, Column("Pred $(r.name)", pred_m[r_i, :]; modeling_type = :Continuous, data_type = :Numeric))
            end
        end
        if include_pred_sd
            for (r_i, r) in enumerate(res.responses)
                push!(cols, Column("Pred Std Dev $(r.name)", pred_s[r_i, :]; modeling_type = :Continuous, data_type = :Numeric))
            end
        end
        if save_desirability
            push!(cols, Column("Pred Bayesian Desirability", pred_des; modeling_type = :Continuous, data_type = :Numeric))
            push!(cols, Column("Pred Desirability Std Dev", pred_des_sd; modeling_type = :Continuous, data_type = :Numeric))
        end
        return DataTable("$(dt.name) - Batch $next_iter"; columns = cols)
    end

    # Append directly to existing table
    _bo_ensure_column!(dt, iter_name, 0.0, Union{Missing,Float64}; modeling_type = :Ordinal, data_type = :Numeric)
    if include_candidate_index
        _bo_ensure_column!(dt, "Candidate Set Row", missing, Union{Missing,Float64}; modeling_type = :Ordinal, data_type = :Numeric)
    end
    if include_reason
        _bo_ensure_column!(dt, "Reason Added", "", Union{Missing,String}; modeling_type = :Nominal, data_type = :Character)
    end
    if include_pred_responses
        for r in res.responses
            _bo_ensure_column!(dt, "Pred $(r.name)", missing, Union{Missing,Float64}; modeling_type = :Continuous, data_type = :Numeric)
        end
    end
    if include_pred_sd
        for r in res.responses
            _bo_ensure_column!(dt, "Pred Std Dev $(r.name)", missing, Union{Missing,Float64}; modeling_type = :Continuous, data_type = :Numeric)
        end
    end
    if save_desirability
        des_col = _bo_ensure_column!(dt, "Desirability", missing, Union{Missing,Float64};
                                     modeling_type = :Continuous, data_type = :Numeric)
        for (ti, r) in enumerate(res.train_rows)
            if isfinite(res.obs_desirability[ti])
                des_col.data[r] = res.obs_desirability[ti]
            end
        end
        _bo_ensure_column!(dt, "Pred Bayesian Desirability", missing, Union{Missing,Float64};
                           modeling_type = :Continuous, data_type = :Numeric)
    end

    n_before = QFData.n_rows(dt)
    add_rows!(dt, k)
    for bi in 1:k
        row = n_before + bi
        for (j, f) in enumerate(res.factors)
            col = column(dt, f.name)
            val = raw_rows[bi][j]
            col.data[row] = (f.kind === :continuous || f.kind === :mixture) ? Float64(val) : string(val)
        end
        column(dt, iter_name).data[row] = Float64(next_iter)
        if include_candidate_index
            column(dt, "Candidate Set Row").data[row] = cand_row_ids[bi]
        end
        if include_reason
            column(dt, "Reason Added").data[row] = ord_rsn[bi]
        end
        if include_pred_responses
            for (r_i, r) in enumerate(res.responses)
                column(dt, "Pred $(r.name)").data[row] = pred_m[r_i, bi]
            end
        end
        if include_pred_sd
            for (r_i, r) in enumerate(res.responses)
                column(dt, "Pred Std Dev $(r.name)").data[row] = pred_s[r_i, bi]
            end
        end
        if save_desirability
            column(dt, "Pred Bayesian Desirability").data[row] = pred_des[bi]
        end
    end

    if save_startup_script
        sc_src = bo_startup_script(res; iteration_col = iteration_col, batch_size = batch_size,
                                   candidate_size = candidate_size, candidate_path = candidate_path)
        sc_name = "Bayes Opt Start Up Script for Next Batch"
        idx = findfirst(s -> s.name == sc_name, dt.table_scripts)
        if idx === nothing
            push!(dt.table_scripts, TableScript(sc_name, sc_src))
        else
            dt.table_scripts[idx] = TableScript(sc_name, sc_src)
        end
    end
    return dt
end

# ---------------------------------------------------------------------------
# 8. Augmented GP Conditioning (Kriging Believer), Batch Customizer Profilers,
#    Formula Column Export & Candidate Set Table Export
# ---------------------------------------------------------------------------

struct AugmentedGPState
    X_all::Matrix{Float64}    # d x (n + b)
    chol_L::Matrix{Float64}   # (n + b) x (n + b)
end

function bo_augmented_state(gp::HeterogeneousGPModel, X_batch::Matrix{Float64})
    d, n = size(gp.X_train)
    b = size(X_batch, 2)
    if b == 0
        return AugmentedGPState(gp.X_train, gp.chol_L)
    end
    X_all = hcat(gp.X_train, X_batch)
    nb = n + b
    R = Matrix{Float64}(undef, nb, nb)
    _bo_fill_corr!(R, X_all, gp.factors, gp.theta, gp.nugget,
                   gp.cont_kernel, gp.nom_kernel, gp.ord_kernel, gp.cat_corr)
    F = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(R); check = false)
    if !LinearAlgebra.issuccess(F)
        _bo_fill_corr!(R, X_all, gp.factors, gp.theta, max(gp.nugget, 1e-3),
                       gp.cont_kernel, gp.nom_kernel, gp.ord_kernel, gp.cat_corr)
        F = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(R))
    end
    return AugmentedGPState(X_all, Matrix{Float64}(F.L))
end

function bo_augmented_predict(gp::HeterogeneousGPModel, aug::AugmentedGPState,
                              x_encoded::AbstractVector{Float64})
    # Under Kriging Believer (setting pseudo-observations at X_batch to current GP mean),
    # the predictive mean is unchanged while the conditional variance contracts around X_batch.
    n = length(gp.y_train)
    nb = size(aug.X_all, 2)
    r_all = Vector{Float64}(undef, nb)
    _bo_corr_vec!(r_all, aug.X_all, x_encoded, gp.factors, gp.theta,
                  gp.cont_kernel, gp.nom_kernel, gp.ord_kernel, gp.cat_corr)
    μ = gp.intercept + LinearAlgebra.dot(@view(r_all[1:n]), gp.alpha)
    v = LinearAlgebra.LowerTriangular(aug.chol_L) \ r_all
    s2 = max(gp.sigma2 * (1.0 + gp.nugget - LinearAlgebra.dot(v, v)), 1e-12)
    return μ, sqrt(s2)
end

function bo_point_acquisitions(res::BOAnalysisResult,
                               augs::Vector{AugmentedGPState},
                               x_encoded::AbstractVector{Float64},
                               X_batch::Matrix{Float64};
                               ucb_eta::Float64 = 1.96,
                               Z::Matrix{Float64} = _bo_normal_qmc_draws(length(res.models), 48))
    M = length(res.models)
    n_mc = size(Z, 2)
    means = Vector{Float64}(undef, M)
    sds = Vector{Float64}(undef, M)
    for k in 1:M
        μ, σ = bo_augmented_predict(res.models[k], augs[k], x_encoded)
        means[k] = μ
        sds[k] = σ
    end
    w = Float64[(r.goal === :none || r.importance <= 0.0) ? 0.0 : r.importance for r in res.responses]
    w_sum = sum(w)
    inv_w = w_sum > 0.0 ? 1.0 / w_sum : 0.0
    sum_d = 0.0; sum_d2 = 0.0; sum_ei = 0.0
    if w_sum > 0.0
        @inbounds for s in 1:n_mc
            lp = 0.0
            for k in 1:M
                wk = w[k]
                wk == 0.0 && continue
                dk = _bo_eval_response_desirability(means[k] + sds[k] * Z[k, s], res.responses[k])
                lp += wk * log(max(dk, 1e-12))
            end
            ds = exp(lp * inv_w)
            sum_d += ds
            sum_d2 += ds * ds
            imp = ds - res.best_obs_desirability
            imp > 0.0 && (sum_ei += imp)
        end
        mu_d = sum_d / n_mc
        sd_d = sqrt(max(sum_d2 / n_mc - mu_d * mu_d, 0.0))
        ei_v = sum_ei / n_mc
        ucb_v = mu_d + ucb_eta * sd_d
    else
        mu_d = 1.0; sd_d = 0.0; ei_v = 0.0; ucb_v = 1.0
    end
    # Multimodel Prediction Std Dev (normalized across response residual scales)
    mm_var = 0.0
    for k in 1:M
        mm_var += (sds[k] * sds[k]) / max(res.models[k].sigma2, 1e-12)
    end
    mm_sd = sqrt(max(mm_var, 0.0))
    # Augmented MaxPro criterion against training + current batch
    X_all = isempty(X_batch) ? res.models[1].X_train : hcat(res.models[1].X_train, X_batch)
    nb = size(X_all, 2)
    d = length(res.factors)
    inv_sum = 0.0
    @inbounds for i in 1:nb
        log_s = 0.0
        for j in 1:d
            if res.factors[j].kind === :continuous || res.factors[j].kind === :mixture
                diff = x_encoded[j] - X_all[j, i]
                log_s += log(diff * diff + 0.05)
            else
                log_s += log((x_encoded[j] == X_all[j, i] ? 0.0 : 1.0) + 0.05)
            end
        end
        mp2 = exp(log_s / d)
        inv_sum += 1.0 / max(mp2 * mp2, 1e-12)
    end
    maxpro_v = 1.0 / max(inv_sum / max(nb, 1), 1e-12)
    return (means = means, sds = sds, bayes_des = mu_d, bayes_des_sd = sd_d,
            ei = ei_v, ucb = ucb_v, multimodel_sd = mm_sd, maxpro = maxpro_v)
end

"""
    bo_rescore_candidates_augmented!(res, X_batch; ucb_eta)

Recompute augmented prediction standard deviations and all 6 acquisition
functions across the entire candidate set conditioned on `X_batch` (Kriging
Believer variance contraction + sequential MaxPro distance).
"""
function bo_rescore_candidates_augmented!(res::BOAnalysisResult, X_batch::Matrix{Float64};
                                          ucb_eta::Float64 = res.ucb_eta, n_mc::Int = 48)
    M = length(res.models)
    cand = res.candidates
    m = size(cand.X_cand, 2)
    augs = [bo_augmented_state(res.models[k], X_batch) for k in 1:M]
    for k in 1:M
        gp = res.models[k]
        aug = augs[k]
        nb = size(aug.X_all, 2)
        r_vec = Vector{Float64}(undef, nb)
        v_vec = Vector{Float64}(undef, nb)
        Ltri = LinearAlgebra.LowerTriangular(aug.chol_L)
        base_var = 1.0 + gp.nugget
        @inbounds for c in 1:m
            _bo_corr_vec!(r_vec, aug.X_all, @view(cand.X_cand[:, c]), gp.factors, gp.theta,
                          gp.cont_kernel, gp.nom_kernel, gp.ord_kernel, gp.cat_corr)
            copyto!(v_vec, r_vec)
            LinearAlgebra.ldiv!(Ltri, v_vec)
            s2 = max(gp.sigma2 * (base_var - LinearAlgebra.dot(v_vec, v_vec)), 1e-12)
            cand.pred_sd[k, c] = sqrt(s2)
        end
    end

    Z = _bo_normal_qmc_draws(M, n_mc)
    w = Float64[(r.goal === :none || r.importance <= 0.0) ? 0.0 : r.importance for r in res.responses]
    w_sum = sum(w)
    inv_w = w_sum > 0.0 ? 1.0 / w_sum : 0.0
    sig2_inv = Float64[1.0 / max(res.models[k].sigma2, 1e-12) for k in 1:M]
    inv_S = 1.0 / n_mc
    X_all = isempty(X_batch) ? res.models[1].X_train : hcat(res.models[1].X_train, X_batch)
    nb = size(X_all, 2)

    @inbounds for c in 1:m
        sum_d = 0.0; sum_d2 = 0.0; sum_ei = 0.0
        if w_sum > 0.0
            for s in 1:n_mc
                lp = 0.0
                for k in 1:M
                    wk = w[k]
                    wk == 0.0 && continue
                    yk = cand.pred_mean[k, c] + cand.pred_sd[k, c] * Z[k, s]
                    dk = _bo_eval_response_desirability(yk, res.responses[k])
                    lp += wk * log(max(dk, 1e-12))
                end
                ds = exp(lp * inv_w)
                sum_d += ds
                sum_d2 += ds * ds
                imp = ds - res.best_obs_desirability
                imp > 0.0 && (sum_ei += imp)
            end
            mu_d = sum_d * inv_S
            sd_d = sqrt(max(sum_d2 * inv_S - mu_d * mu_d, 0.0))
            cand.bayes_desirability[c] = mu_d
            cand.bayes_desirability_sd[c] = sd_d
            cand.expected_improvement[c] = sum_ei * inv_S
            cand.ucb[c] = mu_d + ucb_eta * sd_d
        end
        mv = 0.0
        for k in 1:M
            sk = cand.pred_sd[k, c]
            mv += (sk * sk) * sig2_inv[k]
        end
        cand.multimodel_var[c] = sqrt(max(mv, 0.0))
        inv_dist_sum = 0.0
        for i in 1:nb
            mp2 = _bo_pair_maxpro_dist2(cand.X_cand, c, X_all, i, res.factors)
            inv_dist_sum += 1.0 / max(mp2 * mp2, 1e-12)
        end
        cand.maxpro_score[c] = 1.0 / max(inv_dist_sum / max(nb, 1), 1e-12)
    end
    return cand
end

"""
    bo_customizer_profile_evaluate(res, settings, X_batch; n_grid=21, ucb_eta=1.96)

Evaluate both the Augmented Prediction Profiler (response means + augmented
95% CI bands) and the Augmented Acquisition Functions Profiler (all 6
acquisition functions sliced across each factor) for the Batch Customizer.
"""
function bo_customizer_profile_evaluate(res::BOAnalysisResult,
                                        settings::AbstractDict,
                                        X_batch::Matrix{Float64};
                                        n_grid::Int = 21,
                                        ucb_eta::Float64 = res.ucb_eta)
    d = length(res.factors)
    M = length(res.models)
    augs = [bo_augmented_state(res.models[k], X_batch) for k in 1:M]
    Z = _bo_normal_qmc_draws(M, 32)

    cur_raw = Vector{Any}(undef, d)
    cur_enc = Vector{Float64}(undef, d)
    best_pos = findfirst(==(res.best_train_row), res.train_rows)
    bidx = best_pos === nothing ? 1 : best_pos
    for (j, f) in enumerate(res.factors)
        raw = get(settings, String(f.name), get(settings, f.name, nothing))
        if raw === nothing
            cur_enc[j] = res.models[1].X_train[j, bidx]
            cur_raw[j] = _bo_decode_value(f, cur_enc[j])
        else
            cur_raw[j] = (f.kind === :continuous || f.kind === :mixture) ? Float64(raw) : string(raw)
            cur_enc[j] = _bo_encode_value(f, cur_raw[j])
        end
    end

    cur_pt = bo_point_acquisitions(res, augs, cur_enc, X_batch; ucb_eta = ucb_eta, Z = Z)

    mix_idx = Int[j for (j, f) in enumerate(res.factors) if f.kind === :mixture]
    mix_total = length(mix_idx) >= 2 ? max(sum(Float64(cur_raw[j]) for j in mix_idx), 1e-9) : 1.0

    slices = Vector{Dict{String,Any}}(undef, d)
    x_buf = copy(cur_enc)
    for j in 1:d
        f = res.factors[j]
        if f.kind === :continuous || f.kind === :mixture
            ng = clamp(n_grid, 5, 41)
            xs_grid = collect(range(f.low, f.high; length = ng))
            resp_means = [Vector{Float64}(undef, ng) for _ in 1:M]
            resp_lo = [Vector{Float64}(undef, ng) for _ in 1:M]
            resp_hi = [Vector{Float64}(undef, ng) for _ in 1:M]
            acq_des = Vector{Float64}(undef, ng)
            acq_sd = Vector{Float64}(undef, ng)
            acq_ei = Vector{Float64}(undef, ng)
            acq_ucb = Vector{Float64}(undef, ng)
            acq_mm = Vector{Float64}(undef, ng)
            acq_mp = Vector{Float64}(undef, ng)
            other_mix = f.kind === :mixture ? Int[k for k in mix_idx if k != j] : Int[]
            other_sum = isempty(other_mix) ? 0.0 : sum(Float64(cur_raw[k]) for k in other_mix)
            for (gi, xv) in enumerate(xs_grid)
                copyto!(x_buf, cur_enc)
                x_buf[j] = _bo_encode_value(f, xv)
                if !isempty(other_mix)
                    rem = max(mix_total - xv, 0.0)
                    for k in other_mix
                        vk = other_sum > 1e-12 ? (Float64(cur_raw[k]) / other_sum) * rem : rem / length(other_mix)
                        vk = clamp(vk, res.factors[k].low, res.factors[k].high)
                        x_buf[k] = _bo_encode_value(res.factors[k], vk)
                    end
                end
                pt = bo_point_acquisitions(res, augs, x_buf, X_batch; ucb_eta = ucb_eta, Z = Z)
                for k in 1:M
                    resp_means[k][gi] = pt.means[k]
                    resp_lo[k][gi] = pt.means[k] - 1.96 * pt.sds[k]
                    resp_hi[k][gi] = pt.means[k] + 1.96 * pt.sds[k]
                end
                acq_des[gi] = pt.bayes_des
                acq_sd[gi] = pt.bayes_des_sd
                acq_ei[gi] = pt.ei
                acq_ucb[gi] = pt.ucb
                acq_mm[gi] = pt.multimodel_sd
                acq_mp[gi] = pt.maxpro
            end
            slices[j] = Dict{String,Any}(
                "factor" => String(f.name), "kind" => String(f.kind),
                "x" => xs_grid, "current" => Float64(cur_raw[j]),
                "low" => f.low, "high" => f.high,
                "means" => resp_means, "lo95" => resp_lo, "hi95" => resp_hi,
                "desirability" => acq_des, "desirability_sd" => acq_sd,
                "ei" => acq_ei, "ucb" => acq_ucb,
                "multimodel_sd" => acq_mm, "maxpro" => acq_mp,
            )
        else
            nl = length(f.levels)
            resp_means = [Vector{Float64}(undef, nl) for _ in 1:M]
            resp_lo = [Vector{Float64}(undef, nl) for _ in 1:M]
            resp_hi = [Vector{Float64}(undef, nl) for _ in 1:M]
            acq_des = Vector{Float64}(undef, nl)
            acq_sd = Vector{Float64}(undef, nl)
            acq_ei = Vector{Float64}(undef, nl)
            acq_ucb = Vector{Float64}(undef, nl)
            acq_mm = Vector{Float64}(undef, nl)
            acq_mp = Vector{Float64}(undef, nl)
            for li in 1:nl
                copyto!(x_buf, cur_enc)
                x_buf[j] = Float64(li)
                pt = bo_point_acquisitions(res, augs, x_buf, X_batch; ucb_eta = ucb_eta, Z = Z)
                for k in 1:M
                    resp_means[k][li] = pt.means[k]
                    resp_lo[k][li] = pt.means[k] - 1.96 * pt.sds[k]
                    resp_hi[k][li] = pt.means[k] + 1.96 * pt.sds[k]
                end
                acq_des[li] = pt.bayes_des
                acq_sd[li] = pt.bayes_des_sd
                acq_ei[li] = pt.ei
                acq_ucb[li] = pt.ucb
                acq_mm[li] = pt.multimodel_sd
                acq_mp[li] = pt.maxpro
            end
            slices[j] = Dict{String,Any}(
                "factor" => String(f.name), "kind" => String(f.kind),
                "levels" => f.levels, "current" => string(cur_raw[j]),
                "means" => resp_means, "lo95" => resp_lo, "hi95" => resp_hi,
                "desirability" => acq_des, "desirability_sd" => acq_sd,
                "ei" => acq_ei, "ucb" => acq_ucb,
                "multimodel_sd" => acq_mm, "maxpro" => acq_mp,
            )
        end
    end

    return Dict{String,Any}(
        "current_factors" => Dict(String(res.factors[j].name) => cur_raw[j] for j in 1:d),
        "current_means" => cur_pt.means,
        "current_sds" => cur_pt.sds,
        "current_acquisitions" => Dict{String,Any}(
            "bayes_desirability" => cur_pt.bayes_des,
            "bayes_desirability_sd" => cur_pt.bayes_des_sd,
            "expected_improvement" => cur_pt.ei,
            "ucb" => cur_pt.ucb,
            "multimodel_sd" => cur_pt.multimodel_sd,
            "maxpro" => cur_pt.maxpro,
        ),
        "slices" => slices,
    )
end

"""
    bo_save_gp_formulas!(dt, res; response=nothing, include_variance=false) -> Vector{String}

Save Gaussian Process prediction columns (and optionally prediction variance
columns) onto `dt` for one named response or all responses in `res`.
"""
function bo_save_gp_formulas!(dt::DataTable, res::BOAnalysisResult;
                              response::Union{Nothing,Symbol} = nothing,
                              include_variance::Bool = false)
    nr = QFData.n_rows(dt)
    d = length(res.factors)
    saved = String[]
    targets = response === nothing ? res.models : [m for m in res.models if m.response === response]
    isempty(targets) && throw(ArgumentError("Response model '$(response)' not found."))

    for gp in targets
        preds = Vector{Union{Missing,Float64}}(undef, nr)
        vars = Vector{Union{Missing,Float64}}(undef, nr)
        x_enc = Vector{Float64}(undef, d)
        for r in 1:nr
            ok = true
            for (j, f) in enumerate(res.factors)
                v = column(dt, f.name).data[r]
                if f.kind === :continuous || f.kind === :mixture
                    if v isa Real && isfinite(v)
                        x_enc[j] = _bo_encode_value(f, Float64(v))
                    else
                        ok = false; break
                    end
                else
                    if v !== missing && !isempty(strip(string(v)))
                        x_enc[j] = _bo_encode_value(f, string(v))
                    else
                        ok = false; break
                    end
                end
            end
            if ok
                μ, σ = bo_gp_predict(gp, x_enc)
                preds[r] = μ
                vars[r] = σ * σ
            else
                preds[r] = missing
                vars[r] = missing
            end
        end
        p_name = "Pred Formula $(gp.response)"
        if has_column(dt, p_name)
            column(dt, p_name).data .= preds
        else
            add_column!(dt, Column(p_name, preds; modeling_type = :Continuous, data_type = :Numeric,
                                   properties = [Notes("Gaussian Process prediction ($(_bo_kernel_display(gp.cont_kernel)))")]))
        end
        push!(saved, p_name)
        if include_variance
            v_name = "Pred Variance $(gp.response)"
            if has_column(dt, v_name)
                column(dt, v_name).data .= vars
            else
                add_column!(dt, Column(v_name, vars; modeling_type = :Continuous, data_type = :Numeric,
                                       properties = [Notes("Gaussian Process prediction variance")]))
            end
            push!(saved, v_name)
        end
    end
    return saved
end

"""
    bo_export_candidates(res, selected_indices; max_rows=50000) -> DataTable

Export the complete scored Candidate Set (factor settings, Order Added,
conformance/used flags, all 6 acquisition criteria, predicted response means,
augmented prediction std devs, and 95% confidence intervals) as a `DataTable`.
"""
function bo_export_candidates(res::BOAnalysisResult, selected_indices::AbstractVector{Int};
                              max_rows::Int = 50000)
    cand = res.candidates
    m = min(size(cand.X_cand, 2), max_rows)
    order_map = Dict{Int,Int}()
    for (pos, idx) in enumerate(selected_indices)
        order_map[idx] = pos
    end
    order_col = Vector{Union{Missing,Float64}}(undef, m)
    for c in 1:m
        order_col[c] = haskey(order_map, c) ? Float64(order_map[c]) : missing
    end
    cols = Column[
        Column("Candidate Row", Float64.(1:m); modeling_type = :Ordinal, data_type = :Numeric),
        Column("Order Added", order_col; modeling_type = :Ordinal, data_type = :Numeric),
    ]
    for (j, f) in enumerate(res.factors)
        if f.kind === :continuous || f.kind === :mixture
            push!(cols, Column(String(f.name), Float64[Float64(cand.raw_values[j][c]) for c in 1:m];
                               modeling_type = :Continuous, data_type = :Numeric))
        else
            push!(cols, Column(String(f.name), String[string(cand.raw_values[j][c]) for c in 1:m];
                               modeling_type = f.kind === :ordinal ? :Ordinal : :Nominal, data_type = :Character))
        end
    end
    push!(cols, Column("Bayesian Desirability", cand.bayes_desirability[1:m]))
    push!(cols, Column("Bayesian Desirability Std Dev", cand.bayes_desirability_sd[1:m]))
    push!(cols, Column("Multimodel Prediction Std Dev", cand.multimodel_var[1:m]))
    push!(cols, Column("MaxPro Space Filling Criterion", cand.maxpro_score[1:m]))
    push!(cols, Column("Expected Improvement", cand.expected_improvement[1:m]))
    push!(cols, Column("Upper Confidence Bound", cand.ucb[1:m]))
    for (k, r) in enumerate(res.responses)
        pm = cand.pred_mean[k, 1:m]
        ps = cand.pred_sd[k, 1:m]
        push!(cols, Column("Pred $(r.name)", pm))
        push!(cols, Column("Pred Std Dev $(r.name)", ps))
        push!(cols, Column("Lower 95% $(r.name)", pm .- 1.96 .* ps))
        push!(cols, Column("Upper 95% $(r.name)", pm .+ 1.96 .* ps))
    end
    return DataTable("Candidate Set - Export"; columns = cols)
end
