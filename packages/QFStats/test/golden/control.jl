# Control charts and Pareto: constants against the standard tables, XBar / R / S / IM / MR limits
# by the textbook factors (A2, D3 / D4, B3 / B4, E2), UWMA / EWMA variance identities, attribute
# chart limits by formula, Western Electric / Westgard patterns, CUSUM by hand, OC curves by the
# builtins' formulas, Pareto ordering.
using Distributions
using Random
using Statistics

@testset "golden: control charts and Pareto" begin
    @testset "constants" begin
        cc = control_constants(2)
        @test cc.d2 ≈ 2 / sqrt(pi) atol = 1e-4
        @test cc.d3 ≈ 0.8525 atol = 2e-3
        @test cc.c4 ≈ 0.7979 atol = 1e-4
        @test cc.d4 ≈ 0.954 atol = 2e-3
        c5 = control_constants(5)
        @test c5.d2 ≈ 2.326 atol = 2e-3
        @test c5.d3 ≈ 0.864 atol = 2e-3
        @test c5.c4 ≈ 0.9400 atol = 1e-4
        @test c5.d4 ≈ 2.257 atol = 3e-3
        c10 = control_constants(10)
        @test c10.d2 ≈ 3.078 atol = 2e-3
        @test c10.d3 ≈ 0.797 atol = 2e-3
        @test c10.c4 ≈ 0.9727 atol = 1e-4
        @test_throws ArgumentError control_constants(1)
    end

    @testset "XBar, R, S" begin
        rng = MersenneTwister(71)
        n = 5; m = 20
        x = 10 .+ randn(rng, n * m)
        g = repeat(1:m; inner = n)
        xb = xbar_chart(x, g)
        rc = r_chart(x, g)
        means = [mean(x[g .== i]) for i in 1:m]
        ranges = [maximum(x[g .== i]) - minimum(x[g .== i]) for i in 1:m]
        d2 = control_constants(5).d2
        @test xb.statistic ≈ means && xb.labels == collect(1:m) && all(xb.sizes .== 5)
        @test xb.mean ≈ mean(x) && xb.sigma ≈ mean(ranges) / d2 && xb.sigma_source == "average of ranges"
        @test xb.ucl[1] ≈ mean(x) + 3 * mean(ranges) / d2 / sqrt(5)
        @test (xb.ucl[1] - xb.mean) / mean(ranges) ≈ 0.577 atol = 1e-3                 # A2(5)
        @test rc.statistic ≈ ranges && rc.center[1] ≈ mean(ranges)
        @test rc.ucl[1] / mean(ranges) ≈ 2.114 atol = 2e-3                                  # D4(5)
        @test rc.lcl[1] == 0.0                                                             # D3(5) = 0
        xs = xbar_chart(x, g; sigma_from = :std)
        ss = s_chart(x, g)
        sds = [std(x[g .== i]) for i in 1:m]
        c4 = control_constants(5).c4
        @test xs.sigma ≈ mean(sds) / c4 && xs.sigma_source == "average of unbiased standard deviations"
        @test ss.center[1] ≈ mean(sds) && ss.lcl[1] == 0.0                                 # B3(5) = 0
        @test ss.ucl[1] / mean(sds) ≈ 2.089 atol = 2e-3                                    # B4(5)
        chunk = xbar_chart(x; sample_size = 5)
        @test chunk.statistic ≈ means && chunk.lcl ≈ xb.lcl
        giv = xbar_chart(x, g; sigma = 1.0, center = 10.0)
        @test giv.sigma == 1.0 && giv.sigma_source == "specified" && giv.ucl[1] ≈ 10 + 3 / sqrt(5)
        @test_throws ArgumentError xbar_chart(x, g; sigma_from = :nope)
        @test_throws ArgumentError xbar_chart(x, g[1:10])
    end

    @testset "IM, MR, Levey Jennings, run, presummarize" begin
        x = [10.2, 9.8, 10.5, 10.1, 9.7, 10.3, 10.0, 9.9, 10.4, 10.2]
        im = individual_chart(x)
        mr = moving_range_chart(x)
        mrs = abs.(diff(x))
        d2 = control_constants(2).d2
        @test im.sigma ≈ mean(mrs) / d2 && im.sigma_source == "average moving range"
        @test im.ucl[1] ≈ mean(x) + 3 * mean(mrs) / d2 && im.lcl[1] ≈ mean(x) - 3 * mean(mrs) / d2
        @test (im.ucl[1] - im.mean) / mean(mrs) ≈ 2.66 atol = 1e-2                       # E2 = 3 / d2
        @test isnan(mr.statistic[1]) && mr.statistic[2:end] ≈ mrs
        @test mr.center[1] ≈ mean(mrs) && mr.lcl[1] == 0.0
        @test mr.ucl[1] / mean(mrs) ≈ 3.267 atol = 2e-3                                    # D4(2)
        med = individual_chart(x; median_moving_range = true)
        @test med.sigma ≈ median(mrs) / control_constants(2).d4 && med.sigma_source == "median moving range"
        sp3 = individual_chart(x; range_span = 3)
        mr3 = [maximum(x[(i - 2):i]) - minimum(x[(i - 2):i]) for i in 3:10]
        @test sp3.sigma ≈ mean(mr3) / control_constants(3).d2
        lj = levey_jennings_chart(x)
        @test lj.sigma ≈ std(x) && lj.ucl[1] ≈ mean(x) + 3 * std(x)
        overall_im = individual_chart(x; sigma_from = :overall)
        overall_mr = moving_range_chart(x; sigma_from = :overall)
        @test overall_im.sigma_source == overall_mr.sigma_source == lj.sigma_source
        @test overall_im.ucl ≈ lj.ucl && overall_mr.center[1] ≈ d2 * std(x)
        @test isequal(overall_mr.statistic, mr.statistic)
        @test moving_range_chart(x; median_moving_range = true).sigma ≈ med.sigma
        @test_throws ArgumentError individual_chart(x; sigma_from = :invalid)
        g = repeat(1:5; inner = 2)
        lj2 = levey_jennings_chart(x, g)
        @test lj2.statistic ≈ [mean(x[g .== i]) for i in 1:5] && lj2.ucl[1] ≈ mean(x) + 3 * std(x) / sqrt(2)
        run = run_chart(x, g)
        @test run.kind === :run && all(isnan, run.ucl) && run.center[1] ≈ mean(x)
        pm = presummarize_chart(x, g; on = :means)
        @test pm.kind === :im && pm.statistic ≈ [mean(x[g .== i]) for i in 1:5] && pm.labels == collect(1:5)
        ps = presummarize_chart(x, g; on = :std_devs, chart = :mr)
        @test ps.kind === :mr && length(ps.statistic) == 5
        @test_throws ArgumentError presummarize_chart(x, g; on = :nope)
    end

    @testset "UWMA, EWMA" begin
        rng = MersenneTwister(72)
        x = randn(rng, 60); g = repeat(1:20; inner = 3)
        uw = uwma_chart(x, g; span = 4)
        means = [mean(x[g .== i]) for i in 1:20]
        @test uw.statistic[1] ≈ means[1] && uw.statistic[2] ≈ mean(means[1:2]) && uw.statistic[10] ≈ mean(means[7:10])
        @test uw.stat_sigma[10] ≈ uw.sigma / sqrt(3 * 4) && uw.stat_sigma[1] ≈ uw.sigma / sqrt(3)
        ew = ewma_chart(x, g; weight = 0.3)
        z = uw.mean; zs = Float64[]
        for i in 1:20
            z = 0.3 * means[i] + 0.7 * z
            push!(zs, z)
        end
        @test ew.statistic ≈ zs
        λ = 0.3
        @test ew.stat_sigma[20] ≈ ew.sigma * sqrt(λ / (2 - λ) * (1 - (1 - λ)^40) / 3)     # closed form, constant n
        @test ew.stat_sigma[1] ≈ λ * ew.sigma / sqrt(3)
        @test_throws ArgumentError ewma_chart(x, g; weight = 1.5)
        @test_throws ArgumentError uwma_chart(x, g; span = 0)
    end

    @testset "attribute charts" begin
        counts = [4, 2, 5, 3, 6, 1, 3, 4]
        sizes = fill(50, 8)
        p = p_chart(counts, sizes)
        pbar = sum(counts) / sum(sizes)
        @test p.average ≈ pbar && p.statistic ≈ counts ./ 50
        @test p.ucl[1] ≈ pbar + 3 * sqrt(pbar * (1 - pbar) / 50) && p.lcl[1] == 0.0
        pp = p_chart(counts ./ 50, sizes)                                           # proportions in
        @test pp.counts ≈ Float64.(counts) && pp.ucl ≈ p.ucl
        np = np_chart(counts, 50)
        @test np.center[1] ≈ 50 * pbar && np.ucl[1] ≈ 50 * pbar + 3 * sqrt(50 * pbar * (1 - pbar))
        npa = np_chart(counts, 50; center = 4.0)                                    # NP( Avg( 4 ) )
        @test npa.center[1] ≈ 4.0 && npa.ucl[1] ≈ 4 + 3 * sqrt(4 * (1 - 0.08))
        c = c_chart(counts)
        @test c.average ≈ mean(counts) && c.ucl[1] ≈ mean(counts) + 3 * sqrt(mean(counts)) && c.lcl[1] == 0.0
        u = u_chart(counts, [10, 10, 20, 20, 10, 10, 20, 20])
        ubar = sum(counts) / 120
        @test u.statistic[3] ≈ 5 / 20 && u.center[1] ≈ ubar && u.ucl[3] ≈ ubar + 3 * sqrt(ubar / 20)
        @test_throws ArgumentError p_chart([60], [50])
        @test_throws ArgumentError u_chart(counts, [10])
    end

    @testset "tests and rules" begin
        n = 30
        center = zeros(n); sig = ones(n)
        s = zeros(n); s[5] = 3.5
        @test western_electric(s, center, sig; tests = [1]) == [(test = 1, index = 5)]
        s2 = vcat(fill(0.5, 9), fill(-0.5, 21))
        we2 = western_electric(s2, center, sig; tests = [2])
        @test (test = 2, index = 9) in we2 && (test = 2, index = 18) in we2 && !((test = 2, index = 8) in we2)
        s3 = Float64[1:6..., fill(0.0, 24)...]
        @test (test = 3, index = 6) in western_electric(s3, center, sig; tests = [3])
        s4 = [isodd(i) ? 0.5 : -0.5 for i in 1:n]
        @test (test = 4, index = 14) in western_electric(s4, center, sig; tests = [4])
        s5 = zeros(n); s5[10] = 2.5; s5[12] = 2.2
        @test western_electric(s5, center, sig; tests = [5]) == [(test = 5, index = 12)]
        s6 = zeros(n); s6[[20, 21, 23, 24]] .= 1.5
        @test western_electric(s6, center, sig; tests = [6]) == [(test = 6, index = 24)]
        s7 = fill(0.3, n)
        @test (test = 7, index = 15) in western_electric(s7, center, sig; tests = [7])
        s8 = [isodd(i) ? 1.5 : -1.5 for i in 1:n]
        @test (test = 8, index = 8) in western_electric(s8, center, sig; tests = [8])
        @test isempty(western_electric(zeros(n), center, sig; tests = [1, 2, 3, 4, 5, 6, 8]))
        @test (test = 7, index = 15) in western_electric(zeros(n), center, sig; tests = [7])   # 15 points within Zone C
        @test_throws ArgumentError western_electric(s, center, sig; tests = [9])
        w = westgard_rules(s, center, sig)
        @test (rule = :r1_3s, index = 5) in w && (rule = :r1_2s, index = 5) in w
        s22 = zeros(n); s22[3] = 2.5; s22[4] = 2.1
        @test (rule = :r2_2s, index = 4) in westgard_rules(s22, center, sig; rules = [:r2_2s])
        sr = zeros(n); sr[6] = 2.5; sr[7] = -2.5
        @test westgard_rules(sr, center, sig; rules = [:r_4s]) == [(rule = :r_4s, index = 7)]
        s41 = zeros(n); s41[11:14] .= -1.2
        @test westgard_rules(s41, center, sig; rules = [:r4_1s]) == [(rule = :r4_1s, index = 14)]
        s10 = vcat(zeros(5), fill(0.2, 10), zeros(15))
        @test westgard_rules(s10, center, sig; rules = [:r10_x]) == [(rule = :r10_x, index = 15)]
        @test test_description(1) == "One point beyond Zone A" && test_description(:r10_x) == "Rule 10 X"
        xb = xbar_chart(vcat(randn(MersenneTwister(1), 45), fill(8.0, 5)), repeat(1:10; inner = 5);
                        tests = true, westgard = true)
        @test any(h -> h.test == 1 && h.index == 10, xb.tests)
        @test any(h -> h.rule == :r1_3s && h.index == 10, xb.westgard)
    end

    @testset "CUSUM" begin
        x = [10.0, 10.2, 9.9, 10.4, 10.6, 10.5, 10.8, 10.7, 10.9, 11.0]
        cs = cusum_chart(x; target = 10.0, sigma = 0.4, h = 4, shift = 1)
        z = (x .- 10) ./ 0.4
        hi = zeros(10); lo = zeros(10); sp = 0.0; sm = 0.0
        for i in 1:10
            sp = max(0, sp + z[i] - 0.5); sm = max(0, sm - z[i] - 0.5)
            hi[i] = sp; lo[i] = sm
        end
        @test cs.high ≈ hi && cs.low ≈ lo && cs.k == 0.5 && cs.h == 4
        @test cs.signals == [i for i in 1:10 if hi[i] > 4] == [8, 9, 10]
        one = cusum_chart(x; target = 10.0, sigma = 0.4, two_sided = false)
        @test isempty(one.low) && one.high ≈ hi
        du = cusum_chart(x; target = 10.0, sigma = 0.4, h = 4, data_units = true)
        @test du.high ≈ hi .* 0.4 && du.h ≈ 1.6 && du.scale ≈ 0.4
        fir = cusum_chart(x; target = 10.0, sigma = 0.4, head_start = 2.0)
        @test fir.high[1] ≈ max(0, 2 + z[1] - 0.5)
        @test_throws ArgumentError cusum_chart(x; h = 0)
    end

    @testset "OC curves" begin
        oc = oc_curve(:xbar; lcl = -3, ucl = 3, n = 1, sigma = 1, center = 0)
        i0 = argmin(abs.(oc.x))
        @test oc.detection[i0] ≈ 2 * ccdf(Normal(), 3) atol = 1e-6
        @test oc.xlabel == "Process Mean"
        ocn = oc_curve(:xbar; lcl = 47, ucl = 52, n = 5, sigma = 1, center = 50, xrange = (49, 49))
        @test ocn.beta[1] ≈ cdf(Normal(), (52 - 49) / (1 / sqrt(5))) - cdf(Normal(), (47 - 49) / (1 / sqrt(5)))
        occ = oc_curve(:c; lcl = 5, ucl = 9, xrange = (7, 7))
        @test occ.beta[1] ≈ cdf(Poisson(7.0), 9) - cdf(Poisson(7.0), 4)
        ocp = oc_curve(:p; lcl = 0.02, ucl = 0.2, n = 50, xrange = (0.1, 0.1))
        @test ocp.beta[1] ≈ cdf(Binomial(50, 0.1), 10) - cdf(Binomial(50, 0.1), 0)
        ocnp = oc_curve(:np; lcl = 1, ucl = 10, n = 50, xrange = (5, 5))
        @test ocnp.beta[1] ≈ cdf(Binomial(50, 0.1), 10) - cdf(Binomial(50, 0.1), 0)
        ocu = oc_curve(:u; lcl = 0.5, ucl = 2.5, n = 4, xrange = (1.5, 1.5))
        @test ocu.beta[1] ≈ cdf(Poisson(6.0), 10) - cdf(Poisson(6.0), 1)
        @test_throws ArgumentError oc_curve(:r; lcl = 0, ucl = 1)
    end

    @testset "Pareto" begin
        causes = ["b", "a", "c", "a", "b", "a", missing, "d"]
        pr = pareto_counts(causes)
        @test pr.causes == ["a", "b", "c", "d"] && pr.counts == [3, 2, 1, 1]
        @test pr.percent ≈ 100 .* [3, 2, 1, 1] ./ 7 && pr.cum_percent[end] ≈ 100 && pr.total == 7
        pf = pareto_counts(["x", "y", "x"]; freq = [2, 5, 1], sample_size = 10)
        @test pf.causes == ["y", "x"] && pf.counts == [5, 3] && pf.per_unit ≈ [0.5, 0.3] && pf.sample_size == 10
        @test all(isnan, pr.per_unit)
        @test_throws ArgumentError pareto_counts(["x"]; freq = [1, 2])
        @test_throws ArgumentError pareto_counts(Any[missing])
    end
end
