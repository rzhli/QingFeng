"""
    QFPlatforms

Platform layer: QingFeng-style analysis platforms that take a `DataTable` plus a
role mapping, call `QFStats`, and return a `QFCore.AnalysisReport` (report
tree + reproducible script).

P3 implements `:Distribution`, `:FitYbyX`, `:FitModel` and the Multivariate
family (`:Multivariate`, `:PrincipalComponents`, `:FactorAnalysis`,
`:Discriminant`, `:HierarchicalCluster`, `:KMeansCluster`,
`:PartialLeastSquares`); `:Correlation` is the P0 correlation matrix.
"""
module QFPlatforms

using Printf
using Random
using Statistics
using Distributions
using QFCore
using QFData
using QFStats

include("roles.jl")
include("launcher.jl")
include("distribution.jl")
include("correlation.jl")
include("fitmodel.jl")
include("fityx.jl")
include("matched_pairs.jl")
include("multivariate.jl")
include("controlchart.jl")
include("process_capability.jl")
include("doe.jl")
include("doe_existing.jl")
include("partition.jl")
include("profiler.jl")
include("graphs.jl")
include("standard_analyze.jl")
include("curve_models.jl")
include("screening_and_multivariate.jl")
include("specialized_modeling.jl")
include("predictive.jl")
include("pro_modeling.jl")
include("pro_specialized.jl")
include("survival.jl")

export RoleSpec, run_platform, platform_names, by_groups,
       PlatformRole, platform_roles, platform_defaults, platform_display_name,
       stepwise_to_sls

"""
    platform_names() -> Vector{Symbol}

Platforms implemented so far.
"""
platform_names() = [:Distribution, :FitYbyX, :MatchedPairs, :Correlation, :FitModel, :Multivariate,
                    :PrincipalComponents, :FactorAnalysis, :Discriminant,
                    :HierarchicalCluster, :KMeansCluster, :PartialLeastSquares,
                    :ControlChart, :ProcessCapability, :Pareto, :DOE, :Partition, :Profiler, :ContourProfiler,
                    :GraphBuilder, :BubblePlot, :ScatterplotMatrix, :ParallelPlot, :CellPlot,
                    :Scatterplot3D, :ContourPlot, :TernaryPlot, :SurfacePlot, :MixtureProfiler, :CustomProfiler,
                    :Tabulate, :ExploreOutliers, :ExploreMissingValues, :MSA, :VariabilityGauge, :TimeSeries, :FitCurve,
                    :ResponseScreening, :PredictorScreening, :ExplorePatterns, :ProcessScreening, :ManageLimits,
                    :NormalMixtures, :ClusterVariables, :ItemAnalysis, :MultipleCorrespondence, :Categorical,
                    :TextExplorer, :Nonlinear, :GaussianProcess, :TimeSeriesForecast,
                    :MultidimensionalScaling, :LatentClassAnalysis, :ModelDrivenMCC,
                    :ShortRunChart, :LaneyPChart, :LaneyUChart, :FitTwoLevelScreening, :FitGroupOrthogonal,
                    :Neural, :NaiveBayes, :ModelComparison, :AssociationAnalysis, :MultivariateEmbedding,
                    :ThreeWayChart, :RareEventChart, :Diagram,
                    :CumulativeDamage, :FatigueModel, :RepeatedMeasuresDegradation, :DestructiveDegradation,
                    :Choice, :MaxDiff, :MultipleFactorAnalysis,
                    :BootstrapForest, :BoostedTree, :KNearestNeighbors, :SupportVectorMachines,
                    :ModelScreening, :MakeValidationColumn, :FormulaDepot, :BayesianOptimization,
                    :FunctionalDataExplorer, :ProcessHistoryExplorer, :StructuralEquationModels,
                    :ReliabilityBlockDiagram, :RepairableSystemsSimulation, :Uplift,
                    :MarkerStatistics, :MarkerSimulation, :MarkerRelatedness, :MarkerAdmixture,
                    :MarkerImputation, :LifeSciencesNormalization, :DistanceMatrix,
                    :Survival, :LifeDistribution, :FitLifeByX, :Recurrence, :ReliabilityGrowth,
                    :Degradation, :ReliabilityForecast]

"""
    run_platform(platform::Symbol, dt::DataTable, roles::RoleSpec; kwargs...)
        -> AnalysisReport

Run one platform. `roles` carries the role mapping (Y, X, By, Weight, Freq,
Group). Platforms that cannot honour a role in P0 raise `ArgumentError` rather
than silently computing something different.
"""
run_platform(platform::Symbol, dt::DataTable, roles::RoleSpec = RoleSpec(); kwargs...) =
    _run(Val(platform), dt, roles; kwargs...)

function _run(::Val{P}, dt::DataTable, roles::RoleSpec; kwargs...) where {P}
    throw(ArgumentError("Platform $(P) is not implemented yet. Available: " *
                        join(string.(platform_names()), ", ") * "."))
end

end # module
