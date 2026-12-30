# Design construction and evaluation: full factorial counts and patterns, the
# reference 2^(5-2) pattern set, resolutions and
# aliasing, Plackett-Burman orthogonality, CCD axial values and Box-Behnken
# structure, D-/I-optimal custom designs, Evaluate Design diagnostics.
using Distributions
using LinearAlgebra

@testset "golden: design of experiments" begin
    A = continuous_factor("Feed Rate", 10, 15)
    B = continuous_factor("Catalyst", 1, 2)
    C = continuous_factor("Stir Rate", 100, 120)
    D = continuous_factor("Temperature", 140, 180)
    E = continuous_factor("Concentration", 3, 6)
    five = [A, B, C, D, E]
    y = doe_response("Percent Reacted"; goal = :maximize, lower = 90, upper = 100, importance = 1)

    @testset "specs, terms, coding" begin
        @test A.kind === :continuous && A.low == 10 && A.high == 15
        g = categorical_factor("Operator", ["John", "Mary"])
        @test g.levels == ["John", "Mary"]
        @test blocking_factor("Station", 4).block_size == 4
        @test discrete_numeric_factor("Speed", [3, 5, 7]).levels == ["3.0", "5.0", "7.0"]
        @test_throws ArgumentError categorical_factor("x", ["a"])
        @test y.goal === :maximize && y.lower == 90
        @test_throws ArgumentError doe_response("y"; goal = :nope)
        t = interactions_model(3)
        @test length(t) == 1 + 3 + 3 && term_label(t[end], [A, B, C]) == "Catalyst*Stir Rate"
        @test term_label(quadratic(1), [A]) == "Feed Rate*Feed Rate" && term_label(intercept_term(), [A]) == "Intercept"
        @test length(rsm_model([A, B])) == 1 + 2 + 1 + 2
        rows = [[-1.0, 1.0], [1.0, 2.0]]
        X, names = model_matrix(rows, [A, g], interactions_model(2))
        @test names == ["Intercept", "Feed Rate", "Operator[John]", "Feed Rate*Operator[John]"]
        @test X == [1.0 -1.0 1.0 -1.0; 1.0 1.0 -1.0 -1.0]
        @test occursin("Add Term({1, 1}, {2, 1})", QFStats._term_script(interaction(1, 2)))
    end

    @testset "full factorial" begin
        d = full_factorial_design([A, B, C]; responses = [y], seed = 12345, run_order = :sort_left_to_right)
        @test d.kind === :full_factorial && d.label == "2x2x2 Factorial" && length(d.rows) == 8
        @test Set(d.patterns) == Set([p1 * p2 * p3 for p1 in ("−", "+") for p2 in ("−", "+") for p3 in ("−", "+")])
        @test d.patterns[1] == "−−−" && d.patterns[end] == "+++"          # sorted left to right
        @test column_names(d.table) == ["Pattern", "Feed Rate", "Catalyst", "Stir Rate", "Percent Reacted"]
        @test d.table.metadata["desktop_column_group_order"] == ["Factors", "Responses"]
        attrs = d.table.metadata["desktop_columns"]
        @test !haskey(attrs, "Pattern")
        @test all(attrs[factor.name]["group"] == "Factors" for factor in d.factors)
        @test attrs[y.name]["group"] == "Responses"
        @test d.table["Feed Rate"][1] == 10.0 && d.table["Feed Rate"][end] == 15.0
        @test all(ismissing, d.table["Percent Reacted"])
        @test [s.name for s in d.table.table_scripts] == ["DOE Dialog", "Model"]
        @test occursin("DOE(Full Factorial Design, {Add Response(Maximize, \"Percent Reacted\", 90, 100, 1), Add Factor(Continuous, {10, 15}, \"Feed Rate\", 0)", d.script)
        @test occursin("Set Random Seed(12345)", d.script) && occursin("Set Run Order(Sort Left to Right)", d.script)
        @test occursin("Fit Model(Effects(:Feed Rate, :Catalyst, :Stir Rate, :Feed Rate * :Catalyst", d.model_script)
        c = full_factorial_design([A, B]; center_points = 2, replicates = 1, run_order = :keep_the_same)
        @test length(c.rows) == 4 + 2 + 4 && count(==("00"), c.patterns) == 2
        g = categorical_factor("Operator", ["John", "Mary", "Pat"])
        m = full_factorial_design([A, g]; run_order = :keep_the_same)
        @test length(m.rows) == 6 && m.label == "2x3 Factorial"
        @test Set(m.patterns) == Set(["−1", "−2", "−3", "+1", "+2", "+3"])
        @test m.table["Operator"] == ["John", "Mary", "Pat", "John", "Mary", "Pat"] ||
              Set(m.table["Operator"]) == Set(["John", "Mary", "Pat"])
        three = full_factorial_design([continuous_factor("x", [3, 4, 5])]; run_order = :keep_the_same)
        @test three.patterns == ["−", "0", "+"] && three.table["x"] == [3.0, 4.0, 5.0]
        r1 = full_factorial_design([A, B, C]; seed = 7).patterns
        r2 = full_factorial_design([A, B, C]; seed = 7).patterns
        @test r1 == r2 && r1 != sort(r1)
        @test_throws ArgumentError full_factorial_design(DOEFactor[])
        @test_throws ArgumentError full_factorial_design([blocking_factor("b", 2)])
    end

    @testset "screening: catalog, the reference 2^(5-2), aliasing, Plackett-Burman" begin
        ch = screening_designs(5)
        @test [(c.runs, c.type, c.resolution) for c in ch] ==
              [(8, "Fractional Factorial", 3), (16, "Fractional Factorial", 5), (12, "Plackett-Burman", 3), (32, "Full Factorial", nothing)]
        d = screening_design(five; choice = 1, responses = [y], seed = 23456)
        @test d.info[:runs] == 8 && d.info[:resolution] == 3 && d.label == "Fractional Factorial"
        reference = Set(["++−−−", "−++−+", "+−+−−", "−+−+−", "−−++−", "−−−−+", "+++++", "+−−++"])
        @test Set(d.patterns) == reference
        @test d.info[:generators] == ["Temperature = Feed Rate*Catalyst*Stir Rate", "Concentration = Catalyst*Stir Rate"]
        @test length(d.info[:defining_relation]) == 3
        al = Dict(d.info[:aliasing])
        @test al["Feed Rate"] == ["Temperature*Concentration"]
        @test "Concentration" in al["Catalyst*Stir Rate"]
        @test occursin("Make Design(1)", d.script) && occursin("Add Factor(Continuous, 10, 15, \"Feed Rate\", 0)", d.script)
        d16 = screening_design(five; choice = 2, run_order = :keep_the_same)
        @test d16.info[:runs] == 16 && d16.info[:resolution] == 5
        al16 = Dict(d16.info[:aliasing])
        @test all(isempty(al16[f.name]) for f in five)                      # resolution V: main effects clear
        X, _ = model_matrix(d16.rows, five, interactions_model(5))
        @test X' * X ≈ 16 * I(16)
        pb = screening_design(five; choice = 3, run_order = :keep_the_same)
        @test pb.info[:runs] == 12 && pb.label == "Plackett-Burman"
        Xp, _ = model_matrix(pb.rows, five, main_effects_model(5))
        @test Xp' * Xp ≈ 12 * I(6)
        full = screening_design(five; choice = 4, run_order = :keep_the_same)
        @test full.info[:runs] == 32
        @test_throws ArgumentError screening_design(five; choice = 9)
        @test_throws ArgumentError screening_design([categorical_factor("g", ["a", "b", "c"])])
        s7 = screening_designs(7)
        @test s7[1].runs == 8 && s7[1].resolution == 3 && any(c -> c.runs == 16 && c.resolution == 4, s7)
        @test any(c -> c.runs == 64 && c.resolution == 7, screening_designs(7))
    end

    @testset "response surface: CCD and Box-Behnken" begin
        two = [continuous_factor("Temperature", 50, 120), continuous_factor("Time", 4, 24)]
        c = response_surface_design(two; center_points = 2, run_order = :keep_the_same)
        @test c.info[:axial_value] ≈ sqrt(2) && length(c.rows) == 4 + 4 + 2
        @test count(==("00"), c.patterns) == 2
        @test Set(filter(p -> occursin("a", lowercase(p)), c.patterns)) == Set(["a0", "A0", "0a", "0A"])
        @test occursin("Set Axial Choice(1)", c.script) && occursin("Center Points(2)", c.script)
        @test occursin(":Temperature & RS", c.model_script) && occursin(":Temperature * :Temperature", c.model_script)
        f = response_surface_design(two; axial = :on_face, center_points = 1)
        @test f.info[:axial_value] == 1.0
        o = response_surface_design(two; axial = :orthogonal, center_points = 2)
        nf = 4; N = nf + 4 + 2
        @test o.info[:axial_value] ≈ sqrt((sqrt(nf * N) - nf) / 2)
        u = response_surface_design(two; axial = :uniform_precision)
        @test u.info[:center_points] == 5
        ins = response_surface_design(two; inscribe = true, center_points = 1)
        @test maximum(abs.(vcat(ins.rows...))) ≈ 1.0 && count(==("00"), ins.patterns) == 1
        @test maximum(ins.table["Temperature"]) ≈ 120.0
        bb = response_surface_design([A, B, C]; type = :box_behnken, center_points = 3, run_order = :keep_the_same)
        @test bb.label == "Box-Behnken" && length(bb.rows) == 12 + 3
        @test all(r -> count(==(0.0), r) == 1, bb.rows[1:12]) && all(r -> all(==(0.0), r), bb.rows[13:15])
        bb6 = response_surface_design([A, B, C, D, E, continuous_factor("F", 0, 1)]; type = :box_behnken, center_points = 0)
        @test length(bb6.rows) == 48
        @test_throws ArgumentError response_surface_design([A]; type = :box_behnken)
        @test_throws ArgumentError response_surface_design(two; axial = :nope)
        @test_throws ArgumentError response_surface_design([A, categorical_factor("g", ["a", "b"])])
    end

    @testset "custom designs and evaluation" begin
        d = custom_design([A, B], interactions_model(2); runs = 8, seed = 3, starts = 5)
        @test d.info[:d_efficiency] > 99.9 && length(d.rows) == 8
        @test all(r -> all(v -> abs(v) == 1.0, r), d.rows)
        @test occursin("Set Sample Size(8)", d.script) && occursin("Optimality Criterion(Make D-Optimal Design)", d.script)
        @test occursin("Add Term({1, 0}), Add Term({1, 1}), Add Term({2, 1}), Add Term({1, 1}, {2, 1})", d.script)
        half = custom_design([A, B, C], main_effects_model(3); runs = 4, seed = 5, starts = 5)
        @test half.info[:d_efficiency] > 99.9
        io = custom_design([A, B], rsm_model([A, B]); runs = 9, criterion = :i, seed = 11, starts = 4)
        @test isfinite(io.info[:average_variance]) && any(r -> any(==(0.0), r), io.rows)
        @test occursin("Make I-Optimal Design", io.script)
        a_design = custom_design([A, B], main_effects_model(2); runs = 8, criterion = :a, seed = 11, starts = 3)
        @test a_design.info[:a_efficiency] > 99.9
        @test occursin("Make A-Optimal Design", a_design.script)
        alias_terms = [interaction(1, 2)]
        reference = custom_design([A, B], main_effects_model(2); runs = 7, seed = 11, starts = 2)
        reduced = custom_design([A, B], main_effects_model(2); runs = 7, criterion = :alias, alias_terms, seed = 11, starts = 2)
        @test reduced.info[:d_efficiency] >= 0.95 * reference.info[:d_efficiency] - 1e-8
        @test norm(evaluate_design(reduced; alias_terms).alias_matrix) <= norm(evaluate_design(reference; alias_terms).alias_matrix) + 1e-8
        @test_throws ArgumentError custom_design([A, B], main_effects_model(2); runs = 7, criterion = :alias)
        blend = [mixture_factor("Left"), mixture_factor("Right")]
        matrix, labels = model_matrix([[0.25, 0.75], [0.75, 0.25]], blend, [interaction(1, 2), QFStats.scheffe_cubic(1, 2)])
        @test labels == ["Left*Right", "Left*Right*(Left-Right)"]
        @test matrix ≈ [0.1875 -0.09375; 0.1875 0.09375]
        blk = custom_design([A, B, blocking_factor("Station", 4)], interactions_model(2); runs = 8, seed = 2, starts = 3)
        @test [r[3] for r in blk.rows] == [1, 1, 1, 1, 2, 2, 2, 2]
        @test blk.table["Station"] == [1, 1, 1, 1, 2, 2, 2, 2] && modeling_type(column(blk.table, "Station")) === :Nominal
        @test occursin("Add Factor(Blocking, 4, \"Station\")", blk.script)
        aliased = custom_design([A, B, C], main_effects_model(3); runs = 8, seed = 4, starts = 3,
                                alias_terms = [interaction(1, 2)])
        @test occursin("Add Alias Term({1, 1}, {2, 1})", aliased.script)
        @test_throws ArgumentError custom_design([A, B], interactions_model(2); runs = 3)
        @test_throws ArgumentError custom_design([A, B], [main_effect(1)]; runs = 4)

        ff = full_factorial_design([A, B, C]; run_order = :keep_the_same)
        ev = evaluate_design(ff; terms = main_effects_model(3), alias_terms = [interaction(1, 2), interaction(1, 3)])
        @test ev.runs == 8 && ev.parameters == 4
        @test ev.d_efficiency ≈ 100 && ev.a_efficiency ≈ 100 && ev.g_efficiency ≈ 100
        @test all(abs.(ev.fractional_ci_increase) .< 1e-10)
        @test ev.relative_std_error ≈ fill(1 / sqrt(8), 4)
        tcrit = quantile(TDist(4), 0.975); nt = NoncentralT(4, sqrt(8))
        @test ev.power[2] ≈ ccdf(nt, tcrit) + cdf(nt, -tcrit)
        @test ev.correlation ≈ I(5) atol = 1e-12
        @test ev.alias_names == ["Feed Rate*Catalyst", "Feed Rate*Stir Rate"] && all(abs.(ev.alias_matrix) .< 1e-12)
        # main-effects model on the 2^3: x'(X'X)⁻¹x = (1 + Σxᵢ²)/8 → n·mean = mean(1 + Σxᵢ²) over the region
        @test ev.average_variance ≈ mean(1 + sum(abs2, r) for r in QFStats._region_rows([A, B, C]))
        sat = evaluate_design(ff.rows, [A, B, C], vcat(interactions_model(3), [ModelTerm([1, 2, 3], [1, 1, 1])]))
        @test sat.parameters == 8 && sat.d_efficiency ≈ 100 && all(isnan, sat.power)
        @test_throws ArgumentError evaluate_design(ff.rows[1:3], [A, B, C], main_effects_model(3))
    end
end

@testset "golden: DOE pass 2" begin
    using LinearAlgebra
    fac(n) = [continuous_factor("X$i", -1, 1) for i in 1:n]

    @testset "definitive screening" begin
        C6 = QFStats._paley_conference(6)
        @test C6' * C6 == 5 * I(6) && all(C6[i, i] == 0 for i in 1:6)
        @test QFStats._paley_conference(8)' * QFStats._paley_conference(8) == 7I(8)
        @test QFStats._paley_conference(14) !== nothing
        d = definitive_screening_design(fac(6); seed = 1)
        @test d.info[:runs] == 13 && d.info[:conference_order] == 6 && d.info[:orthogonal] && d.info[:construction] == "Paley"
        @test occursin("No aliasing", d.info[:note])
        @test count(==("000000"), d.patterns) == 1
        @test all(r -> count(==(0.0), r) == 1, d.rows[1:12])                         # one zero per non-centre run
        X, _ = model_matrix(d.rows, fac(6), main_effects_model(6))
        X2, _ = model_matrix(d.rows, fac(6), [interaction(i, j) for i in 1:6 for j in (i + 1):6])
        @test X' * X ≈ Diagonal([13, 10, 10, 10, 10, 10, 10]) && all(abs.(X[:, 2:end]' * X2) .< 1e-12)
        @test occursin("Number of Extra Runs(0)", d.script) && occursin("Show Blocking Options(0, 0)", d.script)
        @test occursin(":X1 * :X1", d.model_script)
        five = definitive_screening_design(fac(5); seed = 1)
        @test five.info[:runs] == 13 && five.info[:conference_order] == 6 && five.info[:orthogonal]
        four = definitive_screening_design(fac(4); seed = 2)
        @test four.info[:runs] == 9 && four.info[:construction] == "Paley" && four.info[:orthogonal]
        @test all(r -> count(==(0.0), r) == 1 && all(v -> v in (-1.0, 0.0, 1.0), r), four.rows[1:8])
        @test four.rows[5:8] == [-r for r in four.rows[1:4]]                        # fold-over pairs
        ext = definitive_screening_design(fac(4); extra_runs = 2, seed = 3)
        @test ext.info[:runs] == 13 && ext.info[:orthogonal] && occursin("Number of Extra Runs(2)", ext.script)
        @test_throws ArgumentError definitive_screening_design([continuous_factor("x", 0, 1)])
        @test_throws ArgumentError definitive_screening_design([categorical_factor("g", ["a", "b"]), continuous_factor("x", 0, 1)])
    end

    @testset "mixture designs" begin
        comp = [continuous_factor("X1", 0, 1), continuous_factor("X2", 0, 1), continuous_factor("X3", 0, 1)]
        sc = mixture_design(comp)
        @test sc.label == "Simplex Centroid" && sc.info[:runs] == 7
        P = sc.info[:proportions]
        @test all(p -> isapprox(sum(p), 1.0), P) && any(p -> p ≈ [1 / 3, 1 / 3, 1 / 3], P) && any(p -> p ≈ [1, 0, 0], P)
        @test mixture_design(comp; degree = 1).info[:runs] == 3 && mixture_design(comp; degree = 2).info[:runs] == 6
        @test sc.table["X1"] ≈ [p[1] for p in P]                                      # proportions in the table
        @test occursin("Change Factor Settings(1, 0, 1, \"X1\")", sc.script) && occursin("Simplex Centroid(3)", sc.script)
        @test occursin(":X1 & RS & Mixture", sc.model_script) && occursin("No Intercept(1)", sc.model_script)
        @test sc.patterns[1] == "1.0/0.0/0.0"
        sl = mixture_design(comp; type = :simplex_lattice, levels = 2)
        @test sl.info[:runs] == 6 && all(p -> all(v -> v in (0.0, 0.5, 1.0), p), sl.info[:proportions])
        @test mixture_design(comp; type = :simplex_lattice, levels = 3).info[:runs] == 10
        bounded = [continuous_factor("X1", 0.1, 0.5), continuous_factor("X2", 0.1, 0.7), continuous_factor("X3", 0, 0.7)]
        ev = mixture_design(bounded; type = :extreme_vertices)
        V = ev.info[:proportions]
        @test length(V) == 7                                                        # 6 vertices + centroid
        verts = V[1:6]
        expected = [[0.2, 0.1, 0.7], [0.3, 0.7, 0.0], [0.1, 0.2, 0.7], [0.5, 0.5, 0.0], [0.1, 0.7, 0.2], [0.5, 0.1, 0.4]]
        @test all(e -> any(v -> isapprox(v, e; atol = 1e-9), verts), expected)
        @test V[7] ≈ sum(verts) ./ 6
        @test_throws ArgumentError mixture_design(bounded)                           # centroid points leave the bounds
        @test_throws ArgumentError mixture_design(comp[1:2])
        @test_throws ArgumentError mixture_design(comp; type = :nope)
        @test_throws ArgumentError mixture_design(bounded; type = :extreme_vertices, degree = 2)
    end

    @testset "space-filling designs" begin
        two = fac(2)
        lh = space_filling_design(two; runs = 8, seed = 5)
        @test lh.info[:runs] == 8 && lh.label == "Latin Hypercube Design"
        lv = collect(range(-1.0, 1.0; length = 8))
        @test all(j -> sort([r[j] for r in lh.rows]) ≈ lv, 1:2)                     # each column is a permutation of the levels
        @test lh.patterns == fill("", 8)
        @test occursin("Space Filling Design Type(Latin Hypercube, 8)", lh.script)
        @test space_filling_design(two; runs = 8, seed = 5).rows == lh.rows
        sp = space_filling_design(two; type = :sphere_packing, runs = 8, seed = 5)
        @test sp.info[:min_distance] >= lh.info[:min_distance] - 1e-12
        @test all(r -> all(v -> -1 <= v <= 1, r), sp.rows)
        un = space_filling_design(two; type = :uniform, runs = 8, seed = 5)
        @test un.info[:discrepancy] <= lh.info[:discrepancy] + 1e-12
        ff = space_filling_design(fac(3); type = :fast_flexible_filling, runs = 10, seed = 7)
        @test ff.info[:runs] == 10 && all(r -> all(v -> -1 <= v <= 1, r), ff.rows)
        @test occursin("Space Filling Design Type(Fast Flexible Filling, 10)", ff.script)
        @test occursin(":X1 & RS", ff.model_script)
        @test_throws ArgumentError space_filling_design(two; type = :nope, runs = 5)
        @test_throws ArgumentError space_filling_design(two; runs = 1)
    end
end

@testset "golden: doe script and coding helpers" begin
    A = continuous_factor("A", 0, 10); C = categorical_factor("C", ["x", "y"])
    @test code_value(A, 0) == -1.0 && code_value(A, 10) == 1.0 && code_value(A, 5) == 0.0
    @test code_value(C, "y") == 2.0 && code_value(C, "x") == 1.0
    @test_throws ArgumentError code_value(C, "z")
    @test_throws ArgumentError code_value(A, "x")
    s = design_script("Evaluate Design", [doe_response("Y")], [A, C], interactions_model(2))
    @test startswith(s, "DOE(Evaluate Design, {Add Response(Maximize, \"Y\", ., ., .), " *
                        "Add Factor(Continuous, 0, 10, \"A\", 0), Add Factor(Categorical, {\"x\", \"y\"}, \"C\", 0), " *
                        "Add Term({1, 0}), Add Term({1, 1}), Add Term({2, 1}), Add Term({1, 1}, {2, 1})")
    @test endswith(s, "Make Table})")
    @test occursin("Set Random Seed(7), Make Table", design_script("Custom Design", DOEResponse[], [A], main_effects_model(1);
                                                                  directives = ["Set Random Seed(7)"]))
end
