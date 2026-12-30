using Test, QingFeng, QFCore, QFData, QFStats

custom_dispatch(op; kwargs...) = QingFeng.desktop_dispatch(
    QingFeng._desktop_native(Dict{String,Any}("op" => op, (String(k) => v for (k, v) in kwargs)...)))
continuous(name, low, high) = Dict("name" => name, "kind" => "continuous", "low" => low, "high" => high)
constraint(coefficients, relation, bound) = Dict("coefficients" => coefficients, "relation" => relation, "bound" => bound)
forbid(levels) = Dict("levels" => levels)

withenv("XDG_CONFIG_HOME" => mktempdir()) do
    @testset "Design Explorer isolates comparison runs from the active preview" begin
        factors = [continuous("Speed", 0, 10), continuous("Time", 0, 10)]
        current = custom_dispatch("custom_design_preview"; factors, runs = 6, starts = 1,
            random_block_size = 2, disallowed_script = ":Speed > 7")
        @test current["ok"]
        saved = QingFeng._DESKTOP_DESIGN[]
        saved_id = QingFeng._DESKTOP_DESIGN_ID[]
        choices = [Dict{String,Any}("criterion" => criterion, "runs" => 8, "starts" => 2,
            "center_points" => 0, "replicates" => 0) for criterion in ("d", "i", "a", "alias")]
        push!(choices, Dict("runs" => 1))
        comparison = custom_dispatch("custom_design_explore"; factors, alias_terms = [[1, 1]], choices, seed = 42)
        @test comparison["ok"]
        results = comparison["data"]["results"]
        @test length(results) == 5
        @test all(result -> result["runs"] == 8 && isfinite(result["diagnostics"]["alias_norm"]), results[1:4])
        @test haskey(results[5], "error")
        @test !custom_dispatch("custom_design_explore"; factors, choices = fill(choices[1], 33))["ok"]
        @test !custom_dispatch("custom_design_preview"; factors, runs = 6, disallowed_script = "Random Uniform() > :Time")["ok"]
        @test QingFeng._DESKTOP_DESIGN[] === saved && QingFeng._DESKTOP_DESIGN_ID[] == saved_id
        rows = current["data"]["rows"]
        @test all(row -> parse(Float64, row[1]) <= 7, rows)
        @test sort(last.(rows)) == ["1", "1", "2", "2", "3", "3"]
        @test custom_dispatch("custom_design_table"; preview_id = saved_id, run_order = "keep_the_same")["ok"]
        @test QingFeng.SESSION[].table["Random Block"] == parse.(Int, last.(rows))
    end

    @testset "Mixture model run choices and Scheffe cubic" begin
        factors = Any[Dict("name" => "Blend $index", "kind" => "mixture", "low" => 0, "high" => 1) for index in 1:4]
        push!(factors, Dict("name" => "Group", "kind" => "categorical", "levels" => ["A", "B"]),
            continuous("Speed", 0, 1), continuous("Time", 0, 1))
        spec = custom_dispatch("custom_design_spec"; factors)
        @test spec["data"]["minimum_runs"] == 7
        @test spec["data"]["recommended_runs"] == 10
        terms = Any[[1, 0], [0, 1], [1, 1], Dict("scheffe" => [1, 2])]
        cubic = custom_dispatch("custom_design_spec"; factors = factors[1:2], terms)
        @test cubic["data"]["parameters"] == 4
        @test !custom_dispatch("custom_design_spec"; factors = factors[6:7], terms)["ok"]
    end

    @testset "Natural-unit constraints and feasible-region evaluation" begin
        factors = [continuous("Temperature", 10, 20)]
        linear_constraints = [constraint(["1"], "ge", "15")]
        for criterion in ("d", "i")
            result = custom_dispatch("custom_design_preview"; factors, linear_constraints, runs = 4, starts = 2, seed = 12, criterion)
            @test result["ok"]
            data = result["data"]
            @test all(row -> 15 - 1e-8 <= parse(Float64, row[1]) <= 20, data["rows"])
            @test minimum(parse.(Float64, first.(data["rows"]))) ≈ 15 atol = 1e-7
            @test data["diagnostics"]["average_variance"] ≈ 1 / 3 atol = 0.015
            @test data["diagnostics"]["g_efficiency"] ≈ 100 atol = 1e-6
            @test all(x -> x >= 15, data["variance_profiles"][1]["x"])
            @test occursin("feasible", data["region_method"])
            saved = QingFeng._DESKTOP_DESIGN[]
            @test all(row -> row[1] >= -1e-9, saved.result.info[:region_rows])
            ev = QFStats.evaluate_design(saved.result)
            @test ev.g_efficiency ≈ data["diagnostics"]["g_efficiency"]
            updated = custom_dispatch("custom_design_evaluate"; preview_id = data["preview_id"], coefficient = 2)
            @test updated["ok"]
            @test updated["data"]["rows"] == data["rows"]
            @test updated["data"]["power"][1] > data["power"][1]
        end
        factors = [continuous("X", 0, 1), continuous("Z", 0, 1)]
        linear_constraints = [constraint(["1", "1"], "le", "0.73")]
        result = custom_dispatch("custom_design_preview"; factors, linear_constraints, runs = 9, starts = 2, criterion = "i")
        @test result["ok"]
        @test all(row -> sum(parse.(Float64, row)) <= 0.73 + 1e-8, result["data"]["rows"])
        @test any(row -> abs(sum(parse.(Float64, row)) - 0.73) < 1e-7, result["data"]["rows"])
        @test all(row -> sum((row .+ 1) ./ 2) <= 0.73 + 1e-8, QingFeng._DESKTOP_DESIGN[].result.info[:region_rows])
        for profile in result["data"]["variance_profiles"]
            i = profile["name"] == "X" ? 1 : 2
            fixed = parse.(Float64, profile["fixed_settings"])
            @test all(x -> x + fixed[3-i] <= 0.73 + 1e-8, profile["x"])
        end
        # A narrow interval absent from the original five-level grid still has
        # an estimable design at its actual linear-constraint boundaries.
        narrow = custom_dispatch("custom_design_preview"; factors = [continuous("X", 0, 1)],
            linear_constraints = [constraint(["1"], "ge", ".11"), constraint(["1"], "le", ".17")], runs = 4, starts = 2)
        @test narrow["ok"]
        @test sort(unique(parse.(Float64, first.(narrow["data"]["rows"])))) ≈ [.11, .17]
    end

    @testset "Forbidden combinations and discrete numeric constraints" begin
        factors = [Dict("name" => "Color", "kind" => "categorical", "levels" => ["A", "B", "C"]),
            Dict("name" => "Batch", "kind" => "categorical", "levels" => ["Low", "High"])]
        result = custom_dispatch("custom_design_preview"; factors, runs = 10, starts = 3,
            disallowed_combinations = [forbid(["A", "High"])])
        @test result["ok"]
        @test all(row -> row != ["A", "High"], result["data"]["rows"])
        @test result["data"]["parameters"] == 4
        factors = [Dict("name" => "Dose", "kind" => "discrete_numeric", "levels" => ["1", "3", "7"]), continuous("Time", 1, 2)]
        result = custom_dispatch("custom_design_preview"; factors, runs = 12, starts = 3,
            linear_constraints = [constraint(["1", "1"], "le", "8.5")],
            disallowed_combinations = [forbid(["3", "1"])])
        @test result["ok"]
        @test all(row -> sum(parse.(Float64, row)) <= 8.5 + 1e-8, result["data"]["rows"])
        @test all(row -> parse.(Float64, row) != [3, 1], result["data"]["rows"])
        @test Set(parse.(Float64, first.(result["data"]["rows"]))) == Set([1., 3., 7.])
        # Wildcards exclude a continuous setting across all other factors.
        wildcard = custom_dispatch("custom_design_preview"; factors = [continuous("X", -1, 1), continuous("Z", -1, 1)],
            runs = 8, starts = 2, disallowed_combinations = [forbid(["1", nothing])])
        @test wildcard["ok"]
        @test all(row -> parse(Float64, row[1]) != 1, wildcard["data"]["rows"])
    end

    @testset "Fixed center points and complete extra replicates" begin
        factors = [continuous("X", 10, 20)]
        response = [Dict("name" => "Y")]
        first_design = custom_dispatch("custom_design_preview"; factors, responses = response, runs = 4, center_points = 3, starts = 2)
        @test first_design["ok"]
        result = custom_dispatch("custom_design_preview"; factors, responses = response, runs = 4, center_points = 3, replicates = 1, starts = 2)
        @test result["ok"]
        data = result["data"]
        @test data["runs"] == 14 && data["base_runs"] == 4
        @test data["center_points"] == 3 && data["replicates"] == 1
        @test data["rows"][1:7] == data["rows"][8:14]
        @test count(==(["15.0"]), data["rows"]) == 6
        @test data["relative_std_error"] ≈ first_design["data"]["relative_std_error"] / sqrt(2)
        @test data["diagnostics"]["average_variance"] ≈ first_design["data"]["diagnostics"]["average_variance"] / 2
        @test custom_dispatch("custom_design_table"; preview_id = data["preview_id"], run_order = "keep_the_same")["ok"]
        table = QingFeng.SESSION[].table
        @test n_rows(table) == 14
        @test table.metadata["custom_design_output"]["total_runs"] == 14
        @test table.metadata["custom_design_output"]["center_points"] == 3
        @test table.metadata["custom_design_output"]["replicates"] == 1
    end

    @testset "Model-based simulation, independent noise and metadata" begin
        factors = [continuous("X", 10, 20), Dict("name" => "Group", "kind" => "categorical", "levels" => ["A", "B", "C"])]
        responses = [Dict("name" => "Y1"), Dict("name" => "Y2")]
        result = custom_dispatch("custom_design_preview"; factors, responses, runs = 12, starts = 2)
        @test result["ok"]
        id = result["data"]["preview_id"]
        @test result["data"]["terms"] == ["Intercept", "X", "Group[A]", "Group[B]"]
        options = (; preview_id = id, run_order = "sort_left_to_right", simulate_responses = true,
            simulation_coefficients = ["5", "2", "-1", "3"], simulation_seed = 42, save_x = true)
        @test custom_dispatch("custom_design_table"; options..., simulation_rmse = 0)["ok"]
        table = QingFeng.SESSION[].table
        X = hcat([column(table, "X Matrix: " * label).data for label in result["data"]["terms"]]...)
        @test column(table, "Y1").data ≈ X * [5, 2, -1, 3]
        @test column(table, "Y2").data == column(table, "Y1").data
        @test table.metadata["custom_design_output"]["simulation_expected_values"] == column(table, "Y1").data
        @test table.metadata["custom_design_output"]["simulation_coding"] == "DOE effect coding"
        @test custom_dispatch("custom_design_table"; options..., simulation_rmse = .5)["ok"]
        noisy = copy(column(QingFeng.SESSION[].table, "Y1").data)
        @test noisy != column(QingFeng.SESSION[].table, "Y2").data
        @test custom_dispatch("custom_design_table"; options..., simulation_rmse = .5)["ok"]
        @test column(QingFeng.SESSION[].table, "Y1").data == noisy
        path = joinpath(mktempdir(), "simulated.qf")
        @test custom_dispatch("save"; path)["ok"]
        @test custom_dispatch("open"; path)["ok"]
        @test column(QingFeng.SESSION[].table, "Y1").data == noisy
        @test QingFeng.SESSION[].table.metadata["custom_design_output"]["simulation_coefficients"] == [5, 2, -1, 3]
        small = merge(options, (; simulation_coefficients = ["0.5", "0.2", "-0.1", "0.3"]))
        @test custom_dispatch("custom_design_table"; small..., simulation_distribution = "binomial",
                              simulation_trials = 20)["ok"]
        counts = column(QingFeng.SESSION[].table, "Y1").data
        @test all(v -> isinteger(v) && 0 <= v <= 20, counts)
        @test column(QingFeng.SESSION[].table, "Y1 N Trials").data == fill(20, 12)
        output = QingFeng.SESSION[].table.metadata["custom_design_output"]
        @test output["simulation_distribution"] == "binomial" && output["simulation_trials"] == 20
        @test all(m -> 0 < m < 20, output["simulation_expected_values"])
        @test custom_dispatch("custom_design_table"; small..., simulation_distribution = "poisson")["ok"]
        counts = column(QingFeng.SESSION[].table, "Y1").data
        @test all(v -> isinteger(v) && v >= 0, counts)
        @test "Y1 N Trials" ∉ [c.name for c in QingFeng.SESSION[].table.columns]
        @test QingFeng.SESSION[].table.metadata["custom_design_output"]["simulation_expected_values"] ≈
              exp.(X * [0.5, 0.2, -0.1, 0.3])
        @test custom_dispatch("custom_design_table"; options..., simulation_rmse = .5)["ok"]
        preserved = QingFeng.SESSION[].table
        for invalid in ((; simulation_coefficients = ["1"]), (; simulation_rmse = -1),
                        (; simulation_distribution = "gamma"), (; simulation_trials = 0),
                        (; simulation_coefficients = ["Inf", "0", "0", "0"]), (; simulation_seed = true))
            @test !custom_dispatch("custom_design_table"; merge(options, invalid)...)["ok"]
            @test QingFeng.SESSION[].table === preserved
        end
    end

    @testset "Per-parameter power and conditional variance profiler" begin
        factors = [continuous("X", -1, 1), continuous("Z", -1, 1)]
        result = custom_dispatch("custom_design_preview"; factors, runs = 8, starts = 2)
        @test result["ok"]
        data = result["data"]
        @test data["coefficients"] == [1, 1, 1]
        @test data["profile_values"] == ["0.0", "0.0"]
        @test data["profile_variance"] ≈ 1 / 8
        updated = custom_dispatch("custom_design_evaluate"; preview_id = data["preview_id"],
            coefficients = ["0", "1", "2"], profile_values = [".5", "1"])
        @test updated["ok"]
        details = updated["data"]
        @test details["rows"] == data["rows"]
        @test details["coefficients"] == [0, 1, 2]
        @test details["power"][1] ≈ .05
        @test details["power"][2] ≈ data["power"][2]
        @test details["power"][3] > details["power"][2]
        @test details["profile_values"] == ["0.5", "1.0"]
        @test details["profile_variance"] ≈ (1 + .5^2 + 1^2) / 8
        @test details["variance_profiles"][1]["y"][51] ≈ (1 + 1^2) / 8
        for invalid in ((; coefficients = [1]), (; coefficients = Any[1, true, 2]), (; profile_values = ["1"]),
                        (; profile_values = ["2", "0"]), (; profile_values = ["NaN", "0"]))
            @test !custom_dispatch("custom_design_evaluate"; preview_id = data["preview_id"], invalid...)["ok"]
            @test QingFeng._DESKTOP_DESIGN[].id == data["preview_id"]
        end
        constrained = custom_dispatch("custom_design_preview"; factors, runs = 8, starts = 2,
            linear_constraints = [constraint([1, 1], "le", 0)])
        @test constrained["ok"]
        id = constrained["data"]["preview_id"]
        @test !custom_dispatch("custom_design_evaluate"; preview_id = id, profile_values = ["1", "1"])["ok"]
        inside = custom_dispatch("custom_design_evaluate"; preview_id = id, profile_values = ["-.5", "0"])
        @test inside["ok"]
        @test maximum(inside["data"]["variance_profiles"][2]["x"]) <= .5
    end

    @testset "Expected-response and coefficient updates preserve the design" begin
        custom_dispatch("new")
        active = QingFeng.SESSION[].table
        factors = [continuous("X", -1, 1)]
        initial = custom_dispatch("custom_design_preview"; factors, runs = 4, starts = 1)
        @test initial["ok"]
        data = initial["data"]; id = data["preview_id"]
        original = QingFeng._DESKTOP_DESIGN[].result
        x = parse.(Float64, first.(data["rows"]))
        @test data["expected_responses"] ≈ 1 .+ x
        forward = custom_dispatch("custom_design_evaluate"; preview_id = id, coefficients = ["4", "-2"])
        @test forward["ok"]
        @test forward["data"]["expected_responses"] ≈ 4 .- 2x
        @test forward["data"]["rows"] == data["rows"]
        expected = 3 .+ 5x
        inverse = custom_dispatch("custom_design_evaluate"; preview_id = id, expected_responses = string.(expected))
        @test inverse["ok"]
        @test inverse["data"]["coefficients"] ≈ [3, 5]
        @test inverse["data"]["expected_responses"] ≈ expected
        @test QingFeng._DESKTOP_DESIGN[].request["coefficients"] ≈ [3, 5]
        @test QingFeng._DESKTOP_DESIGN[].result === original
        @test QingFeng.SESSION[].table === active
        profile = custom_dispatch("custom_design_evaluate"; preview_id = id, profile_values = [".5"])
        @test profile["ok"]
        @test profile["data"]["coefficients"] ≈ [3, 5]
        @test profile["data"]["expected_responses"] ≈ expected
        @test profile["data"]["power"] ≈ inverse["data"]["power"]
        reevaluated = custom_dispatch("custom_design_evaluate"; preview_id = id, rmse = 2)
        @test reevaluated["ok"]
        @test reevaluated["data"]["coefficients"] ≈ [3, 5]
        @test reevaluated["data"]["rows"] == data["rows"]
        # Non-model responses are projected, rather than silently becoming
        # actual observations or changing the fixed design matrix.
        edited = copy(expected); edited[1] += 2
        projected = custom_dispatch("custom_design_evaluate"; preview_id = id, expected_responses = string.(edited))
        @test projected["ok"]
        X, _ = QFStats.model_matrix(original.rows, original.factors, original.terms)
        @test projected["data"]["coefficients"] ≈ X \ edited
        @test X' * (edited - projected["data"]["expected_responses"]) ≈ zeros(2) atol = 1e-10
        @test QingFeng._DESKTOP_DESIGN[].result === original
        @test QingFeng.SESSION[].table === active
        preserved = QingFeng._DESKTOP_DESIGN[]
        for invalid in ((; expected_responses = ["1"]), (; expected_responses = nothing),
            (; expected_responses = ["0", "1", "NaN", "2"]), (; expected_responses = Any[0, 1, true, 2]),
            (; expected_responses = string.(expected), coefficients = ["3", "5"]),
            (; expected_responses = string.(expected), coefficient = 3))
            @test !custom_dispatch("custom_design_evaluate"; preview_id = id, invalid...)["ok"]
            @test QingFeng._DESKTOP_DESIGN[] === preserved
            @test QingFeng.SESSION[].table === active
        end
        scalar = custom_dispatch("custom_design_evaluate"; preview_id = id, coefficient = 2)
        @test scalar["ok"]
        @test scalar["data"]["coefficients"] == [2, 2]
        @test scalar["data"]["expected_responses"] ≈ 2 .+ 2x
        @test custom_dispatch("custom_design_table"; preview_id = id)["ok"]
        @test QingFeng.SESSION[].table.metadata["custom_design_spec"]["coefficients"] == [2, 2]
    end

    @testset "Constraint and run-count validation preserves the preview" begin
        factors = [continuous("X", -1, 1)]
        valid = custom_dispatch("custom_design_preview"; factors, runs = 4, starts = 1)
        @test valid["ok"]
        preserved = QingFeng._DESKTOP_DESIGN[]
        for invalid in (
            (; center_points = -1), (; center_points = true), (; replicates = -1), (; replicates = 1.5),
            (; center_points = 2000), (; replicates = 1000),
            (; center_points = 1, linear_constraints = [constraint([1], "ge", .5)]),
            (; linear_constraints = [constraint([1, 1], "le", 1)]),
            (; linear_constraints = [constraint([0], "le", 1)]),
            (; linear_constraints = [constraint([true], "le", 1)]),
            (; linear_constraints = [constraint([1], "eq", 1)]),
            (; linear_constraints = [constraint([1], "le", "Inf")]),
            (; disallowed_combinations = [forbid([nothing])]),
            (; disallowed_combinations = [forbid([2])]),
            (; disallowed_combinations = [forbid([true])]),
            (; factors = [Dict("name" => "C", "kind" => "categorical", "levels" => ["A", "B"])], center_points = 1),
            (; factors = [Dict("name" => "C", "kind" => "categorical", "levels" => ["A", "B"])], linear_constraints = [constraint([1], "le", 1)]),
            (; factors = [Dict("name" => "C", "kind" => "categorical", "levels" => ["A", "B"])], disallowed_combinations = [forbid(["C"])])
        )
            @test !custom_dispatch("custom_design_preview"; merge((; factors, runs = 4), invalid)...)["ok"]
            @test QingFeng._DESKTOP_DESIGN[] === preserved
        end
        impossible = custom_dispatch("custom_design_preview"; factors, runs = 4,
            linear_constraints = [constraint([1], "ge", 2)])
        @test !impossible["ok"]
        @test occursin("empty or too narrow", impossible["error"])
        @test QingFeng._DESKTOP_DESIGN[] === preserved
    end

    @testset "Mixture, Blocking, Constant, and Uncontrolled factor roles" begin
        # 1. Mixture + Categorical + Continuous D-optimal formulation design
        mix_factors = [
            Dict("name" => "PEG", "kind" => "mixture", "low" => "0.01", "high" => "0.05"),
            Dict("name" => "Helper", "kind" => "mixture", "low" => "0.10", "high" => "0.60"),
            Dict("name" => "Ionizable", "kind" => "mixture", "low" => "0.10", "high" => "0.60"),
            Dict("name" => "Structural", "kind" => "mixture", "low" => "0.10", "high" => "0.60"),
            Dict("name" => "Lipid_Type", "kind" => "categorical", "levels" => ["A", "B", "C"]),
            continuous("NP_Ratio", 2, 10),
            continuous("Flow_Rate", 5, 20),
        ]
        spec = custom_dispatch("custom_design_spec"; factors = mix_factors)
        @test spec["ok"]
        # 4 mixture main effects (no intercept) + 2 categorical df + 2 continuous = 8 parameters
        @test spec["data"]["parameters"] == 8
        @test spec["data"]["minimum_runs"] == 8
        res_mix = custom_dispatch("custom_design_preview"; factors = mix_factors, runs = 12, starts = 4, seed = 42, criterion = "d")
        @test res_mix["ok"]
        mdata = res_mix["data"]
        @test mdata["runs"] == 12
        @test mdata["parameters"] == 8
        @test !("Intercept" in mdata["terms"])
        for row in mdata["rows"]
            s = sum(parse(Float64, row[j]) for j in 1:4)
            @test s ≈ 1.0 atol = 1e-5
            @test 0.01 - 1e-6 <= parse(Float64, row[1]) <= 0.05 + 1e-6
            for j in 2:4
                @test 0.10 - 1e-6 <= parse(Float64, row[j]) <= 0.60 + 1e-6
            end
            @test row[5] in ("A", "B", "C")
            @test 2.0 - 1e-6 <= parse(Float64, row[6]) <= 10.0 + 1e-6
            @test 5.0 - 1e-6 <= parse(Float64, row[7]) <= 20.0 + 1e-6
        end
        @test custom_dispatch("custom_design_table"; preview_id = mdata["preview_id"], run_order = "keep_the_same")["ok"]
        mtable = QingFeng.SESSION[].table
        @test n_rows(mtable) == 12
        @test any(p -> p isa QFData.DesignRole && p.role == "Mixture", column(mtable, "PEG").properties)

        # 2. Blocking + Continuous + Constant + Uncontrolled
        blk_factors = [
            continuous("Temp", 100, 200),
            continuous("Time", 10, 30),
            Dict("name" => "Block", "kind" => "blocking", "low" => "4", "block_size" => "4"),
            Dict("name" => "Catalyst", "kind" => "constant", "low" => "5.0"),
            Dict("name" => "Humidity", "kind" => "uncontrolled", "low" => "30", "high" => "70"),
        ]
        bspec = custom_dispatch("custom_design_spec"; factors = blk_factors)
        @test bspec["ok"]
        res_blk = custom_dispatch("custom_design_preview"; factors = blk_factors, runs = 8, starts = 3, seed = 7)
        @test res_blk["ok"]
        bdata = res_blk["data"]
        @test bdata["runs"] == 8
        @test sort(unique([row[3] for row in bdata["rows"]])) == ["1", "2"]
        @test all(row -> parse(Float64, row[4]) == 5.0, bdata["rows"])
        @test all(row -> row[5] == ".", bdata["rows"])
        @test custom_dispatch("custom_design_table"; preview_id = bdata["preview_id"], run_order = "keep_the_same")["ok"]
        btable = QingFeng.SESSION[].table
        @test n_rows(btable) == 8
        @test all(==(5.0), column(btable, "Catalyst").data)
        @test all(ismissing, column(btable, "Humidity").data)
        @test any(p -> p isa QFData.DesignRole && p.role == "Blocking", column(btable, "Block").properties)
        @test any(p -> p isa QFData.DesignRole && p.role == "Constant", column(btable, "Catalyst").properties)
        @test any(p -> p isa QFData.DesignRole && p.role == "Uncontrolled", column(btable, "Humidity").properties)

        # 3. Supersaturated Bayesian D-optimal mixture design via "If Possible" estimability (3 runs for 7 factors)
        lnp_factors = [
            Dict("name" => "PEG", "kind" => "mixture", "low" => "0.02", "high" => "0.05"),
            Dict("name" => "HL", "kind" => "mixture", "low" => "0.0", "high" => "0.6"),
            Dict("name" => "IL", "kind" => "mixture", "low" => "0.0", "high" => "0.6"),
            Dict("name" => "SL", "kind" => "mixture", "low" => "0.0", "high" => "0.6"),
            Dict("name" => "LipidType", "kind" => "categorical", "levels" => ["H101", "H102"]),
            continuous("NP_Ratio", 6, 14),
            continuous("TFR", 1, 3),
        ]
        lnp_terms = [[Int(j == i) for j in 1:7] for i in 1:7]
        lnp_est = fill("if_possible", 7)
        ss_spec = custom_dispatch("custom_design_spec"; factors = lnp_factors, terms = lnp_terms, term_estimability = lnp_est)
        @test ss_spec["ok"]
        @test ss_spec["data"]["minimum_runs"] == 1
        @test ss_spec["data"]["parameters"] == 7
        for nruns in (3, 4)
            ss_res = custom_dispatch("custom_design_preview"; factors = lnp_factors, terms = lnp_terms,
                term_estimability = lnp_est, runs = nruns, starts = 3, seed = 42, criterion = "d")
            @test ss_res["ok"]
            sdata = ss_res["data"]
            @test sdata["runs"] == nruns
            @test length(sdata["rows"]) == nruns
            for row in sdata["rows"]
                @test sum(parse(Float64, row[j]) for j in 1:4) ≈ 1.0 atol = 1e-5
                @test row[5] in ("H101", "H102")
                @test 6.0 - 1e-6 <= parse(Float64, row[6]) <= 14.0 + 1e-6
                @test 1.0 - 1e-6 <= parse(Float64, row[7]) <= 3.0 + 1e-6
            end
            @test custom_dispatch("custom_design_table"; preview_id = sdata["preview_id"], run_order = "keep_the_same")["ok"]
            @test n_rows(QingFeng.SESSION[].table) == nruns
        end
    end
end
