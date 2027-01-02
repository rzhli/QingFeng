function _logistic4(xvalue, rate, midpoint, lower, upper)
    fraction = inv(1 + exp(clamp(-rate * (xvalue - midpoint), -700.0, 700.0)))
    return lower + (upper - lower) * fraction
end

function _parallel_curve(doses, responses, membership, initial)
    function evaluate(parameters)
        rate, lower, upper = parameters[1:3]
        residual = similar(responses)
        jacobian = zeros(length(doses), length(parameters))
        for row in eachindex(doses)
            position = 3 + membership[row]
            offset = doses[row] - parameters[position]
            fraction = _logistic4(offset, rate, 0, 0, 1)
            change = (upper - lower) * fraction * (1 - fraction)
            residual[row] = lower + (upper - lower) * fraction - responses[row]
            jacobian[row, 1] = offset * change
            jacobian[row, 2] = 1 - fraction
            jacobian[row, 3] = fraction
            jacobian[row, position] = -rate * change
        end
        return residual, jacobian
    end
    objective(parameters) = sum(abs2, first(evaluate(parameters)))
    function gradient!(storage, parameters)
        residual, jacobian = evaluate(parameters)
        storage .= 2 .* (jacobian' * residual)
    end
    fit = Optim.optimize(objective, gradient!, initial, Optim.LBFGS(), Optim.Options(iterations = 1500))
    estimates = Optim.minimizer(fit)
    errors, derivatives = evaluate(estimates)
    Optim.converged(fit) && estimates[2] < estimates[3] && _rank(derivatives) == length(estimates) ||
        throw(ArgumentError("Logistic 4P did not converge to an identifiable curve. Check dose coverage and response range."))
    return (; parameters = estimates, sse = sum(abs2, errors), information_inverse = inv(Symmetric(derivatives' * derivatives)))
end

function bioassay(doses, responses, groups; reference = "", lower_ratio = 0.8, upper_ratio = 1.25, alpha = 0.05)
    0 < lower_ratio < 1 < upper_ratio && 0 < alpha < 0.5 || throw(ArgumentError("Invalid ratio limits or alpha."))
    levels = unique(groups)
    length(levels) >= 2 || throw(ArgumentError("Parallelism requires at least two groups."))
    isempty(reference) && (reference = first(levels))
    reference in levels || throw(ArgumentError("Unknown reference group: $reference."))
    levels = vcat(reference, filter(!=(reference), levels))
    membership = [findfirst(==(label), levels) for label in groups]
    separate = map(eachindex(levels)) do index
        keep = findall(==(index), membership)
        values, observed = doses[keep], responses[keep]
        lower, upper = extrema(observed)
        length(values) >= 5 && length(unique(values)) >= 4 && upper > lower ||
            throw(ArgumentError("$(levels[index]) needs five observations, four distinct doses and nonconstant responses."))
        rate = copysign(8.0 / (maximum(values) - minimum(values)), cov(values, observed))
        _parallel_curve(values, observed, ones(Int, length(values)), [rate, lower, upper, median(values)])
    end
    initial = vcat([mean(fit.parameters[index] for fit in separate) for index in 1:3],
                   [fit.parameters[4] for fit in separate])
    parallel = _parallel_curve(doses, responses, membership, initial)
    full_sse = sum(fit.sse for fit in separate)
    denominator = length(responses) - 4length(levels)
    numerator = 3 * (length(levels) - 1)
    full_mse = full_sse / denominator
    full_mse > 0 || throw(ArgumentError("No residual variation for the parallelism test."))
    statistic = max(0.0, parallel.sse - full_sse) / numerator / full_mse
    probability = ccdf(FDist(numerator, denominator), statistic)
    parallel_df = denominator + numerator
    covariance = parallel.information_inverse .* (parallel.sse / parallel_df)
    potencies = map(eachindex(levels)) do index
        position = index + 3
        midpoint = parallel.parameters[position]
        relative = 10.0^(parallel.parameters[4] - midpoint)
        variance = covariance[4, 4] + covariance[position, position] - 2covariance[position, 4]
        error = log(10.0) * sqrt(max(0.0, variance))
        halfwidth = quantile(TDist(parallel_df), 1 - alpha / 2) * error
        (; group = levels[index], midpoint, midpoint_se = sqrt(covariance[position, position]),
           potency = 10.0^midpoint, relative, stderr = relative * error,
           low = relative * exp(-halfwidth), high = relative * exp(halfwidth))
    end
    equivalence = NamedTuple[]
    for index in 2:length(levels), (position, label) in enumerate(("Growth Rate", "Lower Asymptote", "Upper Asymptote"))
        test, control = separate[index], separate[1]
        estimate, baseline = test.parameters[position], control.parameters[position]
        valid = estimate * baseline > 0
        ratio = valid ? estimate / baseline : NaN
        error = valid ? sqrt(full_mse * (test.information_inverse[position, position] / estimate^2 +
                                        control.information_inverse[position, position] / baseline^2)) : NaN
        halfwidth = quantile(TDist(denominator), 1 - alpha) * error
        low, high = ratio * exp(-halfwidth), ratio * exp(halfwidth)
        push!(equivalence, (; group = levels[index], parameter = label, ratio, low, high,
                             equivalent = valid ? lower_ratio < low && high < upper_ratio : missing))
    end
    return (; levels, separate, parallel, full_mse, covariance, statistic, probability, numerator, denominator,
             potencies, equivalence, reference, lower_ratio, upper_ratio, alpha)
end


function _batch_reml(design, batches, response, unbounded)
    repeats = size(first(batches), 1)
    repeats > 1 && all(batch -> size(batch, 1) == repeats, batches) ||
        throw(ArgumentError("Balanced random-intercept REML requires the same number of observations per group (at least two)."))
    means = Float64[mean(batch[:, response]) for batch in batches]
    fit = _ls(design, means)
    between_df = length(means) - fit.rank
    within_df = (repeats - 1) * length(means)
    within_ss = sum(sum(abs2, batch[:, response] .- center) for (batch, center) in zip(batches, means))
    residual = within_ss / within_df
    mean_variance = fit.sse / between_df
    component = mean_variance - residual / repeats
    boundary = !unbounded && component < 0
    if boundary
        component = 0.0
        residual = (within_ss + repeats * fit.sse) / (within_df + between_df)
        mean_variance = residual / repeats
    end
    degrees = boundary ? within_df + between_df : between_df
    covariance = mean_variance .* fit.xtx_inv
    errors = sqrt.(diag(covariance))
    tests = fit.beta ./ errors
    probabilities = [2 * ccdf(TDist(degrees), abs(statistic)) for statistic in tests]
    return (; beta = fit.beta, covariance, errors, tests, probabilities, degrees, component, residual, boundary,
             repeats, within_df, between_df, means)
end


_f2(test, reference) = 100 - 25 * log10(1 + mean(abs2, test .- reference))

function _bootstrap_f2(rng, batch, control, samples, alpha)
    function resample(matrix)
        rows = rand(rng, axes(matrix, 1), size(matrix, 1))
        return vec(mean(view(matrix, rows, :); dims = 1))
    end
    scores = [_f2(resample(batch), resample(control)) for _ in 1:samples]
    return quantile(scores, [alpha / 2, 1 - alpha / 2])
end

function _weibull_growth(times, values)
    function prediction(parameters)
        shape = exp(parameters[2])
        fractions = [iszero(time) ? 0.0 : -expm1(-exp(clamp(shape * (log(time) - parameters[1]), -50, 50))) for time in times]
        asymptote = dot(values, fractions) / sum(abs2, fractions)
        return asymptote, asymptote .* fractions
    end
    loss(parameters) = sum(abs2, last(prediction(parameters)) .- values)
    fit = Optim.optimize(loss, [log(median(times)), 0.0], Optim.NelderMead(), Optim.Options(iterations = 1500))
    parameters = Optim.minimizer(fit)
    asymptote, fitted = prediction(parameters)
    estimates = vcat(asymptote, exp.(parameters))
    Optim.converged(fit) && all(value -> isfinite(value) && value > 0, estimates) ||
        throw(ArgumentError("Weibull growth is not identifiable for this profile."))
    return (; estimates, fitted, sse = sum(abs2, fitted .- values))
end

function _run_groups(table, group)
    labels = column(table, group).data
    grouped = Dict{String,Vector{Int}}()
    names = String[]
    for row in eachindex(labels)
        (table.row_states.excluded[row] || ismissing(labels[row])) && continue
        name = string(labels[row])
        haskey(grouped, name) || push!(names, name)
        push!(get!(grouped, name, Int[]), row)
    end
    isempty(names) && throw(ArgumentError("No usable groups."))
    return names, [grouped[name] for name in names]
end

function _run_responses(table, responses, rows, name)
    values = hcat([column(table, response).data[rows] for response in responses]...)
    all(value -> value isa Real && isfinite(value), values) || throw(ArgumentError("Incomplete responses in $name."))
    return Matrix{Float64}(values)
end

function _mixture_column(table, name)
    role = get_property(column(table, name), DesignRole)
    return !isnothing(role) && role.role == "Mixture"
end

function _run_terms(design, point)
    coded = (point .- design.origin) ./ design.scale
    return Float64[prod(index -> coded[index], term; init = 1.0) for term in design.terms]
end

function _run_design(table, names, rows, factors, mixture, terms)
    length(mixture) != 1 || throw(ArgumentError("Include all mixture components in the model."))
    all(name -> column(table, name).modeling_type === :Continuous && column(table, name).data_type === :Numeric, factors) ||
        throw(ArgumentError("Between-run factors must be continuous numeric columns."))
    points = Vector{Float64}[]
    included = Int[]
    for (index, indices) in enumerate(rows)
        values = [unique(column(table, name).data[indices]) for name in factors]
        all(items -> all(ismissing, items), values) && continue
        all(items -> length(items) == 1 && first(items) isa Real && isfinite(first(items)), values) ||
            throw(ArgumentError("Factor settings must be complete and constant within $(names[index])."))
        point = Float64[first(items) for items in values]
        isempty(mixture) || isapprox(sum(point[mixture]), 1.0; atol = 1e-8) ||
            throw(ArgumentError("Mixture components must sum to one in $(names[index])."))
        push!(included, index)
        push!(points, point)
    end
    isempty(points) && throw(ArgumentError("No groups with complete design settings."))
    low, high = Float64[], Float64[]
    origin, scale = zeros(length(factors)), ones(length(factors))
    for (index, name) in enumerate(factors)
        code = get_property(column(table, name), Coding)
        bounds = isnothing(code) ? extrema(point[index] for point in points) : (code.low, code.high)
        push!(low, first(bounds))
        push!(high, last(bounds))
        if index in mixture
            isnothing(code) && throw(ArgumentError("Mixture component $name requires Coding bounds."))
            0 <= code.low < code.high <= 1 && all(point -> code.low - 1e-8 <= point[index] <= code.high + 1e-8, points) ||
                throw(ArgumentError("Invalid mixture range for $name."))
        elseif !isnothing(code)
            origin[index] = (code.low + code.high) / 2
            scale[index] = (code.high - code.low) / 2
        end
    end
    if !isempty(mixture)
        remainder = 1 - sum(low[mixture])
        remainder > 0 || throw(ArgumentError("Mixture lower bounds leave no free fraction."))
        origin[mixture] = low[mixture]
        scale[mixture] .= remainder
    end
    labels = [isempty(term) ? "Intercept" : join(string.(factors[term]), " * ") for term in terms]
    design = (; factors, mixture, origin, scale, low, high, points, terms, labels, included)
    matrix = permutedims(hcat([_run_terms(design, point) for point in points]...))
    return (; design..., matrix)
end

function _joint_optimum(design, models, targets)
    all(target -> !isnothing(target) && target.goal == "Match Target" &&
        !any(isnothing, (target.lower, target.middle, target.upper)) && target.lower < target.middle < target.upper, targets) || return nothing
    weights = [something(target.importance, 1.0) for target in targets]
    any(>(0), weights) || return nothing
    function score(point)
        terms = _run_terms(design, point)
        scores = [desirability(dot(model.beta, terms), :match_target; lower = target.lower, middle = target.middle,
                     upper = target.upper, low_d = target.low_d, mid_d = target.mid_d, high_d = target.high_d, smooth = true)
                  for (model, target) in zip(models, targets)]
        return overall_desirability(scores, weights)
    end
    candidates = filter(point -> all(design.low .<= point) && all(point .<= design.high), design.points)
    isempty(candidates) && return nothing
    point = copy(argmax(score, candidates))
    for step in 0.5 .^ (1:17)
        for _ in 1:8
            previous = copy(point)
            for index in eachindex(point), direction in (-1, 1)
                partners = index in design.mixture ? design.mixture : (0,)
                for partner in partners
                    partner == index && continue
                    candidate = copy(point)
                    candidate[index] = clamp(point[index] + direction * step * (design.high[index] - design.low[index]),
                                             design.low[index], design.high[index])
                    if partner != 0
                        candidate[partner] += point[index] - candidate[index]
                        design.low[partner] - 1e-10 <= candidate[partner] <= design.high[partner] + 1e-10 || continue
                    end
                    score(candidate) > score(point) && (point = candidate)
                end
            end
            previous == point && break
        end
    end
    return (; point, score = score(point), predicted = [dot(model.beta, _run_terms(design, point)) for model in models])
end

function fit_random_intercept(table, responses, effects, group; no_intercept = false, unbounded = true)
    all(effect -> isempty(effect.nest) && all(==(:mixture), effect.attributes), effects) ||
        throw(ArgumentError("REML supports continuous between-group effects and one random intercept."))
    factors = unique(reduce(vcat, [effect.terms for effect in effects]))
    allunique([responses; factors; group]) || throw(ArgumentError("Use distinct responses, factors and group."))
    mixture = findall(name -> _mixture_column(table, name) || any(effect -> :mixture in effect.attributes && effect.terms == [name], effects), factors)
    terms = [Int[findfirst(==(name), factors) for name in effect.terms] for effect in effects]
    no_intercept || pushfirst!(terms, Int[])
    names, rows = _run_groups(table, group)
    design = _run_design(table, names, rows, factors, mixture, terms)
    size(design.matrix, 1) > length(terms) && _rank(design.matrix) == length(terms) ||
        throw(ArgumentError("REML needs more independent groups than terms and a full-rank design. For all mixture main effects remove the intercept."))
    batches = [_run_responses(table, responses, rows[index], names[index]) for index in design.included]
    models = [_batch_reml(design.matrix, batches, index, unbounded) for index in eachindex(responses)]
    targets = [get_property(column(table, response), ResponseLimits) for response in responses]
    optimum = _joint_optimum(design, models, targets)
    return (; design, models, targets, optimum, names = names[design.included], omitted = length(names) - length(batches))
end

function _curve_subset(matrix, observed, required)
    total = length(observed)
    function evaluate(selected)
        parameters = length(selected) + 1
        total > parameters + 1 || return nothing
        fit = _ls(matrix[:, selected], observed)
        fit.rank == length(selected) || return nothing
        aicc = total * log(max(fit.sse / total, eps())) + 2parameters * total / (total - parameters - 1)
        beta = zeros(size(matrix, 2))
        beta[selected] = fit.beta
        return (; beta, selected, aicc, rmse = sqrt(fit.sse / (total - fit.rank)))
    end
    best = evaluate(collect(1:required))
    isnothing(best) && throw(ArgumentError("Insufficient independent groups for Curve DOE. Check the factors or omit Z."))
    while true
        previous = best
        for index in setdiff(axes(matrix, 2), previous.selected)
            candidate = evaluate([previous.selected; index])
            !isnothing(candidate) && candidate.aicc < best.aicc && (best = candidate)
        end
        best.aicc < previous.aicc || return best
    end
end

function fit_profiles(table, responses, factors, group; times, mode, reference = "", samples = 2500, alpha = 0.1, seed = 1)
    mode in (:f2, :weibull) || throw(ArgumentError("Choose F2 Analysis or Weibull Growth."))
    length(responses) == length(times) >= 3 && all(isfinite, times) && first(times) >= 0 && all(>(0), diff(times)) ||
        throw(ArgumentError("Supply three or more increasing nonnegative times, one per response."))
    allunique([responses; factors; group]) || throw(ArgumentError("Use distinct Y, Z and Group columns."))
    names, rows = _run_groups(table, group)
    batches = [_run_responses(table, responses, indices, name) for (indices, name) in zip(rows, names)]
    profiles = [vec(mean(batch; dims = 1)) for batch in batches]
    similarity, growth, curves = NamedTuple[], NamedTuple[], NamedTuple[]
    if mode === :f2
        length(names) >= 2 && all(batch -> size(batch, 1) >= 2, batches) ||
            throw(ArgumentError("F2 bootstrap needs at least two groups with two or more profiles each."))
        0 < alpha < 1 && isinteger(samples) && 100 <= samples <= 100_000 && isinteger(seed) && 0 <= seed <= typemax(Int32) ||
            throw(ArgumentError("Require 0 < alpha < 1, 100–100000 bootstrap samples and a nonnegative integer seed."))
        isempty(reference) && (reference = first(names))
        control = findfirst(==(reference), names)
        isnothing(control) && throw(ArgumentError("Unknown reference group: $reference."))
        order = [control; setdiff(eachindex(names), [control])]
        names, rows, batches, profiles = names[order], rows[order], batches[order], profiles[order]
        rng = MersenneTwister(Int(seed))
        for index in 2:length(names)
            low, high = _bootstrap_f2(rng, batches[index], first(batches), Int(samples), alpha)
            push!(similarity, (; score = _f2(profiles[index], profiles[1]), low, high))
        end
    else
        count(>(0), times) >= 3 || throw(ArgumentError("Weibull growth needs three positive times."))
        for profile in profiles
            push!(growth, _weibull_growth(times, profile))
        end
    end
    design = nothing
    if !isempty(factors)
        length(factors) <= 12 || throw(ArgumentError("Curve DOE supports up to 12 continuous factors."))
        mixture = findall(name -> _mixture_column(table, name), factors)
        process = setdiff(eachindex(factors), mixture)
        terms = isempty(mixture) ? [Int[]] : [[index] for index in mixture]
        required = length(terms)
        for term in copy(terms), index in process
            push!(terms, [term; index])
        end
        append!(terms, [[left, right] for left in process for right in process if left < right])
        use = mode === :f2 ? (2:length(names)) : eachindex(names)
        design = _run_design(table, names[use], rows[use], factors, mixture, terms)
        function add_curve(label, values)
            fit = _curve_subset(design.matrix, values[design.included], required)
            push!(curves, (; name = label, fit))
        end
        if mode === :f2
            add_curve("F2", Float64[item.score for item in similarity])
        else
            for (index, label) in enumerate(("Asymptote", "Scale", "Shape"))
                add_curve(label, Float64[item.estimates[index] for item in growth])
            end
        end
    end
    return (; names, profiles, similarity, growth, curves, design)
end

