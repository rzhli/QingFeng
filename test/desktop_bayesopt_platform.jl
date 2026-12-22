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
end
