using Test
using QFCore
using QFData
using QFGraph
using CairoMakie: Figure

_fig_ok(f) = f isa Figure && !isempty(f.content)

@testset "QFGraph" begin
    v = [1.2, 3.4, 2.2, 5.1, 4.4, 3.3, 2.9, 6.0, 4.1, 3.8]
    x = collect(1.0:10.0)
    y = 2 .* x .+ [0.3, -0.2, 0.1, 0.4, -0.5, 0.2, -0.1, 0.3, -0.4, 0.1]

    @testset "every kind renders" begin
        specs = PlotSpec[
            PlotSpec(:design_fds; data=Dict("x"=>[0.,.5,1.],"y"=>[.2,.4,.8])),
            PlotSpec(:design_leverage; data=Dict("x"=>[1,3,4],"y"=>[.3,.6,.5])),
            PlotSpec(:histogram; data = Dict("values" => v), options = Dict("column" => "y")),
            PlotSpec(:outlier_box_plot; data = Dict("values" => v), options = Dict("column" => "y")),
            PlotSpec(:normal_quantile_plot; data = Dict("values" => sort(v)), options = Dict("column" => "y")),
            PlotSpec(:cdf_plot; data = Dict("values" => sort(v)), options = Dict("column" => "y")),
            PlotSpec(:fitted_density; data = Dict("values" => v, "curve_x" => collect(1.0:0.5:6.0), "curve_y" => fill(0.2, 11)),
                     options = Dict("family" => "normal", "label" => "Normal")),
            PlotSpec(:bar_chart; data = Dict("levels" => ["a", "b", "c"], "counts" => [3, 5, 2])),
            PlotSpec(:mosaic_plot; data = Dict("levels" => ["a", "b", "c"], "counts" => [3, 5, 2])),
            PlotSpec(:mosaic; data = Dict("x_levels" => ["p", "q"], "y_levels" => ["lo", "hi"], "counts" => [5 2; 1 5]),
                     options = Dict("x" => "x", "y" => "y")),
            PlotSpec(:scatter; data = Dict("x" => x, "y" => y), options = Dict("x" => "x", "y" => "y")),
            PlotSpec(:density_ellipse; data = Dict("x" => x, "y" => y), options = Dict("probability" => 0.9)),
            PlotSpec(:oneway_plot; data = Dict("levels" => ["a", "b"], "groups" => [[1.0, 2.0, 3.0], [2.5, 3.5, 4.0]]),
                     options = Dict("box_plots" => true, "x" => "g", "y" => "y")),
            PlotSpec(:logistic_plot; data = Dict("x" => "x", "levels" => ["lo", "hi"], "x_values" => x,
                                                 "actual" => [i <= 5 ? "lo" : "hi" for i in 1:10],
                                                 "probabilities" => hcat(range(0.9, 0.1; length = 10), range(0.1, 0.9; length = 10))),
                     options = Dict("y" => "y")),
            PlotSpec(:residual_by_predicted; data = Dict("fitted" => y, "residuals" => y .- 2 .* x), options = Dict("y" => "y")),
            PlotSpec(:effect_leverage; data = Dict("x" => x, "actual" => y, "mean_response" => 11.,
                "curve_x" => [1., 10.], "curve_y" => [2., 20.], "lower" => [1., 19.], "upper" => [3., 21.],
                "p" => .0002, "colors" => [2; zeros(Int, 9)], "markers" => [9; zeros(Int, 9)],
                "hidden" => [true; falses(9)]), options = Dict("y" => "y", "effect" => "x", "language" => "zh-CN")),
            PlotSpec(:outlier_distances; data = Dict("rows" => 1:10, "distances" => v), options = Dict("ucl" => 5.0)),
            PlotSpec(:score_plot; data = Dict("scores" => hcat(x, y), "rows" => 1:10), options = Dict("columns" => ["Prin1", "Prin2"])),
            PlotSpec(:loading_plot; data = Dict("loadings" => [0.8 0.1; 0.3 0.9; -0.5 0.4]), options = Dict("variables" => ["a", "b", "c"])),
            PlotSpec(:factor_loading_plot; data = Dict("loadings" => [0.8 0.1; 0.3 0.9]),
                     options = Dict("variables" => ["a", "b"], "factors" => ["F1", "F2"])),
            PlotSpec(:scree_plot; data = Dict("eigenvalues" => [2.5, 1.2, 0.3], "numbers" => [1, 2, 3])),
            PlotSpec(:canonical_plot; data = Dict("scores" => hcat(x, y), "groups" => [i <= 5 ? "u" : "v" for i in 1:10], "rows" => 1:10)),
            PlotSpec(:dendrogram; data = Dict("merges" => [-1 -2; -3 -4; 1 2], "heights" => [1.0, 1.5, 4.0], "rows" => 1:4,
                                              "labels" => ["p", "q", "r", "s"]), options = Dict("nclusters" => 2)),
            PlotSpec(:cluster_biplot; data = Dict("scores" => hcat(x, y), "clusters" => [1, 1, 1, 2, 2, 2, 3, 3, 3, 3], "rows" => 1:10)),
            PlotSpec(:root_mean_press_plot; data = Dict("factors" => [1, 2, 3], "values" => [1.2, 0.9, 1.0])),
            PlotSpec(:vip_plot; data = Dict("predictors" => ["a", "b", "c"], "vip" => [1.3, 0.7, 1.0])),
            PlotSpec(:control_chart; data = Dict("labels" => 1:10, "statistic" => v, "center" => fill(3.6, 10),
                                                 "lcl" => fill(1.0, 10), "ucl" => fill(6.2, 10), "sigma" => fill(0.9, 10),
                                                 "sizes" => fill(5, 10), "phase" => vcat(fill("A", 5), fill("B", 5)),
                                                 "violations" => [8]),
                     options = Dict("kind" => "xbar", "ylabel" => "Mean of y", "k" => 3)),
            PlotSpec(:cusum; data = Dict("labels" => 1:10, "statistic" => v .- 3.6, "high" => cumsum(max.(v .- 3.6, 0)),
                                         "low" => cumsum(max.(3.6 .- v, 0)), "h" => 4.0, "violations" => Int[]),
                     options = Dict("two_sided" => true)),
            PlotSpec(:oc_curve; data = Dict("x" => collect(-3.0:0.5:3.0), "detection" => abs.(collect(-3.0:0.5:3.0)) ./ 3),
                     options = Dict("xlabel" => "Process Mean")),
            PlotSpec(:pareto; data = Dict("causes" => ["a", "b", "c"], "counts" => [8, 4, 1], "cum_percent" => [61.5, 92.3, 100.0]),
                     options = Dict("cum_percent_curve" => true)),
            PlotSpec(:color_map_correlations; data = Dict("names" => ["a", "b", "c"],
                                                          "matrix" => [1.0 0.2 -0.4; 0.2 1.0 0.1; -0.4 0.1 1.0])),
            PlotSpec(:partition_tree; data = Dict("id" => [1, 2, 3], "parent" => [0, 1, 1],
                                                  "label" => ["All Rows", "x<6.0", "x>=6.0"], "count" => [10, 5, 5],
                                                  "mean" => [3.0, 1.0, 5.0], "probs" => [Float64[], Float64[], Float64[]]),
                     options = Dict("levels" => String[])),
            PlotSpec(:prediction_profiler;
                     data = Dict("x" => Dict("grid" => x, "predicted" => y, "lower" => y .- 1, "upper" => y .+ 1),
                                 "g" => Dict("grid" => ["a", "b"], "predicted" => [2.0, 3.5], "lower" => [1.0, 2.5], "upper" => [3.0, 4.5])),
                     options = Dict("response" => "y", "current" => Dict(:x => 5.5, :g => "a"))),
            PlotSpec(:contour_profiler; data = Dict("horizontal" => "x", "vertical" => "z", "hgrid" => collect(0.0:1.0:4.0),
                                                    "vgrid" => collect(0.0:1.0:4.0),
                                                    "surfaces" => Dict("y" => Float64[i + j for i in 0:4, j in 0:4])),
                     options = Dict("contours" => Dict("y" => 4.0))),
            PlotSpec(:survival_plot; data = Dict("groups" => ["A", "B"], "time" => [[1.0, 2.0, 3.0], [1.5, 2.5]],
                                                 "survival" => [[0.9, 0.6, 0.3], [0.8, 0.4]])),
            PlotSpec(:life_profiler; data = Dict("argument" => x, "estimate" => y ./ 25, "lower" => y ./ 25 .- 0.05, "upper" => y ./ 25 .+ 0.05),
                     options = Dict("kind" => "distribution", "label" => "Weibull Distribution", "distribution" => "Weibull")),
            PlotSpec(:mcf_plot; data = Dict("age" => [1.0, 2.0, 3.0], "mcf" => [0.5, 1.0, 1.5], "lower" => [0.2, 0.6, 1.0], "upper" => [0.8, 1.4, 2.0]),
                     options = Dict("group" => "all")),
            PlotSpec(:cumulative_events_plot; data = Dict("time" => [1.0, 3.0, 7.0], "cumulative" => [1, 2, 3], "fitted" => [0.9, 2.1, 3.0])),
            PlotSpec(:mtbf_plot; data = Dict("time" => [1.0, 3.0, 7.0], "cumulative_mtbf" => [1.0, 1.5, 2.3])),
            PlotSpec(:forecast_plot; data = Dict("period" => [1, 2, 3], "expected" => [2.0, 2.5, 3.0], "cumulative" => [2.0, 4.5, 7.5])),
        ]
        for spec in specs
            f = figure(spec)
            @test _fig_ok(f)
        end
        @test length(unique(s.kind for s in specs)) == length(specs)
        @test all(s -> s.kind in plot_kinds(), specs)
    end

    @testset "data-dependent kinds, placeholders, kind list" begin
        dt = DataTable("g"; columns = [Column("x", x), Column("y", y), Column("z", reverse(x)),
                                       Column("u", [i <= 5 ? "A" : "B" for i in 1:10]), Column("c", zeros(Int, 10))])
        sm = PlotSpec(:scatterplot_matrix; data = Dict("columns" => ["x", "y", "z"]),
                      options = Dict("density_ellipses" => true, "level" => 0.95))
        @test _fig_ok(figure(sm; data = dt))
        @test _fig_ok(figure(sm))                                             # placeholder, no throw
        ap = PlotSpec(:actual_by_predicted; data = Dict("fitted" => y, "rows" => collect(1:10)), options = Dict("y" => "y"))
        @test _fig_ok(figure(ap; data = dt)) && _fig_ok(figure(ap))
        dg = PlotSpec(:degradation_plot; data = Dict("units" => ["A", "B"], "fitted" => y, "rows" => collect(1:10)),
                      options = Dict("y" => "y", "time" => "x", "label" => "u", "upper_spec" => 15.0, "lower_spec" => NaN))
        @test _fig_ok(figure(dg; data = dt))
        lx = PlotSpec(:life_by_x_scatter; data = Dict("levels" => [1.0, 10.0]),
                      options = Dict("x" => "x", "y" => "y", "censor" => "c", "distribution" => "Weibull", "relationship" => "Linear"))
        @test _fig_ok(figure(lx; data = dt))
        @test _fig_ok(figure(PlotSpec(:no_such_kind)))
        @test _fig_ok(figure(PlotSpec(:histogram; data = Dict("values" => v)); title = "Distributions > y"))
        @test _fig_ok(figure(PlotSpec(:capability_histogram; data = Dict("values" => v),
                                      options = Dict("column" => "y", "lsl" => 1.0, "target" => 5.0, "usl" => 9.0))))
        @test _fig_ok(figure(PlotSpec(:capability_histogram; data = Dict("values" => v),
            options = Dict("column" => "y", "lsl" => 2.0, "within_sigma" => 1.4, "overall_sigma" => 1.6))))
        @test _fig_ok(figure(PlotSpec(:control_chart; data = Dict("labels" => 1:10, "statistic" => v,
            "center" => fill(3.6, 10), "lcl" => fill(1.0, 10), "ucl" => fill(6.2, 10),
            "row_markers" => repeat([7, 3], 5), "row_colors" => repeat([3, 2], 5)),
            options = Dict("kind" => "im", "ylabel" => "y", "lsl" => 2.0))))
        for connect in (true, false)
            display = Dict("connect_line" => connect, "show_points" => !connect)
            @test _fig_ok(figure(PlotSpec(:control_chart; data = Dict("labels" => 1:10, "statistic" => v,
                "center" => fill(3.6, 10), "lcl" => fill(1.0, 10), "ucl" => fill(6.2, 10)), options = display)))
            @test _fig_ok(figure(PlotSpec(:cusum; data = Dict("high" => v, "low" => reverse(v), "h" => 5.0),
                options = display)))
        end
        @test _fig_ok(figure(PlotSpec(:matched_pairs; data = Dict("mean" => collect(1.0:5.0), "diff" => [0.2, -0.1, 0.4, 0.3, 0.0],
                                      "mean_diff" => 0.16, "ci_low" => -0.05, "ci_high" => 0.37),
                                      options = Dict("x" => "before", "y" => "after"))))
        @test _fig_ok(figure(PlotSpec(:graph_builder; data = Dict("x" => collect(1.0:5.0), "y" => collect(2.0:6.0), "x_numeric" => true, "y_numeric" => true), options = Dict("element" => "points"))))
        @test _fig_ok(figure(PlotSpec(:bubble_plot; data = Dict("x" => [1.0, 2.0, 3.0], "y" => [2.0, 3.0, 1.0], "sizes" => [5.0, 10.0, 20.0]))))
        @test _fig_ok(figure(PlotSpec(:parallel_plot; data = Dict("columns" => ["A", "B", "C"], "matrix" => [0.1 0.5 0.9; 0.8 0.3 0.2]))))
        @test _fig_ok(figure(PlotSpec(:cell_plot; data = Dict("columns" => ["A", "B"], "row_labels" => ["1", "2"], "matrix" => [1.0 -1.0; 0.5 0.2]))))
        @test _fig_ok(figure(PlotSpec(:scatterplot_3d; data = Dict("x" => [1.0, 2.0], "y" => [3.0, 4.0], "z" => [5.0, 6.0]))))
        @test _fig_ok(figure(PlotSpec(:contour_plot; data = Dict("gx" => [0.0, 1.0], "gy" => [0.0, 1.0], "z" => [1.0 2.0; 3.0 4.0], "x" => [0.2, 0.8], "y" => [0.3, 0.7]))))
        @test _fig_ok(figure(PlotSpec(:ternary_plot; data = Dict("px" => [0.2, 0.5, 0.7], "py" => [0.1, 0.4, 0.2]))))
        @test _fig_ok(figure(PlotSpec(:surface_plot; data = Dict("gx" => [0.0, 1.0], "gy" => [0.0, 1.0], "z" => [1.0 2.0; 3.0 4.0], "x" => [0.2, 0.8], "y" => [0.3, 0.7], "pts_z" => [1.5, 3.5]))))
        @test _fig_ok(figure(PlotSpec(:mixture_profiler; data = Dict("px" => [0.2, 0.5, 0.7], "py" => [0.1, 0.4, 0.2], "z" => [10.0, 15.0, 12.0], "opt_px" => 0.5, "opt_py" => 0.4))))
        @test _fig_ok(figure(PlotSpec(:variability_chart; data = Dict("groups" => ["A", "A", "B", "B"], "values" => [1.0, 1.2, 2.0, 2.3]))))
        @test _fig_ok(figure(PlotSpec(:time_series_plot; data = Dict("t" => collect(1.0:5.0), "y" => [1.0, 1.2, 1.5, 1.3, 1.6], "ft" => [6.0, 7.0], "fy" => [1.55, 1.52]))))
        @test _fig_ok(figure(PlotSpec(:acf_plot; data = Dict("lags" => [1, 2, 3], "acf" => [0.5, 0.2, -0.1], "band" => 0.4))))
        @test _fig_ok(figure(PlotSpec(:fit_curve_plot; data = Dict("x" => [1.0, 2.0, 3.0], "y" => [2.0, 4.0, 7.0], "gx" => [1.0, 2.0, 3.0], "curve_names" => ["Linear"], "curves" => [[2.0, 4.5, 7.0]]))))
        @test _fig_ok(figure(PlotSpec(:studentized_residuals; data = Dict("rows" => [1, 2, 3, 4], "values" => [0.5, -1.2, 0.8, -0.3], "indiv_limit" => 2.5, "bonferroni_limit" => 3.2))))
        @test _fig_ok(figure(PlotSpec(:residual_by_row; data = Dict("rows" => [1, 2, 3, 4], "residuals" => [0.5, -1.2, 0.8, -0.3]))))
        @test _fig_ok(figure(PlotSpec(:residual_normal_quantile; data = Dict("quantiles" => [-1.0, -0.3, 0.3, 1.0], "residuals" => [-1.2, -0.3, 0.5, 0.8], "curve_x" => [-1.5, 1.5], "curve_y" => [-1.5, 1.5], "lower" => [-2.0, 1.0], "upper" => [-1.0, 2.0]))))
        @test length(plot_kinds()) == 62
        @test all(k -> hasmethod(QFGraph._draw!, Tuple{Any,Val{k},Any,Any}), plot_kinds())
    end

    @testset "report figures and files" begin
        root = OutlineNode("Distributions", ReportNode[
            OutlineNode("y", ReportNode[
                PlotNode(PlotSpec(:histogram; data = Dict("values" => v), options = Dict("column" => "y"))),
                TableNode(["a"], Any[Any[1]]),
                OutlineNode("Fitted Normal", ReportNode[PlotNode(PlotSpec(:fitted_density; data = Dict("values" => v)))])])])
        rep = AnalysisReport(:Distribution, Dict(:Y => [:y]), root; script = ["Distribution( Y( :y ) );"])
        ps = plot_specs(rep)
        @test [p.path for p in ps] == ["Distributions > y", "Distributions > y > Fitted Normal"]
        fs = figures(rep)
        @test length(fs) == 2 && fs[1].kind === :histogram && all(_fig_ok(f.figure) for f in fs)
        dir = mktempdir()
        paths = render_report(rep, dir; format = :png)
        @test length(paths) == 2 && all(isfile, paths) && all(p -> filesize(p) > 0, paths)
        @test basename(paths[1]) == "plot_01_histogram.png"
        svg = save_figure(joinpath(dir, "h.svg"), fs[1].figure)
        @test isfile(svg) && filesize(svg) > 0
        pdfs = render_report(rep, joinpath(dir, "pdf"); format = :pdf)
        @test all(p -> endswith(p, ".pdf") && filesize(p) > 0, pdfs)
        @test_throws ArgumentError render_report(rep, dir; format = :gif)
    end
end
