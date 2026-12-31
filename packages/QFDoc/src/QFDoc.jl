"""
    QFDoc

Document layer (P6): journals, projects, workflows, notebooks, apps and
add-ins. The reference's document formats are mostly plain script-dialect
text (projects, workflows, app sources, journals), so the readers reuse the
`QFScript` parser and keep anything outside the modeled subset as opaque,
verbatim text; workflows run their steps through `run_script`. Where the
installed tree is silent the choice is marked *Inferred* (see
`docs/specs/Documents.md`).
"""
module QFDoc

using QFCore
using QFData
using QFScript
using CodecZlib
using ZipArchives
using Base64
using UUIDs

include("common.jl")
include("journal.jl")
include("journal_tables.jl")
include("project.jl")
include("workflow.jl")
include("addin.jl")
include("app.jl")
include("notebook.jl")

export Journal, PictureNode, OpaqueNode, journal_text, journal_from_text,
       save_journal, load_journal, journal_catalog, journal_table,
       Project, ProjectTable, ProjectLayout, SplitterBox, TabBox, TabPageBox, OpaqueLayout,
       add_table!, project_script, project_from_text, save_project, load_project,
       Workflow, WorkflowStep, WorkflowAsset, WorkflowRefTable, WorkflowRefColumn,
       workflow_text, workflow_from_text, save_workflow, load_workflow,
       run_workflow, workflow_steps,
       AddIn, load_addin, save_addin, addin_definition, addin_commands,
       AppSource, AppTable, app_text, app_from_text, save_app, load_app,
       dashboard_templates, dashboard_cells, new_dashboard,
       Notebook, NotebookBlock, add_block!, run_all!, notebook_script,
       notebook_text, notebook_from_text, save_notebook, load_notebook

end # module
