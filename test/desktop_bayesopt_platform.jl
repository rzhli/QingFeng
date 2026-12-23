using Test
using QFData
using QFStats
using QFPlatforms
using QFScript
using QingFeng

@testset "Bayesian Optimization Platform (Formulations & Complex Constraints)" begin
    @testset "Hit-and-Run linearly and cardinality constrained sampler" begin
        A = [0.0 0 0 1 1 1 1 1 0 0 0 0 0 0;
             0.0 0 0 0 0 0 0 0 1 1 1 1 1 1]
        b = [100.0, 100.0]
        L = [0.0, 0.5, 1.3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        U = [1.0, 15.0, 62.0, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100]
        G = [0, 0, 0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2]
        LC = [1, 1]
        UC = [2, 3]
        pts = random_linearly_constrained_uniform(400, A, b, L, U, 2, 0, 0;
            warmup = 20, stride = 10, groups = G, lower_card = LC, upper_card = UC, seed = 101)
        @test size(pts) == (400, 14)
        for i in 1:400
            @test isapprox(sum(@view pts[i, 4:8]), 100.0; atol = 1e-5)
            @test isapprox(sum(@view pts[i, 9:14]), 100.0; atol = 1e-5)
            @test 1 <= count(>(1e-6), @view pts[i, 4:8]) <= 2
            @test 1 <= count(>(1e-6), @view pts[i, 9:14]) <= 3
            @test 0.5 - 1e-6 <= pts[i, 2] <= 15.0 + 1e-6
            @test 1.3 - 1e-6 <= pts[i, 3] <= 62.0 + 1e-6
        end
    end

    @testset "LNP mixture + categorical formulation example" begin
        path = joinpath(@__DIR__, "..", "examples", "lnp-formulation-bo.qf")
        @test isfile(path)
        r_open = QingFeng.desktop_dispatch(Dict("op" => "open", "path" => path))
        @test r_open["ok"]

        # One-click launch from embedded startup script
        r_run = QingFeng.desktop_dispatch(Dict("op" => "run_table_script", "name" => "Bayes Opt Start Up Script for Next Batch"))
        @test r_run["ok"]
        @test r_run["data"]["dialog"] == "bayesopt_platform"
        bo = r_run["data"]["bo"]
        @test bo["phase"] == "Space Filling"
        @test length(bo["constraints"]) == 1
        @test bo["candidate_conforming"] == bo["candidate_total"]
        @test length(bo["batch"]) == 4

        # Every proposed LNP formulation respects mixture sum = 1 and component bounds
        for row in bo["batch"]
            xs = row["x"]
            mix_sum = Float64(xs[1]) + Float64(xs[2]) + Float64(xs[3]) + Float64(xs[4])
            @test isapprox(mix_sum, 1.0; atol = 1e-4)
            @test 0.01 - 1e-4 <= Float64(xs[1]) <= 0.05 + 1e-4
            @test 0.10 - 1e-4 <= Float64(xs[2]) <= 0.60 + 1e-4
            @test 0.10 - 1e-4 <= Float64(xs[3]) <= 0.60 + 1e-4
            @test 0.10 - 1e-4 <= Float64(xs[4]) <= 0.60 + 1e-4
            @test String(xs[5]) in ("H101", "H102", "H103")
        end

        # Custom batch add + profiler maximize + export append
        bo_id = bo["bo_id"]
        r_add = QingFeng.desktop_dispatch(Dict("op" => "bo_custom_add", "bo_id" => bo_id, "criterion" => "Upper Confidence Bound"))
        @test r_add["ok"]
        @test length(r_add["data"]["bo"]["batch"]) == 5

        r_prof = QingFeng.desktop_dispatch(Dict("op" => "bo_profile_update", "bo_id" => bo_id, "maximize" => true))
        @test r_prof["ok"]
        @test length(r_prof["data"]["profiler"]["slices"]) == 7

        r_exp = QingFeng.desktop_dispatch(Dict("op" => "bo_export_batch", "bo_id" => bo_id, "location" => "append"))
        @test r_exp["ok"]
        @test r_exp["data"]["added_rows"] == 5
        @test r_exp["data"]["total_rows"] == 9
    end

    @testset "Polymer multi-mixture cardinality-constrained example + external candidate set" begin
        path = joinpath(@__DIR__, "..", "examples", "polymer-formulation-bo.qf")
        cand_path = joinpath(@__DIR__, "..", "examples", "polymer-formulation-candidates.qf")
        @test isfile(path) && isfile(cand_path)

        r_open = QingFeng.desktop_dispatch(Dict("op" => "open", "path" => path))
        @test r_open["ok"]
        r_run = QingFeng.desktop_dispatch(Dict("op" => "run_table_script", "name" => "Bayes Opt Start Up Script for Next Batch"))
        @test r_run["ok"]
        bo = r_run["data"]["bo"]
        @test bo["candidate_total"] == 5000
        @test bo["candidate_conforming"] == 5000
        @test bo["phase"] == "Refine Model"
        @test length(bo["batch"]) == 2
        @test length(bo["models"]) == 4
        @test all(m -> m["loo_r2"] > 0.55, bo["models"])

        # Re-sort candidates and export batch to a new table
        bo_id = bo["bo_id"]
        r_sort = QingFeng.desktop_dispatch(Dict("op" => "bo_sort_candidates", "bo_id" => bo_id,
            "sort_by" => "ucb", "ucb_eta" => 2.5))
        @test r_sort["ok"]
        @test r_sort["data"]["bo"]["ucb_eta"] ≈ 2.5

        r_new = QingFeng.desktop_dispatch(Dict("op" => "bo_export_batch", "bo_id" => bo_id, "location" => "new_table"))
        @test r_new["ok"]
        @test r_new["data"]["location"] == "new_table"
        @test r_new["data"]["total_rows"] == 2

        # Direct Hit-and-Run candidate set generation via desktop bridge
        r_gen = QingFeng.desktop_dispatch(Dict(
            "op" => "bo_generate_constrained",
            "n_points" => 120,
            "warmup" => 15,
            "stride" => 5,
            "seed" => 7,
            "names" => ["A1", "A2", "A3", "G1", "G2", "G3"],
            "L" => [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
            "U" => [100.0, 100.0, 100.0, 100.0, 100.0, 100.0],
            "A" => [[1.0, 1.0, 1.0, 0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0, 1.0, 1.0]],
            "b" => [100.0, 100.0],
            "neq" => 2, "nle" => 0, "nge" => 0,
            "groups" => [1, 1, 1, 2, 2, 2],
            "lower_card" => [1, 1],
            "upper_card" => [2, 2],
            "categoricals" => [Dict("name" => "Reactor", "levels" => ["Kettle", "Rig"])],
        ))
        @test r_gen["ok"]
        @test r_gen["data"]["created_table"] === true
        @test r_gen["data"]["generated_rows"] == 120
    end

    @testset "General platform features: Exponential/Anisotropic kernels, Augmented Profiler, Formulas, Candidate Export, QFScript" begin
        # 1. QFScript Random Linearly Constrained Uniform + As Table
        script = """
        A = [1 1 1 0 0, 0 0 0 1 1];
        b = [100, 100];
        L = [0, 0, 0, 0, 0];
        U = [100, 100, 100, 100, 100];
        G = [1, 1, 1, 2, 2];
        LC = [1, 1];
        UC = [2, 2];
        pts = Random Linearly Constrained Uniform( 40, A, b, L, U, 2, 0, 0, 15, 5, 1e-8, G, LC, UC );
        dt = As Table( pts );
        """
        out_dt = QFScript.run_script(script)[end]
        @test out_dt isa DataTable
        @test n_rows(out_dt) == 40 && n_cols(out_dt) == 5
        for i in 1:40
            @test isapprox(out_dt["Col1"][i] + out_dt["Col2"][i] + out_dt["Col3"][i], 100.0; atol = 1e-4)
            @test isapprox(out_dt["Col4"][i] + out_dt["Col5"][i], 100.0; atol = 1e-4)
        end

        # 2. General launch with Exponential + All Pairwise Correlations (anisotropic categorical)
        path = joinpath(@__DIR__, "..", "examples", "lnp-formulation-bo.qf")
        @test QingFeng.desktop_dispatch(Dict("op" => "open", "path" => path))["ok"]
        r_l = QingFeng.desktop_dispatch(Dict(
            "op" => "bo_launch",
            "y" => ["Potency", "Particle Size"],
            "x" => ["PE Glylated Lipid", "Helper Lipid", "Ionizable Lipid", "Structural Lipid",
                    "Ionizable Lipid Type", "Lipid Nitrogen / Nucleic Phosphate Ratio", "Total Flow Rate"],
            "cont_kernel" => "Exponential",
            "nom_kernel" => "All Pairwise Correlations",
            "batch_size" => 2,
            "candidate_size" => 400,
        ))
        @test r_l["ok"]
        bo = r_l["data"]["bo"]
        bo_id = bo["bo_id"]
        @test bo["cont_kernel"] == "Exponential"
        @test bo["nom_kernel"] == "All Pairwise Correlations"
        @test !isnothing(bo["customizer_profiler"])

        # 3. Augmentation method override in Autoselect Batch
        r_sf = QingFeng.desktop_dispatch(Dict(
            "op" => "bo_autoselect", "bo_id" => bo_id, "batch_size" => 3,
            "augmentation_method" => "Refine Model",
        ))
        @test r_sf["ok"]
        @test r_sf["data"]["bo"]["phase"] == "Refine Model"
        @test length(r_sf["data"]["bo"]["batch"]) == 3

        # 4. Batch Customizer Augmented Profiler: Maximize UCB -> Add Current Profiler Settings -> Restore Best
        r_cp = QingFeng.desktop_dispatch(Dict(
            "op" => "bo_customizer_profile", "bo_id" => bo_id,
            "maximize_criterion" => "Upper Confidence Bound", "ucb_eta" => 2.0,
        ))
        @test r_cp["ok"]
        cur_f = r_cp["data"]["customizer_profiler"]["current_factors"]
        @test length(cur_f) == 7

        r_ap = QingFeng.desktop_dispatch(Dict(
            "op" => "bo_add_profiler_point", "bo_id" => bo_id,
            "settings" => Dict(k => v for (k, v) in cur_f),
            "reason" => "Custom Profiler Point",
        ))
        @test r_ap["ok"]
        @test length(r_ap["data"]["bo"]["batch"]) == 4

        r_rb = QingFeng.desktop_dispatch(Dict(
            "op" => "bo_customizer_profile", "bo_id" => bo_id, "restore_best" => true,
        ))
        @test r_rb["ok"]

        # 5. Save Prediction & Variance Formulas directly to Data Table
        r_fm = QingFeng.desktop_dispatch(Dict(
            "op" => "bo_save_formulas", "bo_id" => bo_id, "include_variance" => true,
        ))
        @test r_fm["ok"]
        @test r_fm["data"]["count"] == 4
        @test has_column(QingFeng.SESSION[].table, "Pred Formula Potency")
        @test has_column(QingFeng.SESSION[].table, "Pred Variance Potency")

        # 6. Export Batch with full Make Table options (including custom off-grid point!)
        r_eb = QingFeng.desktop_dispatch(Dict(
            "op" => "bo_export_batch", "bo_id" => bo_id, "location" => "append",
            "include_candidate_index" => true, "include_pred_responses" => true, "include_pred_sd" => true,
        ))
        @test r_eb["ok"]
        @test r_eb["data"]["added_rows"] == 4
        @test has_column(QingFeng.SESSION[].table, "Candidate Set Row")
        @test has_column(QingFeng.SESSION[].table, "Pred Potency")
        @test has_column(QingFeng.SESSION[].table, "Pred Std Dev Potency")

        # 7. Export Candidate Set to Data Table
        r_ec = QingFeng.desktop_dispatch(Dict("op" => "bo_export_candidates", "bo_id" => bo_id))
        @test r_ec["ok"]
        @test r_ec["data"]["created_table"] === true
        @test r_ec["data"]["rows"] == 400
    end
end
