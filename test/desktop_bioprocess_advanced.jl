using Test
using QingFeng
using QFCore
using QFData
using QFStats
using QFPlatforms
using QFScript

@testset "Bioprocess Advanced: Stepwise Pruned Forward + Heredity, Phase-Locked Opt & Validation (Table S9)" begin
    ex_path = joinpath(dirname(@__DIR__), "examples", "bioprocess-timing.qf")
    @test isfile(ex_path)

    # Helper to verify Strong Heredity invariant on any list of selected effect strings
    function check_strong_heredity(selected::Vector{String})
        sel_keys = Set(QFStats._canonical_effect_key(QFStats.parse_effect(e)) for e in selected)
        for e in selected
            pe = QFStats.parse_effect(e)
            for sub in QFStats._proper_sub_multisets(pe.terms)
                pkey = QFStats._canonical_effect_key(QFStats.Effect(sub, copy(pe.nest), Symbol[]))
                pkey in sel_keys || return false
            end
        end
        return true
    end

    # Helper to apply the Table S4 exclusion scope (4 Validation + 3 outliers #1, #17, #30 => n=71)
    function apply_s4_exclusions!(dt::DataTable)
        blk = column(dt, "Block").data
        bio = column(dt, "Bioreactor").data
        for i in 1:n_rows(dt)
            dt.row_states.excluded[i] = (string(blk[i]) == "Validation" || string(bio[i]) in ("1", "17", "30"))
        end
        return dt
    end

    @testset "1. Stepwise Pruned Forward + AICc + Strong Heredity & Make Model (SLS)" begin
        dt = load_table(ex_path)
        @test n_rows(dt) == 78
        @test count(dt.row_states.excluded) == 0  # all 78 runs active by default (matches source table)
        @test dt.row_states.color[[1, 17, 30]] == UInt8[2, 2, 2]   # outliers marked red
        @test dt.row_states.marker[[1, 17, 30]] == UInt8[9, 9, 9]  # outliers marked '*'
        apply_s4_exclusions!(dt)
        @test count(dt.row_states.excluded) == 7  # 4 Validation + 3 outliers (#1, #17, #30)

        # Full 44-term RSM candidate space over the 8 continuous bioprocess factors
        facs = ["T1", "T2", "T3", "DO1", "DO2", "DO3", "SCD", "Feed"]
        cands_str = copy(facs)
        for i in eachindex(facs)
            push!(cands_str, "$(facs[i])*$(facs[i])")
            for j in (i + 1):length(facs)
                push!(cands_str, "$(facs[i])*$(facs[j])")
            end
        end
        @test length(cands_str) == 44

        # Direct QFStats stepwise_fit on Titer (n=71 active runs)
        sw = QFStats.stepwise_fit(dt, :Titer, cands_str;
            direction = :pruned_forward, criterion = :aicc, heredity = :strong,
            center_polynomials = true)
        @test sw.direction === :pruned_forward
        @test sw.criterion === :aicc
        @test sw.heredity === :strong
        @test sw.fit !== nothing
        @test sw.fit.n == 71  # respects excluded rows!
        @test sw.fit.rsquare > 0.96
        @test sw.fit.aicc < sw.null_aicc
        @test check_strong_heredity(sw.selected)
        @test "T1" in sw.selected  # primary driver of Titer

        # QFPlatforms stepwise_to_sls helper
        sw_rep = run_platform(:FitModel, dt, RoleSpec(y = [:Titer]);
            personality = :stepwise, effects = cands_str,
            options = Dict(:direction => :pruned_forward, :criterion => :aicc, :heredity => :strong))
        @test sw_rep.root.meta["layout"] == "stepwise_report"
        @test sw_rep.root.meta["can_make_model"] == true
        sls_rep = stepwise_to_sls(dt, sw_rep)
        @test sls_rep.platform === :FitModel
        @test sls_rep.input[:personality] === :standard_least_squares
        @test sls_rep.root.meta["layout"] == "fit_group"
        @test occursin("Summary of Fit", render_text(sls_rep))

        # Desktop bridge: Stepwise run (Combine & Restrict rules) -> Make Model & Run Model
        QingFeng.SESSION[] = Session(deepcopy(dt), "Bioprocess Timing", String[])
        gen = QingFeng.desktop_dispatch(Dict("op" => "refresh"))["snapshot"]["table_generation"]
        eff_vecs = [split(s, "*") .|> String for s in cands_str]
        r_sw_res = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_run",
            "table_generation" => gen,
            "personality" => "stepwise",
            "y" => ["Titer"],
            "effects" => eff_vecs,
            "direction" => "pruned_forward",
            "criterion" => "aicc",
            "rule" => "restrict",
            "save_setup" => false,
        ))
        @test r_sw_res["ok"] == true
        @test occursin("Rules: Restrict", r_sw_res["snapshot"]["report_text"])

        r_sw = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_run",
            "table_generation" => gen,
            "personality" => "stepwise",
            "y" => ["Titer"],
            "effects" => eff_vecs,
            "direction" => "pruned_forward",
            "criterion" => "aicc",
            "rule" => "combine",
            "save_setup" => false,
        ))
        @test r_sw["ok"] == true
        @test occursin("Pruned Forward", r_sw["snapshot"]["report_text"])
        @test occursin("Rules: Combine", r_sw["snapshot"]["report_text"])
        @test r_sw["snapshot"]["report"]["nodes"][1]["meta"]["layout"] == "stepwise_report"
        @test r_sw["snapshot"]["report"]["nodes"][1]["meta"]["can_make_model"] == true

        # "Make Model": opens Fit Model launcher pre-populated with Stepwise selected effects
        r_make = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_source",
            "table_generation" => gen,
            "from_report" => true,
        ))
        @test r_make["ok"] == true
        @test r_make["data"]["saved_setup"]["personality"] == "standard_least_squares"
        @test r_make["data"]["saved_setup"]["y"] == ["Titer"]
        @test !isempty(r_make["data"]["saved_setup"]["effects"])

        # "Run Model": immediately runs Standard Least Squares report
        r_sls = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_stepwise_to_sls",
            "table_generation" => gen,
        ))
        @test r_sls["ok"] == true
        @test r_sls["data"]["converted_from_stepwise"] == true
        @test r_sls["snapshot"]["report"]["nodes"][1]["meta"]["layout"] == "fit_group"
        @test occursin("Actual by Predicted Plot", r_sls["snapshot"]["report_text"])

        # Interactive profiler immediately works on the generated SLS report
        prof = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_profile",
            "table_generation" => gen,
        ))
        @test prof["ok"] == true
        @test length(prof["data"]["responses"]) == 1
        @test prof["data"]["responses"][1]["name"] == "Titer"
    end

    @testset "2. Phase-Locked Equality Constraints (Static vs Phase-Dependent Optimization)" begin
        dt = apply_s4_exclusions!(load_table(ex_path))
        QingFeng.SESSION[] = Session(deepcopy(dt), "Bioprocess Timing", String[])
        gen = QingFeng.desktop_dispatch(Dict("op" => "refresh"))["snapshot"]["table_generation"]

        # Run Table S4 Phase-Dependent 7-response Fit Group script
        r_run = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "run_table_script",
            "name" => "Fit Group: WITHOUT outliers",
        ))
        @test r_run["ok"] == true

        # Optimize WITH phase locks T1=T2=T3 and DO1=DO2=DO3 on the exact same Table S4 model
        r_opt = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_optimize",
            "table_generation" => gen,
            "equal_groups" => [["T1", "T2", "T3"], ["DO1", "DO2", "DO3"]],
            "trips" => 20,
            "max_iter" => 250,
        ))
        @test r_opt["ok"] == true
        odata = r_opt["data"]
        @test odata["feasible"] == true
        fmap = Dict(f["name"] => Float64(f["current"]) for f in odata["factors"] if f["continuous"])
        @test isapprox(fmap["T1"], fmap["T2"]; atol = 1e-10)
        @test isapprox(fmap["T2"], fmap["T3"]; atol = 1e-10)
        @test isapprox(fmap["DO1"], fmap["DO2"]; atol = 1e-10)
        @test isapprox(fmap["DO2"], fmap["DO3"]; atol = 1e-10)

        # Direct side-by-side comparison: Static (Phase-Locked) vs Phase-Dependent (Free)
        r_cmp = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_compare_opt",
            "table_generation" => gen,
            "equal_groups" => [["T1", "T2", "T3"], ["DO1", "DO2", "DO3"]],
            "trips" => 20,
            "max_iter" => 250,
        ))
        @test r_cmp["ok"] == true
        cmp = r_cmp["data"]
        @test cmp["unconstrained_feasible"] == true
        @test cmp["constrained_feasible"] == true
        @test cmp["unconstrained_overall"] > cmp["constrained_overall"]
        @test cmp["gain_overall"] > 0.05

        # Verify Titer gain from phase-dependent shifting (high T1 -> low T2/T3) vs static constant T/DO
        titer_cmp = only(filter(r -> r["name"] == "Titer", cmp["responses"]))
        @test titer_cmp["unconstrained"] > titer_cmp["constrained"] + 800.0
        cfacs = Dict(f["name"] => f for f in cmp["factors"] if f["continuous"])
        @test isapprox(cfacs["T1"]["constrained"], cfacs["T2"]["constrained"]; atol = 1e-10)
        @test isapprox(cfacs["T2"]["constrained"], cfacs["T3"]["constrained"]; atol = 1e-10)
        @test cfacs["T1"]["unconstrained"] > cfacs["T3"]["unconstrained"] + 0.5

        # Verify Linear Constraints with >= sense (e.g. T1 >= 0.5)
        r_ge = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_optimize",
            "table_generation" => gen,
            "equal_groups" => [["T1", "T2", "T3"]],
            "linear_constraints" => [Dict("coeffs" => Dict("T1" => 1.0), "sense" => "ge", "rhs" => 0.5)],
            "trips" => 10,
            "max_iter" => 150,
        ))
        @test r_ge["ok"] == true && r_ge["data"]["feasible"] == true
        ge_facs = Dict(f["name"] => Float64(f["current"]) for f in r_ge["data"]["factors"] if f["continuous"])
        @test ge_facs["T1"] >= 0.5 - 1e-4
        @test isapprox(ge_facs["T1"], ge_facs["T2"]; atol = 1e-10)
    end

    @testset "3. Independent Validation Set Comparison (Table S9 / Fig. 4 — 4 Validation Runs)" begin
        dt = apply_s4_exclusions!(load_table(ex_path))
        QingFeng.SESSION[] = Session(deepcopy(dt), "Bioprocess Timing", String[])
        gen = QingFeng.desktop_dispatch(Dict("op" => "refresh"))["snapshot"]["table_generation"]

        r_run = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "run_table_script",
            "name" => "Fit Group: WITHOUT outliers",
        ))
        @test r_run["ok"] == true

        # Desktop validation comparison (auto-detects the 4 excluded Validation runs)
        r_val = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_validation",
            "table_generation" => gen,
            "scope" => "validation",
        ))
        @test r_val["ok"] == true
        vdata = r_val["data"]
        @test length(vdata["rows"]) == 4
        @test [r["row"] for r in vdata["rows"]] == [75, 76, 77, 78]
        groups = [r["group"] for r in vdata["rows"]]
        @test count(==("Phase-Dependent"), groups) == 2
        @test count(==("Static"), groups) == 2

        @test length(vdata["responses"]) == 7
        rmap = Dict(r["name"] => r for r in vdata["responses"])
        for rname in ("Viability", "Titer", "APG", "BPG", "LMW", "HMW", "Oligo")
            rr = rmap[rname]
            @test rr["n"] == 4
            @test rr["rmsep"] !== nothing && isfinite(rr["rmsep"])
            @test rr["mae"] !== nothing && isfinite(rr["mae"])
            @test rr["bias"] !== nothing && isfinite(rr["bias"])
            for e in rr["entries"]
                @test e["actual"] !== nothing && e["predicted"] !== nothing && e["residual"] !== nothing
                @test isapprox(e["residual"], e["actual"] - e["predicted"]; atol = 1e-9)
                @test e["ci_low"] < e["predicted"] < e["ci_high"]
                @test e["pi_low"] < e["ci_low"] && e["pi_high"] > e["ci_high"]
            end
        end

        # Verify Table S9 / Fig. 4 key validation results:
        # 1) All 4 Titer & HMW validation runs fall inside the 95% Prediction Interval (100% coverage)
        @test rmap["Titer"]["pi_coverage"] == 1.0
        @test rmap["HMW"]["pi_coverage"] == 1.0
        # 2) Phase-Dependent validation runs (Bio 76, 77) dramatically beat Static validation runs (Bio 78, 79) in Titer (~+1550 mg/L)
        titer_pd = [e["actual"] for e in rmap["Titer"]["entries"] if e["group"] == "Phase-Dependent"]
        titer_st = [e["actual"] for e in rmap["Titer"]["entries"] if e["group"] == "Static"]
        @test sum(titer_pd) / length(titer_pd) - sum(titer_st) / length(titer_st) > 1500.0
        # 3) Nominal override (Block = "2") improves LMW & Oligo predictions on the validation campaign
        r_val_b2 = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_validation",
            "table_generation" => gen,
            "scope" => "validation",
            "nominal_overrides" => Dict("Block" => "2"),
        ))
        @test r_val_b2["ok"] == true
        rmap_b2 = Dict(r["name"] => r for r in r_val_b2["data"]["responses"])
        @test rmap_b2["LMW"]["pi_coverage"] == 1.0
        @test rmap_b2["LMW"]["rmsep"] < rmap["LMW"]["rmsep"]

        # 4) Table 2 exact block-invariant Δ(PD - Static) ± 95% PI parity (paper Section 3.5 / Table 2)
        @test length(vdata["group_diff"]) == 7
        gd_map = Dict(g["name"] => g for g in vdata["group_diff"])
        @test isapprox(gd_map["Titer"]["obs_delta"], 1555.5; atol = 0.5)
        @test gd_map["Titer"]["in_pi"] == true
        @test gd_map["HMW"]["in_pi"] == true
        # Check exact paper Table 2 adapted SCD (PD SCD=1, Static SCD=0) predictions match to 0.1
        fits_s4 = QingFeng._desktop_active_sls_fits(QingFeng.SESSION[].table)
        s_pd = Dict{Symbol,Any}(:T1=>1.0, :DO1=>0.0, :T2=>-1.0, :DO2=>-1.0, :T3=>-1.0, :DO3=>-1.0, :SCD=>1.0, :Feed=>3/7, :Block=>"Validation")
        s_st = Dict{Symbol,Any}(:T1=>-0.15, :DO1=>-1.0, :T2=>-0.15, :DO2=>-1.0, :T3=>-0.15, :DO3=>-1.0, :SCD=>0.0, :Feed=>0.0, :Block=>"Validation")
        expected_table2 = Dict(
            :Viability => 9.1, :Titer => 1940.0, :APG => -4.0,
            :BPG => 2.7, :LMW => -0.7, :HMW => 3.1, :Oligo => 1.1,
        )
        for fit in fits_s4
            pd = QFStats.predict_difference(fit, s_pd, s_st; dt = QingFeng.SESSION[].table, n_a = 2, n_b = 2)
            tol = fit.response === :Titer ? 50.0 : 0.15
            @test isapprox(pd.delta, expected_table2[fit.response]; atol = tol)
            @test isfinite(pd.pi_half) && pd.pi_half > 0
        end

        # 5) Built-in SLS report option :validation_comparison => true renders Validation Set Comparison table
        rep_vc = run_platform(:FitModel, dt, RoleSpec(y = [:Titer]);
            effects = ["T1", "T2", "T3", "DO1", "DO2", "DO3", "SCD", "Feed",
                       "T1*T1", "T1*T2", "T2*T2", "T1*Feed", "T3*Feed"],
            options = Dict(:validation_comparison => true))
        txt_vc = render_text(rep_vc)
        @test occursin("Validation Set Comparison", txt_vc)
        @test occursin("RMSEP", txt_vc)
        @test occursin("95% PI Coverage", txt_vc)
    end
end
