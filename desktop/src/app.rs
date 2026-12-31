use crate::i18n::t;
use crate::{engine::Engine, files::FilePicker, model::*};
use crate::{
    preferences::{Prefs, PrefsDialog},
    scripts::{Language as ScriptLanguage, Scripts},
};
use eframe::egui::{self, Color32, RichText, Ui};
use egui_extras::{Column as GridColumn, TableBuilder};
use crate::{native, payload::Value};
use std::{
    collections::{BTreeMap, HashMap, HashSet, VecDeque},
    path::PathBuf,
    time::Duration,
};

macro_rules! tf {
    ($en:literal, $zh:literal $(, $arg:expr)* $(,)?) => {
        if crate::i18n::current_locale() == crate::i18n::Locale::English {
            format!($en $(, $arg)*)
        } else { format!($zh $(, $arg)*) }
    };
}

const BLUE: Color32 = Color32::from_rgb(35, 105, 169);
const RED: Color32 = Color32::from_rgb(190, 51, 44);
const TABLE_TEAL: Color32 = Color32::from_rgb(51, 119, 133);
const TABLE_COLUMN_WIDTH: f32 = 105.0;
const TABLE_ROW_GUTTER: f32 = 46.0;

include!("table_commands.rs");
include!("menu_tree.rs");

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
enum Tab {
    Home,
    Data,
    Report,
    Script,
    Design,
    EasyDoe,
    Augment,
    Screening,
    ScreeningFit,
}

#[derive(Clone, Copy)]
enum ReplaceChoice {
    Save,
    Discard,
    Cancel,
}

fn replaces_document(request: &Value) -> bool {
    if request["op"] == "doc_journal" {
        return request["action"] == "open_table";
    }
    matches!(
        request["op"].as_str(),
        Some(
            "open"
                | "excel_import_run"
                | "sample"
                | "new"
                | "close"
                | "app_quit"
                | "revert"
                | "database_open"
                | "custom_design_table"
                | "easy_doe_export"
                | "augment_design_open"
                | "augment_design_table"
                | "dsd_table"
        )
    )
}

struct EditCell {
    row: usize,
    column: String,
    value: String,
    focus: bool,
}
impl EditCell {
    fn request(&self) -> Value {
        native!({"op":"set_cell","row":self.row,"column":self.column,"value":self.value,"grow":true})
    }
}

#[derive(Clone, Copy)]
enum CellAction {
    AddColumn(usize, usize, bool),
    Select(usize, usize),
    Start(usize, usize),
    Commit(Option<(usize, usize)>),
    Cancel,
}
#[derive(Clone, Copy)]
struct HeaderDrag {
    columns: bool,
    first: usize,
    last: usize,
    additive: bool,
}
impl HeaderDrag {
    fn contains(self, index: usize) -> bool {
        (self.first.min(self.last)..=self.first.max(self.last)).contains(&index)
    }
}
struct LauncherOptions {
    cc_chart: String,
    cc_k: String,
    cc_sample_size: String,
    cc_phase: String,
    cc_sigma: String,
    cc_range_span: String,
    cc_median_mr: bool,
    cc_span: String,
    cc_weight: String,
    cc_h: String,
    cc_shift: String,
    cc_head_start: String,
    cc_two_sided: bool,
    cc_data_units: bool,
    cc_on: String,
    cc_tests: bool,
    cc_oc_curve: bool,
    cc_capability: bool,
    cc_show_specs: bool,
    cc_probability: bool,
    pc_lsl: String,
    pc_target: String,
    pc_usl: String,
    pc_sigma: String,
    alpha: String,
    gb_element: String,
    gb_title: String,
    gb_show_legend: bool,
    sm_ellipses: bool,
    scale_standardized: bool,
    tabulate_stat: String,
    ts_horizon: String,
}

impl Default for LauncherOptions {
    fn default() -> Self {
        Self {
            cc_chart: "auto".into(),
            cc_k: "3".into(),
            cc_sample_size: String::new(),
            cc_phase: String::new(),
            cc_sigma: String::new(),
            cc_range_span: "2".into(),
            cc_median_mr: false,
            cc_span: "3".into(),
            cc_weight: "0.2".into(),
            cc_h: "5".into(),
            cc_shift: "1".into(),
            cc_head_start: "0".into(),
            cc_two_sided: true,
            cc_data_units: false,
            cc_on: "means".into(),
            cc_tests: false,
            cc_oc_curve: false,
            cc_capability: true,
            cc_show_specs: false,
            cc_probability: false,
            pc_lsl: String::new(),
            pc_target: String::new(),
            pc_usl: String::new(),
            pc_sigma: String::new(),
            alpha: "0.05".into(),
            gb_element: "auto".into(),
            gb_title: String::new(),
            gb_show_legend: true,
            sm_ellipses: false,
            scale_standardized: true,
            tabulate_stat: "mean".into(),
            ts_horizon: "10".into(),
        }
    }
}

#[derive(Default)]
struct Launcher {
    platform: String,
    roles: BTreeMap<String, Vec<String>>,
    selected: HashSet<String>,
    search: String,
    keep_open: bool,
    options: LauncherOptions,
}

#[derive(Default)]
struct DatabaseDialog {
    path: String,
    tables: Vec<String>,
    selected: String,
}

pub struct Workbench {
    engine: Engine,
    snapshot: Snapshot,
    ready: bool,
    /// True until Julia answers the first request. The window is usable during
    /// this time: engine commands wait in `pending` and run in order afterwards.
    starting: bool,
    started: std::time::Instant,
    busy: bool,
    status: String,
    error: String,
    output: String,
    tab: Tab,
    data_open: bool,
    report_open: bool,
    script_open: bool,
    design_open: bool,
    custom_design: crate::custom_design::CustomDesign,
    easy_doe_open: bool,
    easy_doe: crate::easy_doe::EasyDoe,
    screening_open: bool,
    screening: crate::screening::ScreeningDesign,
    screening_fit_open: bool,
    screening_fit: crate::screening::ScreeningFit,
    augment_open: bool,
    augment_design: crate::augment_design::AugmentDesign,
    modal_view: Tab,
    focus_view: Option<Tab>,
    window_used: HashMap<Tab, std::time::Instant>,
    window_opened: HashMap<Tab, std::time::Instant>,
    /// Hidden windows keep their state but are not shown until viewed or unhidden.
    window_hidden: std::collections::HashSet<Tab>,
    window_minimized: std::collections::HashSet<Tab>,
    window_minimize: HashMap<Tab, bool>,
    window_focused: HashMap<Tab, bool>,
    pub(crate) frame_pacer: crate::frame_pacer::FramePacer,
    preferences_open: bool,
    prefs: Prefs,
    prefs_path: Result<PathBuf, String>,
    prefs_dialog: Option<PrefsDialog>,
    prefs_applied: bool,
    scripts: Scripts,
    quick_open: Option<String>,
    database: Option<DatabaseDialog>,
    row_filter: Option<crate::row_filter::RowFilter>,
    data_filter: Option<crate::data_filter::DataFilter>,
    table_filter: Option<crate::table_filter::TableFilter>,
    row_editor: Option<crate::row_editor::RowEditor>,
    evaluate_design: Option<crate::evaluate_design::EvaluateDesign>,
    compare_designs: Option<crate::evaluate_design::CompareDesignsDialog>,
    fit_model: Option<crate::fit_model::FitModel>,
    fit_profilers: crate::fit_profilers::FitProfilersState,
    oc_curve: Option<crate::oc_curve::OcCurveDialog>,
    tables_dialog: Option<crate::tables_dialog::TablesDialog>,
    classical_doe: Option<crate::classical_doe::ClassicalDoeDialog>,
    sample_size: Option<crate::sample_size::SampleSizeDialog>,
    doc_dialog: Option<crate::documents::DocDialog>,
    import_multiple: Option<crate::file_dialogs::ImportMultipleDialog>,
    publish_file: Option<crate::file_dialogs::PublishFileDialog>,
    print_preview_open: bool,
    snippets_dialog: Option<crate::productivity_dialogs::SnippetsDialog>,
    script_debug: Option<crate::productivity_dialogs::ScriptDebugDialog>,
    script_unfolded_backup: Option<String>,
    running_queries: Option<crate::productivity_dialogs::RunningQueriesDialog>,
    customize_menus: Option<crate::productivity_dialogs::CustomizeMenusDialog>,
    combine_windows: Option<crate::productivity_dialogs::CombineWindowsDialog>,
    move_to_project: Option<crate::productivity_dialogs::MoveToProjectDialog>,
    help_palette: Option<crate::productivity_dialogs::HelpPaletteDialog>,
    bayesopt_sim: Option<crate::bayesopt_sim::BayesOptSimDialog>,
    bayesopt_launch: Option<crate::bayesopt_platform::BayesOptLaunchDialog>,
    bayesopt_platform: Option<crate::bayesopt_platform::BayesOptPlatformWindow>,
    bo_cand_picker: Option<(crate::files::FilePicker, bool)>,
    find_replace: Option<crate::workspace_tools::FindReplaceDialog>,
    set_title: Option<crate::workspace_tools::SetTitleDialog>,
    starter: Option<crate::workspace_tools::StarterDialog>,
    plot_tools: crate::workspace_tools::PlotToolState,
    report_properties_open: bool,
    show_status_bar: bool,
    show_thumbnail_panel: bool,
    show_toolbar_labels: bool,
    last_copied_tsv: String,
    pending_paste_with_names: bool,
    cell_range: Option<((usize, usize), (usize, usize))>,
    cell_dragging: bool,
    inline_col_rename: Option<(String, String, bool)>,
    last_platform: Option<String>,
    last_roles: BTreeMap<String, Vec<String>>,
    last_launch_request: Option<Value>,
    arrange_selected: HashSet<crate::window_list::Target>,
    excel_import: Option<crate::excel_import::ExcelImport>,
    filter: String,
    recent_pane: crate::recent_files::Pane,
    window_pane: crate::window_list::Pane,
    /// Status bar Home and View Associated Data buttons, as last drawn.
    status_tools: [egui::Rect; 2],
    home_splitter: egui::Rect,
    missing_recent: Option<String>,
    column_filter: String,
    selected_script: Option<String>,
    sample_filter: String,
    samples_open: bool,
    about_open: bool,
    launcher: Option<Launcher>,
    picker: Option<FilePicker>,
    picker_script: bool,
    picker_export: bool,
    picker_augment: bool,
    picker_easy: Option<Value>,
    pan_tables: bool,
    clipboard_focus: Option<egui::Id>,
    edit: Option<EditCell>,
    submitted_edit: Option<EditCell>,
    after_edit: Option<(usize, usize, bool)>,
    grid_scroll_to: Option<usize>,
    focus_grid: bool,
    scripts_fraction: f32,
    pending: VecDeque<Value>,
    active_request: Option<Value>,
    saved_path: Option<String>,
    focus_filter: bool,
    dirty: bool,
    confirm_replace: Option<Value>,
    after_save: Option<Value>,
    allow_exit: bool,
    selected_column: String,
    selected_columns: HashSet<String>,
    header_drag: Option<HeaderDrag>,
    row_anchor: Option<usize>,
    last_row_click: Option<(usize, f64)>,
    column_anchor: Option<usize>,
    column_widths: HashMap<String, f32>,
    column_width_apply: HashMap<String, f32>,
    column_autofit: Option<crate::table_layout::ColumnAutoFit>,
    column_autofit_queue: VecDeque<(String, bool)>,
    cell_color_rgb: [u8; 3],
    selected_cell: Option<(usize, usize)>,
    rename: Option<(String, String)>,
    new_column: Option<(String, bool)>,
    add_rows: Option<usize>,
    column_stats: Value,
    show_stats: bool,
    show_graphs: bool,
    show_table_sidebar: bool,
    header_summary: crate::table_statistics::HeaderSummary,
    row_statistics: Option<crate::row_statistics::RowStatistics>,
    row_menu_dialog: Option<crate::row_menu::RowMenuDialog>,
    formula_editor: Option<crate::formula_editor::FormulaEditor>,
    row_menu_filter: String,
    table_menu_filter: String,
    column_menu_filter: String,
    column_dialog: Option<crate::column_menu::Dialog>,
    grid_scroll_column: Option<String>,
    textures: HashMap<String, Result<egui::TextureHandle, String>>,
    report_seq: u64,
    pending_plot_render: bool,
    requested_plot_renders: HashSet<usize>,
    demo: bool,
}

pub fn configure(ctx: &egui::Context) {
    ctx.options_mut(|options| options.zoom_with_keyboard = false);
    let mut style = (*ctx.style()).clone();
    style.visuals = egui::Visuals::light();
    style.visuals.panel_fill = Color32::from_rgb(247, 247, 247);
    style.visuals.window_fill = Color32::from_rgb(248, 248, 248);
    style.visuals.selection.bg_fill = Color32::from_rgb(199, 221, 240);
    style.visuals.selection.stroke = egui::Stroke::new(1.0_f32, BLUE);
    style.visuals.widgets.inactive.bg_fill = Color32::from_gray(236);
    style.spacing.item_spacing = egui::vec2(6.0, 3.0);
    style.spacing.button_padding = egui::vec2(5.0, 3.0);
    // Drop-down popups: tight margin so the hover row nearly spans the popup.
    style.spacing.menu_margin = egui::Margin::same(3);
    style.visuals.menu_corner_radius = egui::CornerRadius::same(7);
    style
        .text_styles
        .insert(egui::TextStyle::Body, egui::FontId::proportional(13.0));
    style
        .text_styles
        .insert(egui::TextStyle::Button, egui::FontId::proportional(13.0));
    ctx.set_style(style);
    // Load optional system CJK and bold fonts for crisp Chinese text and bold profiler axes.
    let mut fonts = egui::FontDefinitions::default();
    let cjk_candidates = [
        "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
        "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
        "C:/Windows/Fonts/msyh.ttc",
        "/System/Library/Fonts/PingFang.ttc",
    ];
    let mut has_cjk = false;
    for path in cjk_candidates {
        if let Ok(bytes) = std::fs::read(path) {
            fonts
                .font_data
                .insert("cjk".into(), egui::FontData::from_owned(bytes).into());
            for family in [egui::FontFamily::Proportional, egui::FontFamily::Monospace] {
                fonts.families.entry(family).or_default().push("cjk".into());
            }
            has_cjk = true;
            break;
        }
    }
    let bold_latin_candidates = [
        "/usr/share/fonts/noto/NotoSans-Bold.ttf",
        "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
        "C:/Windows/Fonts/segoeuib.ttf",
        "C:/Windows/Fonts/arialbd.ttf",
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
    ];
    let bold_cjk_candidates = [
        "/usr/share/fonts/noto-cjk/NotoSansCJK-Bold.ttc",
        "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc",
        "C:/Windows/Fonts/msyhbd.ttc",
    ];
    let mut bold_chain: Vec<String> = Vec::new();
    for path in bold_latin_candidates {
        if let Ok(bytes) = std::fs::read(path) {
            fonts
                .font_data
                .insert("bold_latin".into(), egui::FontData::from_owned(bytes).into());
            bold_chain.push("bold_latin".into());
            break;
        }
    }
    for path in bold_cjk_candidates {
        if let Ok(bytes) = std::fs::read(path) {
            fonts
                .font_data
                .insert("bold_cjk".into(), egui::FontData::from_owned(bytes).into());
            bold_chain.push("bold_cjk".into());
            break;
        }
    }
    if has_cjk && !bold_chain.iter().any(|n| n == "bold_cjk") {
        bold_chain.push("cjk".into());
    }
    if let Some(prop) = fonts.families.get(&egui::FontFamily::Proportional).cloned() {
        for name in prop {
            if !bold_chain.contains(&name) {
                bold_chain.push(name);
            }
        }
    }
    fonts
        .families
        .insert(egui::FontFamily::Name("bold".into()), bold_chain);
    ctx.set_fonts(fonts);
}

impl Workbench {
    pub fn new(engine: Engine, demo: bool) -> Self {
        let _ = engine.submit(native!({"op":"init"}));
        let (prefs, error) = match Prefs::load() {
            Ok(prefs) => (prefs, String::new()),
            Err(error) => (Prefs::default(), error),
        };
        crate::i18n::set_locale(prefs.locale);
        Self {
            engine,
            // Home lists recent files on its first frame; Julia's reply replaces them.
            snapshot: Snapshot { recent_files: stored_recent_files(), ..Default::default() },
            ready: false,
            starting: true,
            started: std::time::Instant::now(),
            // Startup is not a user request: nothing is disabled while it runs.
            busy: false,
            status: String::new(),
            error,
            output: String::new(),
            tab: Tab::Home,
            data_open: false,
            report_open: false,
            script_open: prefs.start_log,
            design_open: false,
            custom_design: Default::default(),
            easy_doe_open: false,
            easy_doe: Default::default(),
            screening_open: false,
            screening: Default::default(),
            screening_fit_open: false,
            screening_fit: Default::default(),
            augment_open: false,
            augment_design: Default::default(),
            modal_view: Tab::Home,
            focus_view: None,
            window_used: HashMap::new(),
            window_opened: HashMap::new(),
            window_hidden: Default::default(),
            window_minimized: Default::default(),
            window_minimize: HashMap::new(),
            window_focused: HashMap::new(),
            frame_pacer: Default::default(),
            preferences_open: false,
            prefs_dialog: None,
            prefs_path: Prefs::path(),
            prefs_applied: false,
            scripts: Scripts::default(),
            quick_open: None,
            database: None,
            row_filter: None,
            data_filter: None,
            table_filter: None,
            row_editor: None,
            evaluate_design: None,
            compare_designs: None,
            fit_model: None,
            fit_profilers: Default::default(),
            oc_curve: None,
            tables_dialog: None,
            classical_doe: None,
            sample_size: None,
            doc_dialog: None,
            import_multiple: None,
            publish_file: None,
            print_preview_open: false,
            snippets_dialog: None,
            script_debug: None,
            script_unfolded_backup: None,
            running_queries: None,
            customize_menus: None,
            combine_windows: None,
            move_to_project: None,
            help_palette: None,
            bayesopt_sim: None,
            bayesopt_launch: None,
            bayesopt_platform: None,
            bo_cand_picker: None,
            find_replace: None,
            set_title: None,
            starter: None,
            plot_tools: Default::default(),
            report_properties_open: false,
            show_status_bar: true,
            show_thumbnail_panel: false,
            show_toolbar_labels: true,
            last_copied_tsv: String::new(),
            pending_paste_with_names: false,
            cell_range: None,
            cell_dragging: false,
            inline_col_rename: None,
            last_platform: None,
            last_roles: BTreeMap::new(),
            last_launch_request: None,
            arrange_selected: HashSet::new(),
            excel_import: None,
            filter: String::new(),
            recent_pane: Default::default(),
            window_pane: Default::default(),
            status_tools: [egui::Rect::NOTHING; 2],
            home_splitter: egui::Rect::NOTHING,
            missing_recent: None,
            column_filter: String::new(),
            selected_script: None,
            sample_filter: String::new(),
            samples_open: false,
            about_open: false,
            launcher: None,
            picker: None,
            picker_script: false,
            picker_export: false,
            picker_augment: false,
            picker_easy: None,
            pan_tables: false,
            clipboard_focus: None,
            edit: None,
            submitted_edit: None,
            after_edit: None,
            grid_scroll_to: None,
            focus_grid: false,
            scripts_fraction: 0.52,
            pending: VecDeque::new(),
            active_request: None,
            saved_path: None,
            focus_filter: false,
            dirty: false,
            confirm_replace: None,
            after_save: None,
            allow_exit: false,
            selected_column: String::new(),
            selected_columns: HashSet::new(),
            header_drag: None,
            row_anchor: None,
            last_row_click: None,
            column_anchor: None,
            column_widths: HashMap::new(),
            column_width_apply: HashMap::new(),
            column_autofit: None,
            column_autofit_queue: VecDeque::new(),
            cell_color_rgb: [255, 240, 180],
            selected_cell: None,
            rename: None,
            new_column: None,
            add_rows: None,
            column_stats: Value::Null,
            show_stats: prefs.show_column_stats,
            show_graphs: prefs.show_header_graphs,
            show_table_sidebar: true,
            header_summary: crate::table_statistics::HeaderSummary::new(),
            row_statistics: None,
            row_menu_dialog: None,
            formula_editor: None,
            row_menu_filter: String::new(),
            table_menu_filter: String::new(),
            column_menu_filter: String::new(),
            column_dialog: None,
            grid_scroll_column: None,
            textures: HashMap::new(),
            report_seq: 0,
            pending_plot_render: false,
            requested_plot_renders: HashSet::new(),
            demo,
            prefs,
        }
    }

    /// Engine commands can be issued: Julia is running, or is still loading and
    /// will take the queued commands as soon as it is ready.
    fn online(&self) -> bool {
        self.ready || self.starting
    }

    /// Julia has not answered yet; the first successful reply ends this state.
    fn loading(&self) -> bool {
        self.starting && !self.ready
    }

    fn startup_status(&self) -> String {
        let stage = if self.started.elapsed() > Duration::from_secs(8) {
            t("Preparing the calculation engine in the background (the first launch after an update rebuilds its cache and can take about a minute)…",
              "正在后台准备计算引擎（更新后的首次启动需要重建缓存，约需一分钟）…")
        } else {
            t("Starting the calculation engine in the background…", "正在后台启动计算引擎…")
        };
        match self.pending.len() {
            0 => stage.to_owned(),
            count => format!("{stage} {}", crate::i18n::t(
                &format!("{count} queued action(s) will run when it is ready."),
                &format!("已排队 {count} 项操作，就绪后自动执行。"))),
        }
    }

    fn submit(&mut self, request: Value) {
        // Impatient repeated clicks during startup queue one command, not several.
        if self.loading() {
            if self.pending.back() == Some(&request) {
                return;
            }
            // Nothing has run yet, so leaving needs no confirmation or queued work.
            if request["op"] == "app_quit" {
                self.clear_pending();
            }
        }
        if replaces_document(&request) {
            if self.confirm_replace.is_some() || self.after_save.is_some() {
                return;
            }
            self.pending.push_back(request);
            self.send_next();
            return;
        }
        // Finish an in-place edit before an action can change the page, table, or report.
        // The owned edit is restored if Julia rejects it, and dependent actions are cancelled.
        if let Some(edit) = self.edit.take() {
            if request["op"] != "set_cell" {
                self.pending.push_back(edit.request());
            }
            self.submitted_edit = Some(edit);
        }
        self.pending.push_back(request);
        self.send_next();
    }

    fn clear_pending(&mut self) {
        for request in self.pending.drain(..) {
            if request["op"] == "table_summary" { self.header_summary.dirty = true; }
            if let Some(id) = request["script_document"].as_u64() {
                self.scripts.complete(id, String::new(),
                    t("The queued run was cancelled. Run it again when ready.", "排队的运行已取消，可在就绪后重新运行。").into());
            }
            if request["op"].as_str().is_some_and(|op|op.starts_with("row_statistics_")) {
                if let Some(dialog) = &mut self.row_statistics { dialog.fail(t("The pending calculation was cancelled. Retry when ready.","待处理的计算已取消，可在就绪后重试。")); }
            }
            if request["op"] == "data_filter" {
                if let Some(filter) = &mut self.data_filter {
                    filter.fail(&request, t("The pending filter operation was cancelled. Retry when ready.",
                        "待处理的过滤操作已取消，可在就绪后重试。"));
                }
            }
        }
    }

    fn send_next(&mut self) {
        if self.busy || self.confirm_replace.is_some() {
            return;
        }
        if !self.ready && !self.pending.front().is_some_and(|r| r["op"] == "app_quit") {
            return;
        }
        // Coalesce filter edits while an operation is running, then commit the
        // latest choices before a queued Save, analysis, or table replacement.
        if self.ready && self.after_save.is_none() {
            if let Some(request) = self.data_filter.as_mut().and_then(|filter| filter.take_request(false)) {
                self.pending.push_front(request);
            }
        }
        let Some(request) = self.pending.pop_front() else {
            return;
        };
        // Check after earlier mutations finish: their successful replies mark the document dirty.
        if replaces_document(&request)
            && (self.dirty || self.edit.is_some() || self.submitted_edit.is_some())
        {
            self.confirm_replace = Some(request);
            self.clear_pending();
            self.modal_view = self.tab;
            return;
        }
        if request["op"] == "app_quit" {
            self.allow_exit = self.scripts.request_quit();
            return;
        }
        self.active_request = Some(request.clone());
        match self.engine.submit(request) {
            Ok(()) => {
                self.busy = true;
                self.error.clear();
                self.status = t("Working…", "正在计算…").into();
            }
            Err(error) => {
                if let (Some(filter), Some(request)) = (&mut self.data_filter, &self.active_request) {
                    if request["op"] == "data_filter" { filter.fail(request, &error); }
                }
                if self.active_request.as_ref().is_some_and(|r|r["op"].as_str().is_some_and(|op|op.starts_with("row_statistics_"))) {
                    if let Some(dialog) = &mut self.row_statistics { dialog.fail(&error); }
                }
                self.error = error;
                self.ready = false;
                self.clear_pending();
                self.after_save = None;
            }
        }
    }

    fn receive(&mut self, ctx: &egui::Context) {
        while let Ok(event) = self.engine.events.try_recv() {
            self.busy = false;
            if event.op == "init" {
                self.starting = false;
            }
            let restores_custom_dialog = event.op == "custom_design_restore"
                || event.op == "run_table_script"
                    && event.result.as_ref().ok().and_then(|reply| reply.data.as_ref())
                        .is_some_and(|data| data["dialog"] == "custom_design");
            let restores_classical_dialog = event.op == "run_table_script"
                && event.result.as_ref().ok().and_then(|reply| reply.data.as_ref())
                    .is_some_and(|data| data["dialog"] == "classical_doe");
            let restores_bo_dialog = matches!(event.op.as_str(), "run_table_script" | "run_script")
                && event.result.as_ref().ok().and_then(|reply| reply.data.as_ref())
                    .is_some_and(|data| data["dialog"] == "bayesopt_platform");
            let restores_dialog = restores_custom_dialog || restores_classical_dialog || restores_bo_dialog;
            // Scripts may mutate the table before a later statement raises an error.
            if matches!(
                event.op.as_str(),
                "run_script" | "run_table_script" | "run_julia_script"
            ) && self.snapshot.loaded && !restores_dialog
            {
                self.dirty = true;
            }
            let completed = self.active_request.take();
            if event.op == "table_summary" {
                let current = self.summary_query();
                match event.result {
                    Ok(reply) if reply.ok => {
                        if let (Some(request), Some(data)) = (completed.as_ref(), reply.data) {
                            self.header_summary.receive(request, &current, data);
                        }
                    }
                    Ok(reply) => { self.header_summary.error = reply.error; self.header_summary.data = Value::Null; }
                    Err(error) => { self.header_summary.error = error; self.header_summary.data = Value::Null; }
                }
                self.status = t("Ready", "就绪").into();
                continue;
            }
            if event.op == "render_report_plots" {
                self.pending_plot_render = false;
                let stale = completed
                    .as_ref()
                    .and_then(|req| req["report_seq"].as_u64())
                    .is_some_and(|seq| seq != self.report_seq);
                if !stale {
                    if let Ok(reply) = event.result {
                        if reply.ok {
                            if let Some(paths) = reply
                                .data
                                .as_ref()
                                .and_then(|d| d["plot_paths"].as_array())
                                .map(|arr| {
                                    arr.iter()
                                        .map(|v| v.as_str().unwrap_or("").to_owned())
                                        .collect::<Vec<_>>()
                                })
                            {
                                if paths.len() == self.snapshot.plot_paths.len() {
                                    self.snapshot.plot_paths = paths;
                                }
                            }
                        }
                    }
                }
                self.status = t("Ready", "就绪").into();
                continue;
            }
            if matches!(event.op.as_str(), "refresh" | "set_cell" | "new_column" | "ensure_columns" | "ensure_rows"
                | "delete_rows" | "add_rows" | "rename_column" | "delete_columns" | "cycle_modeling_type"
                | "run_script" | "run_table_script" | "run_julia_script" | "sort_rows" | "row_statistics_apply")
                || self.header_summary.track_selection && matches!(event.op.as_str(), "row_state" | "rows_action" | "select_row_range" | "row_filter_apply")
                || !self.header_summary.include_excluded && matches!(event.op.as_str(), "row_state" | "rows_action" | "row_filter_apply")
                || event.op == "row_editor" && completed.as_ref().is_some_and(|r| r["action"] != "read")
                || event.op == "data_filter" && completed.as_ref().is_some_and(|r| r["action"] != "read")
            { self.header_summary.dirty = true; }
            if event.op == "data_filter" {
                let generation = self.snapshot.table_generation;
                let stale = completed.as_ref().is_none_or(|request| request["table_generation"].as_u64() != Some(generation))
                    || event.result.as_ref().ok().is_some_and(|reply| {
                        reply.snapshot.as_ref().is_some_and(|snapshot| snapshot.table_generation != generation)
                            || reply.data.as_ref().is_some_and(|data| data["table_generation"].as_u64() != Some(generation))
                    });
                if stale {
                    if let (Some(filter), Some(request)) = (&mut self.data_filter, completed.as_ref()) {
                        filter.fail(request, t("The table changed. Reopen Data Filter.", "数据表已更换，请重新打开数据过滤器。"));
                    }
                    continue;
                }
            }
            match event.result {
                Err(error) => {
                    if event.op.starts_with("fit_model_") { if let Some(dialog) = &mut self.fit_model { dialog.fail(&error); } }
                    if event.op == "oc_curve" { if let Some(dialog) = &mut self.oc_curve { dialog.fail(&error); } }
                    if event.op.starts_with("table_op_") { if let Some(dialog) = &mut self.tables_dialog { dialog.fail(&error); } }
                    if event.op.starts_with("classical_doe_") { if let Some(dialog) = &mut self.classical_doe { dialog.fail(&error); } }
                    if event.op == "sample_size_explorer" { if let Some(dialog) = &mut self.sample_size { dialog.fail(&error); } }
                    if event.op.starts_with("doc_") || event.op.starts_with("db_conn_") { if let Some(dialog) = &mut self.doc_dialog { dialog.fail(&error); } }
                    if event.op.starts_with("formula_") {if let Some(editor)=&mut self.formula_editor {editor.fail(&error);}}
                    if event.op=="column_menu" {if let Some(dialog)=&mut self.column_dialog {dialog.pending=false;dialog.error=error.clone();}}
                    if event.op.starts_with("row_statistics_") { if let Some(dialog) = &mut self.row_statistics { dialog.fail(&error); } }
                    if event.op == "column_width_values" { self.column_autofit = None; }
                    if event.op.starts_with("excel_import_") {
                        if let Some(dialog) = &mut self.excel_import { dialog.receive_request_error(completed.as_ref(), &error); }
                    }
                    if let Some(id) = completed
                        .as_ref()
                        .and_then(|r| r["script_document"].as_u64())
                    {
                        self.scripts.complete(id, String::new(), error.clone());
                    }
                    if event.op == "row_editor" { if let Some(editor) = &mut self.row_editor { editor.fail(&error); } }
                    if event.op == "data_filter" {
                        if let (Some(filter), Some(request)) = (&mut self.data_filter, completed.as_ref()) { filter.fail(request, &error); }
                    }
                    if event.op.starts_with("table_filter") { if let Some(view) = &mut self.table_filter { view.error=error.clone(); } }
                    self.error = error;
                    if event.op == "init" {
                        self.ready = false;
                    }
                    self.clear_pending();
                    self.after_save = None;
                    if event.op == "set_cell" {
                        self.restore_cell_edit();
                    }
                }
                Ok(reply) => {
                    let column_menu_changed = event.op == "column_menu" && reply.ok
                        && reply.data.as_ref().is_some_and(|data| data["changed"] == true);
                    let row_filter_changed = event.op == "row_filter_apply"
                        && reply.ok && reply.data.as_ref().is_some_and(|d| d["changed_count"].as_u64().unwrap_or(0) > 0);
                    let row_filter_model_changed = row_filter_changed
                        && completed.as_ref().is_some_and(|r| r["action"] != "select");
                    let data_filter_changed = event.op == "data_filter" && reply.ok
                        && reply.data.as_ref().is_some_and(|data| data["changed_count"].as_u64().unwrap_or(0) > 0);
                    let data_filter_metadata_changed = event.op == "data_filter" && reply.ok
                        && reply.data.as_ref().is_some_and(|data| data["metadata_changed"] == true);
                    let data_filter_model_changed = event.op == "data_filter" && reply.ok
                        && reply.data.as_ref().is_some_and(|data| data["model_changed"] == true);
                    let changed_table = reply
                        .snapshot
                        .as_ref()
                        .is_some_and(|s| s.table_generation != self.snapshot.table_generation);
                    if changed_table {
                        self.header_summary.data = Value::Null;
                        self.header_summary.dirty = true;
                        self.row_statistics = None;
                        self.row_menu_dialog = None;
                        self.formula_editor = None;
                        self.column_dialog = None;
                        self.saved_path = None;
                        self.row_filter = None;
                        self.data_filter = None;
                        self.table_filter = None;
                        self.row_editor = None;
                        self.evaluate_design = None;
                        self.fit_model = None;
                        self.excel_import = None;
                        self.column_widths.clear();
                        self.column_width_apply.clear();
                        self.column_autofit = None;
                        self.selected_column.clear();
                        self.selected_columns.clear();
                        self.header_drag = None;
                        self.row_anchor = None;
                        self.column_anchor = None;
                        self.selected_cell = None;
                        self.column_stats = Value::Null;
                        self.edit = None;
                        self.after_edit = None;
                        self.pending.retain(|request| request["op"] != "data_filter");
                    }
                    if let Some(id) = completed
                        .as_ref()
                        .and_then(|r| r["script_document"].as_u64())
                    {
                        let output = reply
                            .data
                            .as_ref()
                            .and_then(|d| d["output"].as_str())
                            .map(str::to_owned)
                            .unwrap_or_else(|| reply.message.clone());
                        let result = reply
                            .data
                            .as_ref()
                            .and_then(|d| d["result"].as_str())
                            .unwrap_or("");
                        self.scripts.complete(
                            id,
                            format!(
                                "{output}{}{}",
                                if !output.is_empty() && !result.is_empty() {
                                    "\n"
                                } else {
                                    ""
                                },
                                result
                            ),
                            if reply.ok {
                                String::new()
                            } else {
                                reply.error.clone()
                            },
                        );
                    }
                    if reply.ok {
                        self.ready = true;
                        if event.op == "row_statistics_apply" { self.dirty = true; self.row_statistics = None; self.column_stats = Value::Null; }
                        if matches!(event.op.as_str(), "new" | "sample" | "close") {
                            self.saved_path = None;
                        }
                        if matches!(event.op.as_str(), "open" | "save" | "revert" | "augment_design_open") {
                            if let Some(path) = completed.as_ref().and_then(|r| r["path"].as_str())
                            {
                                let mut path = PathBuf::from(path);
                                if event.op == "save" && path.extension().is_none() {
                                    path.set_extension("qf");
                                }
                                self.saved_path = if event.op == "save"
                                    || path.extension().is_some_and(|e| e == "qf")
                                {
                                    Some(path.to_string_lossy().into_owned())
                                } else {
                                    None
                                };
                            }
                        }
                        if row_filter_changed { self.dirty = true; }
                        if data_filter_changed || data_filter_metadata_changed { self.dirty = true; }
                        if data_filter_model_changed { self.column_stats = Value::Null; }
                        if event.op == "excel_import_run" { self.dirty = true; self.saved_path = None; }
                        if matches!(event.op.as_str(), "evaluate_design_run" | "fit_model_run" | "fit_model_save") && reply.data.as_ref().is_some_and(|d| d["setup_saved"] == true) {
                            self.dirty = true;
                        }
                        if matches!(
                            event.op.as_str(),
                            "set_cell"
                                | "paste_cells"
                                | "rename_table"
                                | "save_report_script"
                                | "new_column"
                                | "ensure_columns"
                                | "ensure_rows"
                                | "select_row_range"
                                | "delete_rows"
                                | "add_rows"
                                | "rename_column"
                                | "sort_rows"
                                | "delete_columns"
                                | "cycle_modeling_type"
                                | "row_state"
                                | "rows_action"
                                | "run_script"
                                | "run_table_script"
                        ) && !restores_dialog {
                            self.dirty = true;
                        }
                        if matches!(
                            event.op.as_str(),
                            "new"
                                | "open"
                                | "sample"
                                | "save"
                                | "close"
                                | "revert"
                                | "database_open"
                                | "augment_design_open"
                        ) {
                            self.dirty = false;
                        }
                        self.status = if reply.message.is_empty() {
                            "Ready".into()
                        } else {
                            reply.message.lines().next().unwrap_or("Ready").into()
                        };
                        if matches!(
                            event.op.as_str(),
                            "launch" | "run_script" | "run_table_script"
                        ) && !restores_dialog {
                            self.output = reply.message.clone();
                        }
                        if let Some(data) = reply.data {
                            if event.op=="column_menu" {
                                if let Some(dialog)=&mut self.column_dialog {dialog.receive(&data);}
                                if data["changed"]==true {
                                    self.dirty=true;self.header_summary.dirty=true;self.column_stats=Value::Null;
                                    self.header_drag=None;self.column_anchor=None;
                                    if let Some(name)=data["created"].as_array().and_then(|v|v.first()).and_then(Value::as_str) {
                                        self.selected_columns=HashSet::from([name.to_owned()]);self.selected_column=name.to_owned();
                                    } else {let name=self.selected_column.clone();self.focus_column(&name);}
                                }
                            }
                            if event.op.starts_with("formula_") {
                                if let Some(editor)=&mut self.formula_editor {
                                    let close=if event.op=="formula_source" {editor.receive_source(&data);false} else {editor.receive(&data)};
                                    if close {self.formula_editor=None;}
                                }
                                if event.op=="formula_apply" {self.dirty=true;self.header_summary.dirty=true;self.column_stats=Value::Null;}
                            }
                            if event.op=="row_menu" || event.op=="table_options" {
                                if data["persistent_changed"]==true || event.op=="table_options" && data["changed"]==true {self.dirty=true;}
                                if data["changed"]==true {self.header_summary.dirty=true;}
                                if data["model_changed"]==true {self.screening_fit.invalidate();self.column_stats=Value::Null;}
                                if let Some(row)=data["focus_row"].as_u64() {self.select_cell(row as usize,self.selected_cell.map_or(0,|(_,c)|c));}
                                if let Some(script)=data["script"].as_str() {ctx.copy_text(script.to_owned());}
                            }

                            if event.op == "row_statistics_preview" {
                                if let Some(dialog) = &mut self.row_statistics {
                                    if data["table_generation"].as_u64() == Some(dialog.generation) {
                                        dialog.pending = false; dialog.error.clear(); dialog.preview = data;
                                    }
                                }
                            } else if event.op == "data_filter" {
                                if let (Some(filter), Some(request)) = (&mut self.data_filter, completed.as_ref()) {
                                    if filter.receive(request, &data) { self.data_filter = None; }
                                }
                            } else if event.op.starts_with("table_filter") {
                                if let Some(view) = &mut self.table_filter { view.receive(&data); }
                                if event.op == "table_filter_save" { self.dirty = true; }
                            } else if event.op == "row_editor" {
                                if data["changed"] == true { self.dirty=true; self.screening_fit.invalidate(); self.column_stats=Value::Null; }
                                if let Some(editor) = &mut self.row_editor { editor.receive(&data); }
                                if let Some(row) = data["row"].as_u64() { self.select_cell(row as usize,self.selected_cell.map_or(0,|(_,c)|c)); }
                                if self.row_editor.as_ref().is_some_and(|editor| editor.closing) { self.row_editor=None; }
                            } else if event.op == "column_width_values" {
                                if let Some(mut fit) = self.column_autofit.take() {
                                    if fit.generation == self.snapshot.table_generation
                                        && self.snapshot.columns.iter().any(|c| c.name == fit.column) {
                                        match fit.receive(ctx, &data) {
                                            Ok(true) => {
                                                self.column_width_apply.insert(fit.column, fit.width);
                                                if let Some((next_col, next_num)) = self.column_autofit_queue.pop_front() {
                                                    let next_fit = crate::table_layout::ColumnAutoFit::new(
                                                        ctx, next_col, self.snapshot.table_generation, next_num);
                                                    self.pending.push_front(next_fit.request());
                                                    self.column_autofit = Some(next_fit);
                                                }
                                                ctx.request_repaint();
                                            }
                                            Ok(false) => { self.pending.push_front(fit.request()); self.column_autofit = Some(fit); }
                                            Err(error) => { self.error = error.into(); self.column_autofit_queue.clear(); }
                                        }
                                    }
                                }
                            } else if event.op == "excel_import_source" {
                                if let Some(dialog) = &mut self.excel_import { dialog.receive_source(&data); }
                            } else if event.op == "excel_import_preview" {
                                if let Some(dialog) = &mut self.excel_import { dialog.receive_preview(&data); }
                            } else if event.op == "excel_import_run" {
                                self.excel_import = None;
                            } else if event.op == "fit_model_source" {
                                if let Some(dialog) = &mut self.fit_model { dialog.receive_source(&data); }
                            } else if matches!(event.op.as_str(), "fit_model_run" | "fit_model_save") {
                                if event.op == "fit_model_run" {
                                    self.fit_profilers.reset_for_new_report(self.snapshot.table_generation);
                                }
                                if self.fit_model.as_mut().is_some_and(|dialog| dialog.completed(event.op == "fit_model_run")) { self.fit_model = None; }
                            } else if event.op == "oc_curve" {
                                if self.oc_curve.as_mut().is_some_and(|dialog| dialog.completed()) { self.oc_curve = None; }
                            } else if event.op == "table_op_inspect" {
                                if let Some(dialog) = &mut self.tables_dialog { dialog.receive_inspect(&data); }
                            } else if event.op == "table_op_run" {
                                if data["preview"] == true {
                                    if let Some(dialog) = &mut self.tables_dialog {
                                        dialog.receive_preview(&data);
                                    }
                                } else {
                                    self.tables_dialog = None;
                                    if data["created_table"] == true {
                                        self.saved_path = None;
                                        self.dirty = true;
                                    }
                                    self.show_view(Tab::Data);
                                }
                            } else if event.op == "classical_doe_choices" {
                                if let Some(dialog) = &mut self.classical_doe { dialog.receive_choices(&data); }
                            } else if event.op == "classical_doe_preview" {
                                if let Some(dialog) = &mut self.classical_doe { dialog.receive_preview(&data); }
                            } else if event.op == "classical_doe_table" {
                                self.classical_doe = None;
                                self.saved_path = None;
                                self.dirty = true;
                                self.show_view(Tab::Data);
                            } else if event.op == "sample_size_explorer" {
                                if let Some(dialog) = &mut self.sample_size { dialog.receive(&data); }
                                if data["report_opened"] == true && self.snapshot.report.ok {
                                    self.show_view(Tab::Report);
                                }
                            } else if event.op == "import_multiple_scan" {
                                if let Some(d) = &mut self.import_multiple { d.receive_scan(&data); }
                            } else if event.op == "import_multiple_run" {
                                self.saved_path = None;
                                self.dirty = true;
                                self.show_view(Tab::Data);
                            } else if event.op == "publish_to_file" {
                                if let Some(d) = &mut self.publish_file {
                                    d.status = format!("Published {} ({} plot(s)).", data["path"].as_str().unwrap_or(""), data["plots"].as_u64().unwrap_or(0));
                                }
                            } else if event.op == "custom_design_covariates" {
                                self.custom_design.receive_covariates(&data);
                            } else if event.op == "query_history" {
                                if let Some(d) = &mut self.running_queries { d.receive(&data); }
                            } else if event.op == "debug_script_step" {
                                if let Some(d) = &mut self.script_debug { d.receive(&data); }
                            } else if event.op == "combine_windows" {
                                if let Some(d) = &mut self.combine_windows { d.receive(&data); }
                            } else if event.op == "move_to_project" {
                                if let Some(d) = &mut self.move_to_project { d.receive(&data); }
                            } else if event.op == "scripting_index" {
                                if let Some(d) = &mut self.help_palette { d.receive_index(&data); }
                            } else if event.op == "sample_folder_info" {
                                if let Some(d) = &mut self.help_palette { d.receive_samples(&data); }
                            } else if event.op == "fit_model_profile" || event.op == "fit_model_optimize" {
                                self.fit_profilers.receive(&data);
                            } else if event.op == "fit_model_compare_opt" {
                                self.fit_profilers.receive_comparison(&data);
                            } else if event.op == "fit_model_validation" {
                                self.fit_profilers.receive_validation(&data);
                            } else if event.op == "fit_model_stepwise_to_sls" {
                                self.fit_profilers.reset_for_new_report(self.snapshot.table_generation);
                                self.status = t(
                                    "Generated Standard Least Squares report from Stepwise selection.",
                                    "已根据逐步回归结果生成标准最小二乘法报告。",
                                )
                                .into();
                            } else if event.op == "fit_model_save_column" {
                                let n = data["count"].as_u64().unwrap_or(0);
                                self.dirty = true;
                                self.status = format!("Saved {n} model column(s) to data table.");
                            } else if event.op == "fit_model_delete" || event.op == "fit_model_edit_effects" {
                                self.fit_profilers.reset_for_new_report(self.snapshot.table_generation);
                            } else if data["dialog"] == "bayesopt_platform" && !data["bo"].is_null() {
                                self.bayesopt_launch = None;
                                self.bayesopt_platform = Some(
                                    crate::bayesopt_platform::BayesOptPlatformWindow::from_payload(data["bo"].clone()),
                                );
                            } else if event.op.starts_with("bo_") {
                                if !data["bo"].is_null() {
                                    if let Some(win) = &mut self.bayesopt_platform {
                                        win.update_bo(data["bo"].clone());
                                        win.status = self.status.clone();
                                    } else {
                                        self.bayesopt_platform = Some(
                                            crate::bayesopt_platform::BayesOptPlatformWindow::from_payload(data["bo"].clone()),
                                        );
                                    }
                                }
                                if event.op == "bo_profile_update" && !data["profiler"].is_null() {
                                    if let Some(win) = &mut self.bayesopt_platform {
                                        win.update_profiler(data["profiler"].clone());
                                    }
                                } else if event.op == "bo_customizer_profile" && !data["customizer_profiler"].is_null() {
                                    if let Some(win) = &mut self.bayesopt_platform {
                                        win.update_customizer_profiler(data["customizer_profiler"].clone());
                                    }
                                } else if event.op == "bo_save_formulas" {
                                    self.dirty = true;
                                    let n = data["count"].as_u64().unwrap_or(0);
                                    let msg = format!("Saved {n} Gaussian Process prediction/variance column(s) to data table.");
                                    if let Some(win) = &mut self.bayesopt_platform {
                                        win.status = msg.clone();
                                        win.error.clear();
                                    }
                                    self.status = msg;
                                } else if event.op == "bo_export_candidates" && data["created_table"] == true {
                                    self.saved_path = None;
                                    self.dirty = true;
                                    self.show_view(Tab::Data);
                                }
                                if event.op == "bo_export_batch" {
                                    self.dirty = true;
                                    let added = data["added_rows"].as_u64().unwrap_or(0);
                                    let total = data["total_rows"].as_u64().unwrap_or(0);
                                    let msg = format!("Exported {added} batch run(s) (table now has {total} rows).");
                                    if let Some(win) = &mut self.bayesopt_platform {
                                        win.status = msg.clone();
                                        win.error.clear();
                                    }
                                    self.status = msg;
                                    if data["location"] == "new_table" {
                                        self.saved_path = None;
                                        self.show_view(Tab::Data);
                                    }
                                } else if event.op == "bo_generate_constrained" && data["created_table"] == true {
                                    self.saved_path = None;
                                    self.dirty = true;
                                    self.show_view(Tab::Data);
                                } else if event.op == "bo_save_script" {
                                    self.dirty = true;
                                    if let Some(win) = &mut self.bayesopt_platform {
                                        win.status = t("Saved startup script to data table.", "已保存启动脚本到数据表。").into();
                                        win.error.clear();
                                    }
                                }
                            } else if event.op.starts_with("bayesopt_sim_") {
                                if event.op == "bayesopt_sim_example" || event.op == "bayesopt_sim_reset" {
                                    self.saved_path = None;
                                    self.dirty = true;
                                    self.show_view(Tab::Data);
                                }
                                if let Some(d) = &mut self.bayesopt_sim {
                                    if event.op == "bayesopt_sim_example" || event.op == "bayesopt_sim_reset" {
                                        d.sync_from_snapshot(&self.snapshot);
                                    }
                                    d.status = self.status.clone();
                                    d.error.clear();
                                }
                                if data["report_opened"] == true && self.snapshot.report.ok {
                                    self.show_view(Tab::Report);
                                }
                            } else if event.op.starts_with("doc_") || event.op.starts_with("db_conn_") {
                                if let Some(dialog) = &mut self.doc_dialog { dialog.receive(&event.op, &data); }
                                if event.op == "db_conn_open" || data["opened_table"].as_str().is_some() {
                                    self.saved_path = None;
                                    self.dirty = true;
                                    self.show_view(Tab::Data);
                                }
                            } else if event.op == "find_cell" {
                                if data["found"] == true {
                                    let r = data["row"].as_u64().unwrap_or(1) as usize;
                                    let c = data["col"].as_u64().unwrap_or(0) as usize;
                                    let n = data["matches"].as_u64().unwrap_or(1);
                                    self.select_cell(r, c);
                                    let msg = format!("Found at Row {r}, Col {} ({n} match(es)).", data["column"].as_str().unwrap_or(""));
                                    if let Some(d) = &mut self.find_replace { d.status = msg.clone(); }
                                    self.status = msg;
                                } else {
                                    let msg = t("No matches found.", "未找到匹配项。").to_owned();
                                    if let Some(d) = &mut self.find_replace { d.status = msg.clone(); }
                                    self.status = msg;
                                }
                            } else if event.op == "replace_cells" {
                                let rep = data["replaced"].as_u64().unwrap_or(0);
                                if rep > 0 { self.dirty = true; }
                                let msg = format!("Replaced {rep} cell(s).");
                                if let Some(d) = &mut self.find_replace { d.status = msg.clone(); }
                                self.status = msg;
                            } else if event.op == "evaluate_design_source" {
                                if let Some(dialog) = &mut self.evaluate_design { dialog.receive_source(&data); }
                            } else if event.op == "evaluate_design_run" {
                                self.evaluate_design = None;
                            } else if matches!(event.op.as_str(), "row_filter_preview" | "row_filter_apply") {
                                if let (Some(dialog), Some(request)) = (&mut self.row_filter, completed.as_ref()) {
                                    dialog.receive(request, data);
                                }
                            } else if restores_classical_dialog {
                                if let Some(dlg) = crate::classical_doe::ClassicalDoeDialog::from_spec(&data["spec"]) {
                                    self.classical_doe = Some(dlg);
                                } else {
                                    self.error = t(
                                        "The saved DOE Dialog settings could not be restored.",
                                        "无法恢复保存的实验设计对话框设置。",
                                    ).into();
                                }
                            } else if restores_custom_dialog {
                                if self.custom_design.restore(&data) {
                                    self.show_view(Tab::Design);
                                } else {
                                    self.error = t("The saved Custom Design settings could not be restored.",
                                        "无法恢复保存的定制设计设置。").into();
                                }
                            } else if matches!(
                                event.op.as_str(),
                                "custom_design_spec"
                                    | "custom_design_preview"
                                    | "custom_design_explore"
                                    | "custom_design_evaluate"
                            ) {
                                self.custom_design.receive(&event.op, data);
                            } else if matches!(event.op.as_str(), "dsd_fit_source" | "dsd_fit") {
                                self.screening_fit.receive(&event.op, data);
                            } else if event.op.starts_with("dsd_") {
                                self.screening.receive(&event.op, data);
                            } else if event.op.starts_with("augment_design_") {
                                self.augment_design.receive(&event.op, data);
                            } else if event.op.starts_with("easy_doe_") {
                                self.easy_doe.receive(&event.op, data);
                            } else if event.op == "database_tables" {
                                if let Some(db) = self.database.as_mut().filter(|db| {
                                    completed.as_ref().and_then(|r| r["path"].as_str())
                                        == Some(db.path.as_str())
                                }) {
                                    db.tables = data["tables"]
                                        .as_array()
                                        .into_iter()
                                        .flatten()
                                        .filter_map(|s| s.as_str().map(str::to_owned))
                                        .collect();
                                    db.selected = db.tables.first().cloned().unwrap_or_default();
                                }
                            } else if event.op == "delete_rows" {
                                if let Some((row, ci)) = self.selected_cell {
                                    let removed_before = data["deleted_rows"]
                                        .as_array()
                                        .into_iter()
                                        .flatten()
                                        .filter(|value| {
                                            value.as_u64().is_some_and(|r| r < row as u64)
                                        })
                                        .count();
                                    let total = reply.snapshot.as_ref().map_or(0, |s| s.page.total);
                                    self.select_cell(
                                        row.saturating_sub(removed_before).min(total.max(1)),
                                        ci,
                                    );
                                }
                                self.after_edit = None;
                                self.focus_grid = true;
                            } else if event.op == "column_stats" {
                                self.column_stats = data;
                            }
                        }
                        if matches!(
                            event.op.as_str(),
                            "row_state" | "select_row_range" | "select_summary_bar" | "row_filter_apply" | "rows_action"
                        ) {
                            self.header_summary.dirty = true;
                        }
                        if event.op == "color_cells" {
                            self.dirty = true;
                        }
                        if event.op == "set_cell" {
                            self.submitted_edit = None;
                        }
                        if matches!(
                            event.op.as_str(),
                            "set_cell"
                                | "new_column"
                                | "ensure_columns"
                                | "ensure_rows"
                                | "delete_rows"
                                | "add_rows"
                                | "rename_column"
                                | "delete_columns"
                                | "cycle_modeling_type"
                                | "run_script"
                        ) {
                            self.column_stats = Value::Null;
                        }
                    } else {
                        self.error = reply.error;
                        if event.op.starts_with("fit_model_") { if let Some(dialog) = &mut self.fit_model { dialog.fail(&self.error); } }
                        if matches!(
                            event.op.as_str(),
                            "fit_model_profile" | "fit_model_optimize" | "fit_model_compare_opt" | "fit_model_validation"
                        ) {
                            self.fit_profilers.pending = false;
                            self.fit_profilers.error = self.error.clone();
                        }
                        if event.op == "oc_curve" { if let Some(dialog) = &mut self.oc_curve { dialog.fail(&self.error); } }
                        if event.op.starts_with("table_op_") { if let Some(dialog) = &mut self.tables_dialog { dialog.fail(&self.error); } }
                        if event.op.starts_with("classical_doe_") { if let Some(dialog) = &mut self.classical_doe { dialog.fail(&self.error); } }
                        if event.op == "sample_size_explorer" { if let Some(dialog) = &mut self.sample_size { dialog.fail(&self.error); } }
                        if event.op.starts_with("doc_") || event.op.starts_with("db_conn_") { if let Some(dialog) = &mut self.doc_dialog { dialog.fail(&self.error); } }
                        if event.op == "column_menu" {
                            if let Some(dialog) = &mut self.column_dialog {
                                dialog.pending = false;
                                dialog.error = self.error.clone();
                            }
                        }
                        if event.op.starts_with("row_statistics_") { if let Some(dialog) = &mut self.row_statistics { dialog.fail(&self.error); } }
                        if event.op == "row_editor" { if let Some(editor) = &mut self.row_editor { editor.fail(&self.error); } }
                        if event.op == "data_filter" {
                            if let (Some(filter), Some(request)) = (&mut self.data_filter, completed.as_ref()) { filter.fail(request, &self.error); }
                        }
                        if event.op.starts_with("table_filter") { if let Some(view) = &mut self.table_filter { view.error=self.error.clone(); } }
                        if event.op == "column_width_values" { self.column_autofit = None; }
                        if event.op.starts_with("excel_import_") {
                            if let Some(dialog) = &mut self.excel_import { dialog.receive_request_error(completed.as_ref(), &self.error); }
                        }
                        if event.op.starts_with("easy_doe_") {
                            self.easy_doe.receive_failure(&event.op);
                        }
                        if event.op.starts_with("bo_") {
                            if let Some(win) = &mut self.bayesopt_platform {
                                win.error = self.error.clone();
                            }
                        }
                        self.clear_pending();
                        self.after_save = None;
                        if event.op == "set_cell" {
                            self.restore_cell_edit();
                        }
                    }
                    if let Some(snapshot) = reply.snapshot {
                        let report_replaced = (matches!(
                            event.op.as_str(),
                            "run_script"
                                | "run_table_script"
                                | "run_julia_script"
                                | "fit_model_run"
                                | "fit_model_delete"
                                | "fit_model_stepwise_to_sls"
                                | "launch"
                                | "open"
                                | "sample"
                                | "new"
                                | "close"
                                | "revert"
                        ) && !restores_dialog
                            && !snapshot.data_filter_open)
                            || self.snapshot.report.nodes.len() != snapshot.report.nodes.len()
                            || self.snapshot.report.title != snapshot.report.title;
                        if report_replaced {
                            self.report_seq = self.report_seq.wrapping_add(1);
                            self.pending_plot_render = false;
                            self.requested_plot_renders.clear();
                        }
                        if self.snapshot.plot_paths != snapshot.plot_paths {
                            let keep: HashSet<&str> = snapshot
                                .plot_paths
                                .iter()
                                .filter(|p| !p.is_empty())
                                .map(String::as_str)
                                .collect();
                            self.textures.retain(|k, _| keep.contains(k.as_str()));
                        }
                        if changed_table {
                            self.screening_fit.clear_source();
                        } else if reply.ok && (event.op != "column_menu" || column_menu_changed) && !restores_custom_dialog && (!event.op.starts_with("row_filter_") || row_filter_model_changed) && (event.op != "data_filter" || data_filter_model_changed) && !event.op.starts_with("fit_model_") && !event.op.starts_with("evaluate_design_") && !event.op.starts_with("excel_import_") && !matches!(event.op.as_str(), "dsd_fit_source" | "dsd_fit" | "dsd_spec" | "dsd_preview" | "refresh" | "page" | "column_stats" | "row_statistics_preview" | "column_width_values" | "table_filter" | "table_filter_save" | "row_editor" | "save") {
                            self.screening_fit.invalidate();
                        }
                        self.snapshot = snapshot;
                        if self.snapshot.data_filter_open && self.snapshot.loaded {
                            // A table script applied a saved filter: show its window with those settings.
                            self.data_filter = Some(crate::data_filter::DataFilter::new(&self.snapshot));
                        }
                        if reply.ok && matches!(event.op.as_str(),"column_menu"|"formula_apply"|"table_options") {
                            if let Some(request)=&completed {
                                if request["action"]=="rename" {
                                    for mapping in request["mappings"].as_array().into_iter().flatten() {
                                        if mapping["from"]==self.selected_column.as_str() {self.selected_column=mapping["to"].as_str().unwrap_or("").to_owned();break;}
                                    }
                                }
                                if event.op == "column_menu" && request["action"] == "attributes"
                                    && request["columns"][0] == self.selected_column.as_str()
                                {
                                    if let Some(name) = request["name"].as_str() {
                                        self.selected_column = name.to_owned();
                                    }
                                }
                                if event.op=="formula_apply" {self.selected_column=request["name"].as_str().unwrap_or("").to_owned();}
                            }
                            if !self.snapshot.columns.iter().any(|c|c.name==self.selected_column) {
                                self.selected_column=self.snapshot.columns.first().map(|c|c.name.clone()).unwrap_or_default();
                            }
                            let name=self.selected_column.clone();self.focus_column(&name);
                        }
                        if (event.op != "data_filter" || data_filter_changed) && !matches!(event.op.as_str(), "column_stats" | "row_statistics_preview" | "column_width_values" | "table_filter" | "table_filter_save" | "page" | "save" | "export") {
                            if let Some(view) = &mut self.table_filter {
                                view.terms.retain(|term| self.snapshot.columns.iter().any(|col|col.name==term.column));
                                view.refresh=true;
                            }
                        }
                        if event.op != "data_filter" && !matches!(event.op.as_str(), "column_stats" | "row_statistics_preview" | "column_width_values" | "table_filter" | "table_filter_save" | "page" | "save" | "export") {
                            if let Some(filter) = &mut self.data_filter { filter.table_changed(&self.snapshot); }
                        }
                        self.selected_columns
                            .retain(|name| self.snapshot.columns.iter().any(|c| &c.name == name));
                        ctx.send_viewport_cmd_to(
                            egui::ViewportId::ROOT,
                            egui::ViewportCommand::Title(t("QingFeng Home", "QingFeng 主窗口").into()),
                        );
                    }
                    if matches!(
                        event.op.as_str(),
                        "run_script" | "run_table_script" | "run_julia_script"
                    ) && !restores_dialog {
                        // A script can create/replace a table, even before returning an error.
                        self.screening_fit.invalidate();
                        self.dirty = self.snapshot.loaded;
                        self.column_stats = Value::Null;
                        if changed_table && self.snapshot.loaded {
                            self.show_view(Tab::Data);
                        }
                    }
                    if reply.ok {
                        if event.op == "ensure_columns" {
                            if let Some(request) = &completed {
                                if let (Some(row), Some(count)) =
                                    (request["entry_row"].as_u64(), request["count"].as_u64())
                                {
                                    if count > 0 && count as usize <= self.snapshot.columns.len() {
                                        self.select_cell(row as usize, count as usize - 1);
                                        self.focus_grid = true;
                                        if request["grow_rows"] == true
                                            && row as usize > self.snapshot.page.total
                                        {
                                            self.submit(native!({"op":"ensure_rows", "count":row, "entry_column":count - 1}));
                                        }
                                    }
                                }
                            }
                        }
                        if event.op == "ensure_rows" {
                            if let Some(request) = &completed {
                                if let (Some(row), Some(ci)) =
                                    (request["count"].as_u64(), request["entry_column"].as_u64())
                                {
                                    self.select_cell(row as usize, ci as usize);
                                    self.focus_grid = true;
                                    if request["start_edit"] == true {
                                        self.start_cell_edit(row as usize, ci as usize, None);
                                    }
                                }
                            }
                        }
                        if event.op == "set_cell" {
                            if let Some((row, ci, start)) = self.after_edit.take() {
                                self.move_to_cell(row, ci);
                                if start {
                                    self.start_cell_edit(row, ci, None);
                                }
                            }
                        }
                        if matches!(event.op.as_str(), "custom_design_table" | "easy_doe_export" | "augment_design_table" | "dsd_table") {
                            self.dirty = true;
                            self.saved_path = None;
                            self.show_view(Tab::Data);
                        }
                        if event.op == "close" {
                            self.data_open = false;
                            self.report_open = false;
                        }
                        if event.op == "save" {
                            if let Some(next) = self.after_save.take() {
                                self.submit(next);
                            }
                        }
                        if matches!(
                            event.op.as_str(),
                            "open" | "sample" | "new" | "revert" | "database_open" | "augment_design_open" | "excel_import_run"
                        ) || (event.op == "paste_cells" && completed.as_ref().is_some_and(|r| r["replace_table"] == true)) {
                            self.show_view(Tab::Data);
                            self.selected_column.clear();
                            self.selected_cell = None;
                            self.column_stats = Value::Null;
                            self.edit = None;
                            if event.op == "new" && !self.snapshot.columns.is_empty() {
                                self.select_cell(1, 0);
                            }
                        }
                        if event.op == "augment_design_open" {
                            self.show_view(Tab::Augment);
                        }
                        if matches!(
                            event.op.as_str(),
                            "launch" | "oc_curve" | "compare_designs" | "run_script" | "run_table_script" | "evaluate_design_run" | "fit_model_run" | "fit_model_delete" | "fit_model_stepwise_to_sls"
                        ) && self.snapshot.report.ok && !restores_dialog
                        {
                            if let Some(root) = self.snapshot.report.nodes.first() {
                                let layout = root.meta["layout"].as_str().unwrap_or("");
                                if layout == "fit_group" || layout == "formula_profiler" {
                                    self.fit_profilers.reset_for_new_report(self.snapshot.table_generation);
                                }
                                if layout == "formula_profiler" {
                                    self.fit_profilers.show_profiler = true;
                                    self.fit_profilers.show_importance = root.meta["auto_open_importance"] == true;
                                    self.fit_profilers.show_optimization = root.meta["auto_open_optimization"] == true;
                                    self.fit_profilers.pending = true;
                                    let req = self.fit_profilers.build_profile_request();
                                    self.submit(req);
                                }
                            }
                            self.activate_view(ctx, Tab::Report);
                        }
                        if event.op == "init" && self.demo {
                            self.submit(native!({"op":"sample"}));
                        }
                    }
                }
            }
        }
        self.send_next();
    }

    fn open_picker(&mut self, save: bool) {
        let root = std::env::var_os("QF_ROOT")
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(".."));
        self.modal_view = self.tab;
        self.picker_script = false;
        self.picker_export = false;
        self.picker_augment = false;
        self.picker_easy = None;
        let directory = if self.prefs.default_directory.is_empty() {
            root.join("examples")
        } else {
            PathBuf::from(&self.prefs.default_directory)
        };
        self.picker = Some(FilePicker::new(
            save,
            &directory,
            &format!("{}.qf", self.snapshot.title),
        ));
    }

    fn open_table_command(&mut self, command: crate::table_menu::Command) {
        if self.snapshot.loaded && crate::tables_dialog::supports_dialog(command) {
            self.modal_view = self.tab;
            self.tables_dialog = Some(crate::tables_dialog::TablesDialog::new(
                command,
                &self.snapshot,
            ));
            return;
        }
        self.open_picker(false);
        if let Some(picker) = &mut self.picker {
            picker.for_table_command(command);
        }
    }

    fn open_augment_picker(&mut self) {
        self.open_picker(false);
        self.picker_augment = true;
        if let Some(picker) = &mut self.picker {
            picker.for_augmentation();
        }
    }

    fn new_table(&mut self) {
        self.submit(
            native!({"op":"new","title":t("Untitled","无标题"),"column":t("Column 1","第 1 列")}),
        );
    }

    pub(crate) fn open_path(&mut self, path: String) {
        let extension = std::path::Path::new(&path)
            .extension()
            .and_then(|e| e.to_str())
            .unwrap_or("")
            .to_lowercase();
        if matches!(extension.as_str(), "jl" | "jsl") {
            if let Err(error) = self.scripts.open(std::path::Path::new(&path)) {
                self.error = error;
            }
        } else if matches!(extension.as_str(), "jrn" | "qfjrn") {
            let mut dialog = crate::documents::DocDialog::new(crate::documents::DocKind::Journal, "");
            dialog.path = path.clone();
            dialog.pending = true;
            self.doc_dialog = Some(dialog);
            self.submit(native!({"op":"doc_journal", "action":"load", "path":path}));
        } else if matches!(extension.as_str(), "xlsx" | "xlsm") {
            self.modal_view = self.tab;
            let dialog = crate::excel_import::ExcelImport::new(path, self.snapshot.table_generation);
            let request = dialog.request_source();
            self.excel_import = Some(dialog);
            self.submit(request);
        } else {
            self.submit(native!({"op":"open","path":path}));
        }
    }

    fn persist_preferences(&self) -> Result<(), String> {
        let path = self.prefs_path.as_ref().map_err(Clone::clone)?;
        self.prefs.save_to(path)
    }

    fn apply_preferences(&mut self, ctx: &egui::Context, prefs: Prefs) {
        crate::i18n::set_locale(prefs.locale);
        ctx.set_zoom_factor(prefs.ui_scale);
        let mut style = (*ctx.style()).clone();
        for kind in [
            egui::TextStyle::Body,
            egui::TextStyle::Button,
            egui::TextStyle::Small,
        ] {
            style
                .text_styles
                .insert(kind, egui::FontId::proportional(prefs.ui_font_size));
        }
        style.text_styles.insert(
            egui::TextStyle::Monospace,
            egui::FontId::monospace(prefs.script_font_size),
        );
        ctx.set_style(style);
        ctx.send_viewport_cmd_to(
            egui::ViewportId::ROOT,
            egui::ViewportCommand::Title(t("QingFeng Home", "QingFeng 主窗口").into()),
        );
        self.show_stats = prefs.show_column_stats;
        self.show_graphs = prefs.show_header_graphs;
        self.prefs = prefs;
        self.prefs_applied = true;
    }

    fn save_current(&mut self) {
        if let Some(path) = self.saved_path.clone() {
            self.submit(native!({"op":"save","path":path}));
        } else {
            self.open_picker(true);
        }
    }

    fn resolve_replace(&mut self, choice: ReplaceChoice) {
        let Some(request) = self.confirm_replace.take() else {
            return;
        };
        self.clear_pending();
        match choice {
            ReplaceChoice::Save => {
                self.after_save = Some(request);
                self.save_current();
            }
            ReplaceChoice::Discard => {
                self.dirty = false;
                self.edit = None;
                self.submitted_edit = None;
                self.pending.push_front(request);
                self.send_next();
            }
            ReplaceChoice::Cancel => {
                self.clear_pending();
            }
        }
    }

    fn launch_dialog(&mut self, name: &str) {
        self.modal_view = self.tab;
        if name == "FitModel" {
            self.launch_fit_model("standard_least_squares");
            return;
        }
        if name == "BayesianOptimization" {
            self.bayesopt_launch = Some(crate::bayesopt_platform::BayesOptLaunchDialog::new(&self.snapshot));
            return;
        }
        let mut roles = BTreeMap::new();
        if let Some(platform) = self.snapshot.platforms.iter().find(|p| p.name == name) {
            for slot in &platform.roles {
                let mut columns: Vec<_> = self
                    .snapshot
                    .columns
                    .iter()
                    .filter(|c| {
                        let attrs = &self.snapshot.column_options["attributes"][c.name.as_str()];
                        attrs["role"] == slot.key.as_str()
                            && attrs["excluded"] != true
                            && (slot.kinds == "any" || slot.kinds == c.kind)
                    })
                    .map(|c| c.name.clone())
                    .collect();
                if slot.max >= 0 {
                    columns.truncate(slot.max as usize);
                }
                roles.insert(slot.key.clone(), columns);
            }
        }
        self.launcher = Some(Launcher {
            platform: name.into(),
            roles,
            ..Default::default()
        });
    }

    fn launch_control_chart(&mut self, preset: &str) {
        self.launch_dialog("ControlChart");
        if let Some(launcher) = &mut self.launcher {
            launcher.options.cc_chart = preset.into();
        }
    }

    fn launch_fit_model(&mut self, personality: &str) {
        self.modal_view = self.tab;
        self.launcher = None;
        self.fit_model = Some(if personality == "standard_least_squares" {
            crate::fit_model::FitModel::new(&self.snapshot)
        } else {
            crate::fit_model::FitModel::with_personality(&self.snapshot, personality)
        });
        self.submit(native!({"op":"fit_model_source","table_generation":self.snapshot.table_generation}));
    }

    fn toolbar(&mut self, ui: &mut Ui) {
        use crate::icons::{Icon, button, toolbar_group};
        ui.horizontal(|ui| {
            ui.spacing_mut().item_spacing.x = 2.0;
            let available = self.online() && !self.busy;
            let show_labels = self.show_toolbar_labels;
            let lbl = |s: &'static str| if show_labels { s } else { "" };
            toolbar_group(ui, |ui| {
                if button(
                    ui,
                    Icon::NewTable,
                    lbl(t("New Data Table", "新建数据表")),
                    available,
                )
                .clicked()
                {
                    self.new_table();
                }
                if button(ui, Icon::Open, lbl(t("Open", "打开")), available).clicked() {
                    self.open_picker(false);
                }
                if button(ui, Icon::Sample, lbl(t("Sample Index", "样本索引")), available).clicked()
                {
                    self.modal_view = self.tab;
                    self.samples_open = true;
                }
            });
            toolbar_group(ui, |ui| {
                if button(ui, Icon::Script, "", true)
                    .on_hover_text(t("New Script", "新建脚本"))
                    .clicked()
                {
                    self.scripts
                        .new_document(ScriptLanguage::Jsl, String::new());
                }
                if button(ui, Icon::Julia, "", true)
                    .on_hover_text(t("New Julia Script", "新建 Julia 脚本"))
                    .clicked()
                {
                    self.scripts
                        .new_document(ScriptLanguage::Julia, String::new());
                }
                // Order follows the reference's Home toolbar definition.
                button(ui, Icon::Open, "", false).on_hover_text(t("Query Builder", "查询生成器"));
                if button(ui, Icon::Database, "", available)
                    .on_hover_text(t("Open Database Table", "打开数据库表"))
                    .clicked()
                {
                    self.database = Some(DatabaseDialog::default());
                    self.modal_view = self.tab;
                }
                if button(ui, Icon::Search, "", true)
                    .on_hover_text(t("Filter (Ctrl+F)", "过滤器 (Ctrl+F)"))
                    .clicked()
                {
                    self.activate_view(ui.ctx(), Tab::Home);
                    self.focus_filter = true;
                }
            });
            toolbar_group(ui, |ui| {
                egui::ComboBox::from_id_salt("current_table")
                    .width(90.0)
                    .selected_text(if self.snapshot.loaded {
                        self.snapshot.title.as_str()
                    } else {
                        t("(No Table)", "(无表)")
                    })
                    .show_ui(ui, |ui| {
                        if self.snapshot.loaded
                            && ui.selectable_label(false, &self.snapshot.title).clicked()
                        {
                            self.activate_view(ui.ctx(), Tab::Data);
                        }
                    });
                if button(ui, Icon::NewTable, "", available && self.snapshot.loaded)
                    .on_hover_text(t("Show Data Table", "显示数据表"))
                    .clicked()
                {
                    self.activate_view(ui.ctx(), Tab::Data);
                }
            });
            // The reference's Data Table toolbar: Data Filter, Tabulate, Graph
            // Builder, Distribution, Fit Y by X, Fit Model, Recode. Commands QingFeng
            // does not have yet are drawn disabled.
            toolbar_group(ui, |ui| {
                let loaded = available && self.snapshot.loaded;
                if button(ui, Icon::Filter, "", loaded)
                    .on_hover_text(t("Data Filter", "数据过滤器"))
                    .clicked()
                {
                    self.open_data_filter();
                }
                button(ui, Icon::WindowLayout, "", false).on_hover_text(t("Tabulate", "制表"));
                button(ui, Icon::Graph, "", false)
                    .on_hover_text(t("Graph Builder", "图形生成器"));
                for (icon, platform, label) in [
                    (Icon::Report, "Distribution", t("Distribution", "分布")),
                    (Icon::Fit, "FitYbyX", t("Fit Y by X", "以 X 拟合 Y")),
                    (Icon::Distribution, "FitModel", t("Fit Model", "拟合模型")),
                ] {
                    if button(ui, icon, "", loaded).on_hover_text(label).clicked() {
                        self.launch_dialog(platform);
                    }
                }
                button(ui, Icon::Text, "", false).on_hover_text(t("Recode", "重新编码"));
            });
        });
    }

    fn data_toolbar(&mut self, ui: &mut Ui) {
        use crate::icons::{Icon, button, toolbar_group};
        ui.horizontal(|ui| {
            ui.spacing_mut().item_spacing.x = 6.0;
            let available = self.online() && !self.busy;
            let table = available && self.snapshot.loaded && self.tab == Tab::Data;
            toolbar_group(ui, |ui| {
                if button(ui, Icon::NewTable, "", available)
                    .on_hover_text(t("New Data Table", "新建数据表"))
                    .clicked()
                {
                    self.new_table();
                }
                if button(ui, Icon::Script, "", available)
                    .on_hover_text(t("New Script", "新建脚本"))
                    .clicked()
                {
                    self.scripts
                        .new_document(ScriptLanguage::Jsl, String::new());
                }
                if button(ui, Icon::Julia, "", available)
                    .on_hover_text(t("New Julia Script", "新建 Julia 脚本"))
                    .clicked()
                {
                    self.scripts
                        .new_document(ScriptLanguage::Julia, String::new());
                }
                if button(ui, Icon::Open, "", available)
                    .on_hover_text(t("Open", "打开"))
                    .clicked()
                {
                    self.open_picker(false);
                }
                if button(ui, Icon::Save, "", table)
                    .on_hover_text(t("Save", "保存"))
                    .clicked()
                {
                    self.save_current();
                }
                ui.separator();
                if button(ui, Icon::Cut, "", table && self.selected_cell.is_some())
                    .on_hover_text(t("Cut Cell", "剪切单元格"))
                    .clicked()
                {
                    self.copy_cell(ui.ctx());
                    if let Some((row, col)) = self.selected_cell {
                        if let Some(column) = self.snapshot.page.columns.get(col) {
                            self.submit(
                                native!({"op":"set_cell","row":row,"column":column,"value":""}),
                            );
                        }
                    }
                }
                let copy = table && self.selected_cell.is_some()
                    || self.tab == Tab::EasyDoe && self.easy_doe.can_copy();
                if button(ui, Icon::Copy, "", copy)
                    .on_hover_text(t("Copy", "复制"))
                    .clicked()
                {
                    self.copy_active(ui.ctx());
                }
                if button(
                    ui,
                    Icon::Paste,
                    "",
                    available && self.clipboard_focus.is_some(),
                )
                .on_hover_text(t("Paste", "粘贴"))
                .clicked()
                {
                    self.paste_active(ui.ctx());
                }
                button(ui, Icon::WindowLayout, "", false)
                    .on_hover_text(t("Arrange Windows", "排列窗口"));
                button(ui, Icon::Lock, "", false).on_hover_text(t("Lock", "锁定"));
                if button(ui, Icon::Search, "", available)
                    .on_hover_text(t("Find", "查找"))
                    .clicked()
                {
                    if self.tab == Tab::EasyDoe {
                        self.easy_doe.go_to_row();
                    } else {
                        self.activate_view(ui.ctx(), Tab::Home);
                        self.focus_filter = true;
                    }
                }
            });
            toolbar_group(ui, |ui| {
                let select = button(ui, Icon::Pointer, "", true).on_hover_text(t("Select", "选择"));
                if !self.pan_tables {
                    ui.painter().rect_stroke(
                        select.rect.shrink(0.5),
                        2.0,
                        egui::Stroke::new(1.0_f32, BLUE),
                        egui::StrokeKind::Inside,
                    );
                }
                if select.clicked() {
                    self.pan_tables = false;
                    self.easy_doe.set_pan(false);
                }
                if button(ui, Icon::Help, "", true)
                    .on_hover_text(t("Help", "帮助"))
                    .clicked()
                {
                    self.modal_view = self.tab;
                    self.about_open = true;
                }
                button(ui, Icon::Crosshair, "", false).on_hover_text(t(
                    "Crosshair (unavailable in this view)",
                    "十字线（当前视图不可用）",
                ));
                let hand = button(ui, Icon::Hand, "", true).on_hover_text(t("Scroll", "滚动"));
                if self.pan_tables {
                    ui.painter().rect_stroke(
                        hand.rect.shrink(0.5),
                        2.0,
                        egui::Stroke::new(1.0_f32, BLUE),
                        egui::StrokeKind::Inside,
                    );
                }
                if hand.clicked() {
                    self.pan_tables = true;
                    self.easy_doe.set_pan(true);
                }
                button(ui, Icon::Brush, "", false).on_hover_text(t(
                    "Brush (unavailable in this view)",
                    "刷选（当前视图不可用）",
                ));
                for (icon, factor, label) in [
                    (Icon::ZoomOut, 1.0 / 1.1, t("Zoom Out", "缩小")),
                    (Icon::ZoomIn, 1.1, t("Zoom In", "放大")),
                ] {
                    if button(ui, icon, "", true).on_hover_text(label).clicked() {
                        self.set_scale(ui.ctx(), self.prefs.ui_scale * factor);
                    }
                }
                for (icon, label) in [
                    (Icon::Plus, t("Add", "添加")),
                    (Icon::Ruler, t("Ruler", "标尺")),
                    (Icon::Text, t("Text", "文本")),
                    (Icon::Arrow, t("Arrow", "箭头")),
                    (Icon::Polygon, t("Polygon", "多边形")),
                    (Icon::Ellipse, t("Ellipse", "椭圆")),
                ] {
                    button(ui, icon, "", false).on_hover_text(format!(
                        "{label} — {}",
                        t("annotation unavailable in this view", "当前视图不支持批注")
                    ));
                }
            });
        });
    }

    fn cell_in_range(&self, row: usize, ci: usize) -> bool {
        let Some(((r0, c0), (r1, c1))) = self.cell_range else {
            return false;
        };
        let (rmin, rmax) = (r0.min(r1), r0.max(r1));
        let (cmin, cmax) = (c0.min(c1), c0.max(c1));
        row >= rmin && row <= rmax && ci >= cmin && ci <= cmax
    }

    fn copy_selected_range_tsv(&self, with_names: bool) -> Option<String> {
        let ((r0, c0), (r1, c1)) = self.cell_range?;
        let (rmin, rmax) = (r0.min(r1), r0.max(r1));
        let (cmin, cmax) = (c0.min(c1), c0.max(c1));
        if rmin == rmax && cmin == cmax && !with_names {
            return None;
        }
        let page = self.display_page();
        let mut lines = Vec::new();
        if with_names {
            let hdr: Vec<&str> = (cmin..=cmax)
                .filter_map(|ci| self.snapshot.columns.get(ci).map(|c| c.name.as_str()))
                .collect();
            if !hdr.is_empty() {
                lines.push(hdr.join("\t"));
            }
        }
        for r in rmin..=rmax {
            let Some(idx) = self.display_index(r) else { continue };
            let Some(row_vals) = page.rows.get(idx) else { continue };
            let cells: Vec<&str> = (cmin..=cmax)
                .map(|ci| row_vals.get(ci).map(String::as_str).unwrap_or(""))
                .collect();
            lines.push(cells.join("\t"));
        }
        if lines.is_empty() { None } else { Some(lines.join("\n")) }
    }

    fn copy_active(&self, ctx: &egui::Context) {
        if self.tab == Tab::EasyDoe {
            if let Some(text) = self.easy_doe.copy_text() {
                ctx.copy_text(text);
            }
        } else if let Some(text) = self.copy_selected_range_tsv(false) {
            ctx.copy_text(text);
        } else {
            self.copy_cell(ctx);
        }
    }
    fn paste_active(&mut self, ctx: &egui::Context) {
        if self.edit.is_some() {
            if let Some(id) = self.clipboard_focus {
                ctx.memory_mut(|m| m.request_focus(id));
                ctx.send_viewport_cmd(egui::ViewportCommand::RequestPaste);
            }
        } else if self.tab == Tab::Data && self.snapshot.loaded && !self.busy {
            self.pending_paste_with_names = false;
            ctx.send_viewport_cmd(egui::ViewportCommand::RequestPaste);
        } else if let Some(id) = self.clipboard_focus {
            ctx.memory_mut(|m| m.request_focus(id));
            ctx.send_viewport_cmd(egui::ViewportCommand::RequestPaste);
        }
    }

    fn active_cell_value(&self) -> Option<String> {
        let (row, col) = self.selected_cell?;
        self.display_index(row)
            .and_then(|r| self.display_page().rows.get(r))
            .and_then(|r| r.get(col))
            .cloned()
    }

    fn cut_active_cell(&mut self, ctx: &egui::Context) {
        if let Some(val) = self.active_cell_value() {
            ctx.copy_text(val.clone());
            self.last_copied_tsv = val;
            self.clear_active_cell();
        }
    }

    fn clear_active_cell(&mut self) {
        if let Some((row, col)) = self.selected_cell {
            if let Some(c) = self.snapshot.columns.get(col) {
                if c.editable {
                    let name = c.name.clone();
                    self.submit(native!({"op": "set_cell", "row": row as i64, "column": name, "value": ""}));
                }
            }
        }
    }

    fn copy_cells_tsv(&mut self, ctx: &egui::Context, with_names: bool) {
        if let Some(text) = self.copy_selected_range_tsv(with_names) {
            self.last_copied_tsv = text.clone();
            ctx.copy_text(text);
            self.status = if with_names {
                t("Copied selected range with column names.", "已带列名复制选定区域。").into()
            } else {
                t("Copied selected range.", "已复制选定单元格区域。").into()
            };
            return;
        }
        let page = self.display_page();
        let mut lines = Vec::new();
        if with_names {
            lines.push(
                self.snapshot
                    .columns
                    .iter()
                    .map(|c| c.name.as_str())
                    .collect::<Vec<_>>()
                    .join("\t"),
            );
            let selected_any = page.states.iter().any(|s| s.contains('S'));
            for (idx, row) in page.rows.iter().enumerate() {
                if !selected_any || page.states.get(idx).is_some_and(|s| s.contains('S')) {
                    lines.push(row.join("\t"));
                }
            }
        } else if let Some(val) = self.active_cell_value() {
            lines.push(val);
        }
        if !lines.is_empty() {
            let text = lines.join("\n");
            self.last_copied_tsv = text.clone();
            ctx.copy_text(text);
            self.status = if with_names {
                t("Copied with column names.", "已带列名复制。").into()
            } else {
                t("Copied cell with full precision.", "已以全精度复制。").into()
            };
        }
    }

    fn paste_with_column_names(&mut self, ctx: &egui::Context) {
        if cfg!(test) {
            let text = self.last_copied_tsv.clone();
            if text.trim().is_empty() {
                self.status = t("Clipboard has no tabular text to paste.", "剪贴板为空，无可粘贴的表格文本。").into();
                return;
            }
            let (row, col) = self.selected_cell.unwrap_or((1, 0));
            self.submit(native!({
                "op": "paste_cells",
                "text": text,
                "with_column_names": true,
                "row": row as i64,
                "col": col as i64,
            }));
            return;
        }
        self.pending_paste_with_names = true;
        ctx.send_viewport_cmd(egui::ViewportCommand::RequestPaste);
    }

    fn paste_text_into_table(&mut self, text: String, with_names: bool) {
        if text.trim().is_empty() || !self.snapshot.loaded || self.busy {
            return;
        }
        let (row, col) = self.selected_cell.unwrap_or((1, 0));
        self.dirty = true;
        self.submit(native!({
            "op": "paste_cells",
            "text": text,
            "with_column_names": with_names,
            "row": row as i64,
            "col": col as i64,
        }));
    }

    fn run_find_step(&mut self, backward: bool) {
        let query = self.find_replace.as_ref().map(|d| d.query.clone()).unwrap_or_default();
        if query.is_empty() {
            self.use_selection_for_find(false);
        }
        let (query, match_case, whole_cell) = match &self.find_replace {
            Some(d) if !d.query.is_empty() => (d.query.clone(), d.match_case, d.whole_cell),
            _ => return,
        };
        if self.tab == Tab::Data && self.snapshot.loaded {
            let (r, c) = self.selected_cell.unwrap_or((1, 0));
            self.submit(native!({
                "op": "find_cell",
                "query": query,
                "match_case": match_case,
                "whole_cell": whole_cell,
                "backward": backward,
                "row": r as i64,
                "col": c as i64,
            }));
        } else {
            let hay = if self.tab == Tab::Report { &self.snapshot.report_text } else { &self.snapshot.script };
            let found = if match_case {
                hay.matches(&query).count()
            } else {
                hay.to_lowercase().matches(&query.to_lowercase()).count()
            };
            let msg = if found > 0 {
                format!("Found {found} match(es) for '{query}'.")
            } else {
                t("No matches found.", "未找到匹配项。").into()
            };
            if let Some(d) = &mut self.find_replace { d.status = msg.clone(); }
            self.status = msg;
        }
    }

    fn run_replace_step(&mut self, all: bool, and_next: bool) {
        let Some(d) = &self.find_replace else { return; };
        if d.query.is_empty() { return; }
        let (query, replacement, match_case, whole_cell) =
            (d.query.clone(), d.replacement.clone(), d.match_case, d.whole_cell);
        if self.tab == Tab::Data && self.snapshot.loaded {
            let (r, c) = self.selected_cell.unwrap_or((1, 0));
            self.submit(native!({
                "op": "replace_cells",
                "query": query.clone(),
                "replacement": replacement,
                "match_case": match_case,
                "whole_cell": whole_cell,
                "replace_all": all,
                "row": r as i64,
                "col": c as i64,
            }));
            if and_next && !all {
                self.submit(native!({
                    "op": "find_cell",
                    "query": query,
                    "match_case": match_case,
                    "whole_cell": whole_cell,
                    "backward": false,
                    "row": r as i64,
                    "col": c as i64,
                }));
            }
        }
    }

    fn use_selection_for_find(&mut self, for_replace: bool) {
        let sel = self.active_cell_value().unwrap_or_default();
        if !sel.is_empty() {
            let dlg = self.find_replace.get_or_insert_with(Default::default);
            if for_replace {
                dlg.replacement = sel;
                dlg.show_replace = true;
            } else {
                dlg.query = sel;
            }
        }
    }

    fn script_comment_toggle(&mut self) {
        if self.snapshot.script.is_empty() { return; }
        let commented: Vec<String> = self.snapshot.script.lines().map(|l| {
            let t = l.trim_start();
            if let Some(rest) = t.strip_prefix("// ") {
                rest.to_owned()
            } else if let Some(rest) = t.strip_prefix("//") {
                rest.to_owned()
            } else {
                format!("// {l}")
            }
        }).collect();
        self.scripts.new_document(ScriptLanguage::Jsl, commented.join("\n"));
        self.status = t("Toggled comments into script editor.", "已切换脚本注释并打开至编辑器。").into();
    }

    fn script_reformat(&mut self) {
        if self.snapshot.script.is_empty() { return; }
        let formatted: Vec<String> = self.snapshot.script.lines().map(|l| l.trim_end().to_owned()).collect();
        self.scripts.new_document(ScriptLanguage::Jsl, formatted.join("\n"));
        self.status = t("Reformatted script in editor.", "已在编辑器中重新格式化脚本。").into();
    }

    fn recall_last_platform(&mut self) {
        let Some(name) = self.last_platform.clone() else { return; };
        self.launch_dialog(&name);
        if let Some(launcher) = &mut self.launcher {
            launcher.roles = self.last_roles.clone();
        }
    }

    fn run_platform_action(&mut self, action: crate::workspace_tools::PlatformAction, ctx: &egui::Context) {
        use crate::workspace_tools::PlatformAction;
        match action {
            PlatformAction::RedoAnalysis => {
                if let Some(req) = self.last_launch_request.clone() {
                    self.submit(req);
                }
            }
            PlatformAction::RelaunchAnalysis => self.recall_last_platform(),
            PlatformAction::LocalDataFilter => {
                self.apply_row_action(crate::row_menu::RowMenuAction::DataFilter);
            }
            PlatformAction::CopyScript => {
                ctx.copy_text(self.snapshot.script.clone());
                self.status = t("Copied platform script.", "已复制平台脚本。").into();
            }
            PlatformAction::SaveScriptToTable => {
                let name = if self.snapshot.report.platform.is_empty() {
                    "Analysis".to_owned()
                } else {
                    self.snapshot.report.platform.clone()
                };
                self.submit(native!({"op": "save_report_script", "name": name}));
            }
            PlatformAction::SaveScriptToWindow => {
                self.scripts.new_document(ScriptLanguage::Jsl, self.snapshot.script.clone());
            }
        }
    }

    fn home(&mut self, ui: &mut Ui) {
        let available = ui.available_rect_before_wrap();
        let gap = 8.0;
        let stacked = self.prefs.window_list.stacked;
        let share = self.prefs.window_list.split.clamp(0.15, 0.85);
        let (recent, bar, windows) = if stacked {
            let first = (available.height() - gap) * share;
            (
                egui::Rect::from_min_size(available.min, egui::vec2(available.width(), first)),
                egui::Rect::from_min_size(available.min + egui::vec2(0.0, first), egui::vec2(available.width(), gap)),
                egui::Rect::from_min_max(available.min + egui::vec2(0.0, first + gap), available.max),
            )
        } else {
            let first = (available.width() - gap) * share;
            (
                egui::Rect::from_min_size(available.min, egui::vec2(first, available.height())),
                egui::Rect::from_min_size(available.min + egui::vec2(first, 0.0), egui::vec2(gap, available.height())),
                egui::Rect::from_min_max(available.min + egui::vec2(first + gap, 0.0), available.max),
            )
        };
        // The gap between the panes is a splitter.
        self.home_splitter = bar;
        let splitter = ui.interact(bar, ui.id().with("home_splitter"), egui::Sense::drag());
        if splitter.hovered() || splitter.dragged() {
            ui.ctx().set_cursor_icon(if stacked {
                egui::CursorIcon::ResizeVertical
            } else {
                egui::CursorIcon::ResizeHorizontal
            });
        }
        // Follow the pointer itself so the bar stays under it.
        if let Some(pointer) = splitter.interact_pointer_pos().filter(|_| splitter.dragged()) {
            let (at, extent) = if stacked {
                (pointer.y - available.top(), available.height() - gap)
            } else {
                (pointer.x - available.left(), available.width() - gap)
            };
            if extent > 0.0 {
                self.prefs.window_list.split = ((at - gap / 2.0) / extent).clamp(0.15, 0.85);
            }
        }
        if splitter.drag_stopped() {
            if let Err(error) = self.persist_preferences() {
                self.error = error;
            }
        }
        ui.scope_builder(
            egui::UiBuilder::new()
                .id_salt("recent_pane")
                .max_rect(recent),
            |ui| self.recent_files(ui),
        );
        ui.scope_builder(
            egui::UiBuilder::new()
                .id_salt("windows_pane")
                .max_rect(windows),
            |ui| self.windows_pane(ui),
        );
    }

    fn recent_files(&mut self, ui: &mut Ui) {
        use crate::recent_files::Action;
        let old = self.prefs.recent_files.clone();
        let enabled = self.online() && !self.busy;
        let actions = self.recent_pane.ui(
            ui,
            &self.snapshot.recent_files,
            &mut self.filter,
            &mut self.prefs.recent_files,
            enabled,
        );
        for action in actions {
            match action {
                Action::Open(paths) => {
                    for path in paths {
                        self.open_recent(path);
                    }
                }
                Action::Remove(paths) => self.remove_recent(paths),
                Action::CopyPath(path) => ui.ctx().copy_text(path),
                Action::OpenFolder(path) => {
                    let folder = PathBuf::from(&path)
                        .parent()
                        .map(PathBuf::from)
                        .unwrap_or_default();
                    if let Err(error) = std::process::Command::new("xdg-open").arg(&folder).spawn() {
                        self.error = format!("{}: {error}", folder.display());
                    }
                }
                Action::ToggleLayout => {
                    self.prefs.window_list.stacked = !self.prefs.window_list.stacked;
                    if let Err(error) = self.persist_preferences() {
                        self.error = error;
                    }
                }
                Action::FocusFilter => self.focus_filter = true,
            }
        }
        if old != self.prefs.recent_files {
            if let Err(error) = self.persist_preferences() {
                self.error = error;
            }
            ui.ctx().request_repaint();
        }
        self.missing_recent_prompt(ui.ctx());
    }

    /// A listed file that has since disappeared is not handed to Julia; the
    /// user is asked whether to drop it from the list instead.
    fn open_recent(&mut self, path: String) {
        if std::path::Path::new(&path).exists() {
            self.open_path(path);
        } else {
            self.missing_recent = Some(path);
        }
    }

    fn remove_recent(&mut self, paths: Vec<String>) {
        self.snapshot.recent_files.retain(|p| !paths.contains(p));
        let before = self.prefs.recent_files.pinned.len();
        self.prefs.recent_files.pinned.retain(|p| !paths.contains(p));
        if before != self.prefs.recent_files.pinned.len() {
            if let Err(error) = self.persist_preferences() {
                self.error = error;
            }
        }
        self.submit(native!({"op":"recent_remove","paths":paths}));
    }

    fn missing_recent_prompt(&mut self, ctx: &egui::Context) {
        let Some(path) = self.missing_recent.clone() else { return };
        let mut answer = None;
        egui::Modal::new(egui::Id::new("recent_missing")).show(ctx, |ui| {
            ui.set_max_width(420.0);
            ui.label(
                t("^FILENAME was not found.", "找不到“^FILENAME”。").replace("^FILENAME", &path),
            );
            ui.label(t(
                "Would you like to remove it from the list?",
                "是否要将其从列表中删除？",
            ));
            ui.add_space(8.0);
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if ui.button(t("No", "否")).clicked() {
                    answer = Some(false);
                }
                if ui.button(t("Yes", "是")).clicked() {
                    answer = Some(true);
                }
            });
        });
        if let Some(remove) = answer {
            self.missing_recent = None;
            if remove {
                self.remove_recent(vec![path]);
            }
        }
    }

    fn window_entries(&self) -> Vec<crate::window_list::Entry> {
        use crate::{
            icons::Icon,
            window_list::{Entry, Target},
        };
        let mut entries = self.scripts.window_entries();
        if let Some(filter) = &self.data_filter {
            entries.push(Entry {
                target: Target::DataFilter,
                title: crate::data_filter::DataFilter::title(&self.snapshot),
                icon: Icon::Filter,
                used: Some(filter.used),
                opened: Some(filter.opened),
                parent: Some(Target::Data),
                hidden: filter.hidden,
                minimized: filter.minimized,
            });
        }
        for (open, view, target, title, icon) in [
            (self.screening_open, Tab::Screening, Target::Screening, t("Definitive Screening Design", "确定性筛选设计").into(), Icon::Report),
            (self.screening_fit_open, Tab::ScreeningFit, Target::ScreeningFit, t("Fit Definitive Screening", "拟合确定性筛选").into(), Icon::Report),
            (self.augment_open, Tab::Augment, Target::Augment,
             t("DOE - Augment Design", "实验设计 - 扩充设计").to_owned(), Icon::Report),
            (
                self.easy_doe_open,
                Tab::EasyDoe,
                Target::EasyDoe,
                t("Easy DOE", "轻松实验设计").to_owned(),
                Icon::Report,
            ),
            (
                self.design_open,
                Tab::Design,
                Target::Design,
                t("DOE - Custom Design", "实验设计 - 定制设计").to_owned(),
                Icon::Report,
            ),
            (
                self.script_open,
                Tab::Script,
                Target::Log,
                t("Log", "日志").to_owned(),
                Icon::Script,
            ),
            (
                self.data_open && self.snapshot.loaded,
                Tab::Data,
                Target::Data,
                self.snapshot.title.clone(),
                Icon::NewTable,
            ),
            (
                self.report_open && self.snapshot.report.ok,
                Tab::Report,
                Target::Report,
                self.snapshot.report.title.clone(),
                Icon::Report,
            ),
        ] {
            if open {
                entries.push(Entry {
                    target,
                    title,
                    icon,
                    used: self.window_used.get(&view).copied(),
                    opened: self.window_opened.get(&view).copied(),
                    // A report belongs to the table it was launched from.
                    parent: (target == Target::Report).then_some(Target::Data),
                    hidden: self.window_hidden.contains(&view),
                    minimized: self.window_minimized.contains(&view),
                });
            }
        }
        crate::window_list::sort(&mut entries);
        entries
    }

    fn windows_pane(&mut self, ui: &mut Ui) {
        use crate::window_list::Action;
        let entries = self.window_entries();
        for action in self.window_pane.ui(ui, &entries) {
            match action {
                Action::View(targets) => {
                    let ctx = ui.ctx().clone();
                    targets.into_iter().for_each(|t| self.focus_window(&ctx, t));
                }
                Action::Close(targets) => targets.into_iter().for_each(|t| self.close_window(t)),
                Action::Minimize(targets) => targets.into_iter().for_each(|t| self.minimize_window(t, true)),
                Action::Restore(targets) => targets.into_iter().for_each(|t| self.minimize_window(t, false)),
                Action::Hide(targets) => targets.into_iter().for_each(|t| self.hide_window(t, true)),
                Action::Unhide(targets) => targets.into_iter().for_each(|t| self.hide_window(t, false)),
            }
        }
    }

    fn target_view(target: crate::window_list::Target) -> Option<Tab> {
        use crate::window_list::Target;
        Some(match target {
            Target::Data => Tab::Data,
            Target::Report => Tab::Report,
            Target::Log => Tab::Script,
            Target::Design => Tab::Design,
            Target::EasyDoe => Tab::EasyDoe,
            Target::Augment => Tab::Augment,
            Target::Screening => Tab::Screening,
            Target::ScreeningFit => Tab::ScreeningFit,
            Target::DataFilter | Target::Script(_) => return None,
        })
    }

    fn minimize_window(&mut self, target: crate::window_list::Target, minimized: bool) {
        use crate::window_list::Target;
        match (target, Self::target_view(target)) {
            (_, Some(view)) => {
                self.window_minimize.insert(view, minimized);
            }
            (Target::Script(id), _) => self.scripts.set_minimized(id, minimized),
            _ => {
                if let Some(filter) = &mut self.data_filter {
                    filter.minimize = Some(minimized);
                }
            }
        }
    }

    fn hide_window(&mut self, target: crate::window_list::Target, hidden: bool) {
        use crate::window_list::Target;
        match (target, Self::target_view(target)) {
            (_, Some(view)) => {
                if hidden {
                    self.window_hidden.insert(view);
                } else {
                    self.window_hidden.remove(&view);
                }
                self.window_minimized.remove(&view);
            }
            (Target::Script(id), _) => self.scripts.set_hidden(id, hidden),
            _ => {
                if let Some(filter) = &mut self.data_filter {
                    filter.hidden = hidden;
                }
            }
        }
    }

    fn close_window(&mut self, target: crate::window_list::Target) {
        use crate::window_list::Target;
        match target {
            Target::Data => self.submit(native!({"op":"close"})),
            Target::DataFilter => {
                if let Some(filter) = &mut self.data_filter {
                    filter.request_close();
                }
            }
            Target::Report => self.report_open = false,
            Target::Log => self.script_open = false,
            Target::Design => self.design_open = false,
            Target::EasyDoe => self.easy_doe_open = false,
            Target::Augment => self.augment_open = false,
            Target::Screening => self.screening_open = false,
            Target::ScreeningFit => self.screening_fit_open = false,
            Target::Script(id) => self.scripts.close(id),
        }
    }

    fn focus_window(&mut self, ctx: &egui::Context, target: crate::window_list::Target) {
        use crate::window_list::Target;
        match target {
            Target::Data => self.activate_view(ctx, Tab::Data),
            Target::DataFilter => self.open_data_filter(),
            Target::Report => self.activate_view(ctx, Tab::Report),
            Target::Log => self.activate_view(ctx, Tab::Script),
            Target::Design => self.activate_view(ctx, Tab::Design),
            Target::EasyDoe => self.activate_view(ctx, Tab::EasyDoe),
            Target::Augment => self.activate_view(ctx, Tab::Augment),
            Target::Screening => self.activate_view(ctx, Tab::Screening),
            Target::ScreeningFit => self.activate_view(ctx, Tab::ScreeningFit),
            Target::Script(id) => self.scripts.focus(id),
        }
    }

    fn sidebar(&mut self, ui: &mut Ui) {
        let line = ui.text_style_height(&egui::TextStyle::Body).max(16.0) + 5.0;
        let rows_height = line * 6.0 + 12.0;
        let frame = egui::Frame::new()
            .fill(Color32::WHITE)
            .stroke(egui::Stroke::new(1.0_f32, Color32::from_gray(180)));
        egui::TopBottomPanel::bottom("table_rows_panel")
            .exact_height(rows_height)
            .frame(frame)
            .show_inside(ui, |ui| {
                let menu = table_panel_heading(ui, t("Rows", "行"));
                egui::Popup::menu(&menu).show(|ui| self.rows_menu(ui));
                egui::Frame::new()
                    .inner_margin(egui::Margin::symmetric(9, 0))
                    .show(ui, |ui| {
                        let counts = &self.snapshot.rows_panel;
                        for (i, (label, count)) in [
                            (t("All Rows", "所有行"), counts.rows),
                            (t("Selected", "已选定"), counts.selected),
                            (t("Excluded", "已排除"), counts.excluded),
                            (t("Hidden", "已隐藏"), counts.hidden),
                            (t("Labeled", "已添加标签"), counts.labeled),
                        ]
                        .into_iter()
                        .enumerate()
                        {
                            ui.horizontal(|ui| {
                                let text = RichText::new(label);
                                ui.label(if i == 0 {
                                    text
                                } else {
                                    text.italics().color(Color32::GRAY)
                                });
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        ui.label(count.to_string());
                                    },
                                );
                            });
                        }
                    });
            });
        let split_bounds = ui.available_rect_before_wrap();
        let scripts_height = (split_bounds.height() * self.scripts_fraction)
            .max(65.0)
            .min((split_bounds.height() - 85.0).max(65.0));
        // Store a proportion, not an absolute panel height. Empty content must
        // not collapse the panel, and the split follows native window resizing.
        let scripts_panel = egui::TopBottomPanel::top("table_scripts_panel")
            .exact_height(scripts_height)
            .frame(frame)
            .show_inside(ui, |ui| {
                let menu = table_panel_heading(ui, &self.snapshot.title);
                egui::Popup::menu(&menu).show(|ui| self.table_options_menu(ui));
                ui.horizontal(|ui| {
                    disclosure_mark(ui);
                    ui.label(t("Scripts", "脚本"));
                    ui.separator();
                    ui.menu_button(t("Filter Views", "过滤器视图"), |ui| {
                        if ui.button(t("New Filter View", "新建过滤视图")).clicked() {self.open_table_filter(&self.selected_column.clone());ui.close();}
                        for saved in self.snapshot.filter_views.clone() {
                            if ui.button(saved["name"].as_str().unwrap_or("")).clicked() {
                                self.table_filter=Some(crate::table_filter::TableFilter::restore(&self.snapshot,&saved));ui.close();
                            }
                        }
                    });
                });
                egui::ScrollArea::vertical()
                    .id_salt("table_script_list")
                    .min_scrolled_height(0.0)
                    .auto_shrink([false, false])
                    .show(ui, |ui| {
                        // Table Variables (Design, Source, Notes) shown compactly above table scripts
                        if !self.snapshot.table_variables.is_empty() {
                            let panel_w = ui.available_width();
                            for tv in &self.snapshot.table_variables {
                                egui::CollapsingHeader::new(
                                    RichText::new(&tv.name).small().strong().color(Color32::from_gray(75)),
                                )
                                .id_salt(("table_var", &tv.name))
                                .default_open(false)
                                .show(ui, |ui| {
                                    ui.set_max_width((panel_w - 20.0).max(80.0));
                                    ui.add(egui::Label::new(RichText::new(&tv.value).small()).wrap());
                                })
                                .header_response
                                .on_hover_text(&tv.value);
                            }
                            ui.add_space(3.0);
                        }
                        let scripts = self.snapshot.table_scripts.clone();
                        let mut explicit_group_of: HashMap<String, String> = HashMap::new();
                        let mut explicit_group_members: HashMap<String, Vec<String>> = HashMap::new();
                        let mut subgroups = HashMap::new();
                        for grp in &self.snapshot.script_groups {
                            if let Some(gname) = grp["name"].as_str().filter(|s| !s.is_empty()) {
                                let members: Vec<String> = grp["items"]
                                    .as_array()
                                    .into_iter()
                                    .flatten()
                                    .filter_map(|v| v.as_str().map(str::to_owned))
                                    .collect();
                                if !members.is_empty() {
                                    if let Some(path) = grp["path"].as_array().filter(|path| path.len() > 1)
                                        && let Some(parent) = path[0].as_str()
                                        && self.snapshot.script_groups.iter().any(|group| group["name"] == parent)
                                    {
                                        let child = path[1..].iter().filter_map(Value::as_str).collect::<Vec<_>>().join(" / ");
                                        for name in members {
                                            subgroups.insert(name, child.clone());
                                        }
                                        continue;
                                    }
                                    for m in &members {
                                        explicit_group_of.insert(m.clone(), gname.to_owned());
                                    }
                                    explicit_group_members.insert(gname.to_owned(), members);
                                }
                            }
                        }
                        let classify = |s: &crate::model::TableScript| -> Option<String> {
                            if !explicit_group_of.is_empty() {
                                return explicit_group_of.get(&s.name).cloned();
                            }
                            let n = s.name.trim();
                            let src = s.source.trim();
                            if n.starts_with("Data Filter") || src.starts_with("Data Filter") || src.starts_with("Select Where") {
                                Some("Data Filter:".into())
                            } else if n.starts_with("Profiler") || n.starts_with("Contour") || src.starts_with("Profiler") {
                                Some("Profiler:".into())
                            } else if n.starts_with("Model") || n.starts_with("Fit ") || src.starts_with("Fit Model") || src.starts_with("Fit Group") {
                                Some("Models".into())
                            } else {
                                None
                            }
                        };
                        let mut group_counts: BTreeMap<String, usize> = BTreeMap::new();
                        for s in &scripts {
                            if let Some(g) = classify(s) {
                                *group_counts.entry(g).or_insert(0) += 1;
                            }
                        }
                        let mut emitted_groups: HashSet<String> = HashSet::new();
                        let mut run_script_name: Option<String> = None;
                        let mut sel_script = self.selected_script.clone();
                        let draw_script_row = |ui: &mut Ui,
                                               s: &crate::model::TableScript,
                                               busy: bool,
                                               selected: &mut Option<String>,
                                               out: &mut Option<String>| {
                            ui.horizontal(|ui| {
                                ui.spacing_mut().item_spacing.x = 4.0;
                                let (tri_rect, tri_resp) = ui.allocate_exact_size(
                                    egui::vec2(14.0, 16.0),
                                    if busy { egui::Sense::hover() } else { egui::Sense::click() },
                                );
                                let tri_resp = tri_resp
                                    .on_hover_cursor(egui::CursorIcon::PointingHand)
                                    .on_hover_text(t("Click green triangle to run script", "点击绿色三角形运行脚本"));
                                if tri_resp.hovered() && !busy {
                                    ui.painter().rect_filled(
                                        tri_rect,
                                        2.0,
                                        Color32::from_rgba_unmultiplied(56, 152, 64, 42),
                                    );
                                }
                                let c = tri_rect.center();
                                ui.painter().add(egui::Shape::convex_polygon(
                                    vec![
                                        c + egui::vec2(-3.5, -5.0),
                                        c + egui::vec2(-3.5, 5.0),
                                        c + egui::vec2(4.5, 0.0),
                                    ],
                                    if busy {
                                        Color32::from_gray(160)
                                    } else if tri_resp.hovered() {
                                        Color32::from_rgb(36, 128, 44)
                                    } else {
                                        Color32::from_rgb(56, 152, 64)
                                    },
                                    egui::Stroke::NONE,
                                ));
                                if tri_resp.clicked() && !busy {
                                    *selected = Some(s.name.clone());
                                    *out = Some(s.name.clone());
                                }
                                let is_sel = selected.as_deref() == Some(s.name.as_str());
                                let label = ui
                                    .add(
                                        egui::Button::new(
                                            RichText::new(&s.name).color(if is_sel {
                                                Color32::WHITE
                                            } else {
                                                Color32::from_gray(30)
                                            }),
                                        )
                                        .fill(if is_sel { BLUE } else { Color32::TRANSPARENT })
                                        .frame(is_sel)
                                        .truncate(),
                                    )
                                    .on_hover_text(if s.source.is_empty() {
                                        s.name.clone()
                                    } else {
                                        let preview: String = s.source.chars().take(240).collect();
                                        format!("{}\n{}", s.name, preview)
                                    });
                                if label.clicked() {
                                    *selected = Some(s.name.clone());
                                }
                                if label.double_clicked() && !busy {
                                    *selected = Some(s.name.clone());
                                    *out = Some(s.name.clone());
                                }
                                label.context_menu(|ui| {
                                    if ui.add_enabled(!busy, egui::Button::new(t("Run Script", "运行脚本"))).clicked() {
                                        *out = Some(s.name.clone());
                                        ui.close();
                                    }
                                    if ui.button(t("Copy Script", "复制脚本")).clicked() {
                                        ui.ctx().copy_text(s.source.clone());
                                        ui.close();
                                    }
                                });
                            });
                        };
                        for script in &scripts {
                            if let Some(g) = classify(script) {
                                let min_group = if explicit_group_of.is_empty() { 2 } else { 1 };
                                if group_counts.get(&g).copied().unwrap_or(0) >= min_group {
                                    if emitted_groups.insert(g.clone()) {
                                        let members: Vec<&crate::model::TableScript> = if let Some(names) = explicit_group_members.get(&g) {
                                            names
                                                .iter()
                                                .filter_map(|nm| scripts.iter().find(|s| &s.name == nm))
                                                .collect()
                                        } else {
                                            scripts.iter().filter(|s| classify(s).as_deref() == Some(g.as_str())).collect()
                                        };
                                        let cnt = members.len();
                                        let sel_cnt = members
                                            .iter()
                                            .filter(|s| sel_script.as_deref() == Some(s.name.as_str()))
                                            .count();
                                        let hdr = format!("{g} ({cnt}/{sel_cnt})");
                                        egui::CollapsingHeader::new(hdr)
                                            .id_salt(("script_grp", &g))
                                            .default_open(true)
                                            .show(ui, |ui| {
                                                let mut shown = HashSet::new();
                                                for script in &members {
                                                    if let Some(child) = subgroups.get(&script.name) {
                                                        if !shown.insert(child) { continue; }
                                                        let rows: Vec<_> = members.iter().filter(|row| subgroups.get(&row.name) == Some(child)).collect();
                                                        let selected = rows.iter().filter(|row| sel_script.as_ref() == Some(&row.name)).count();
                                                        egui::CollapsingHeader::new(format!("{child} ({}/{selected})", rows.len()))
                                                            .id_salt(("script_subgroup", &g, child))
                                                            .default_open(true)
                                                            .show(ui, |ui| {
                                                                for row in rows {
                                                                    draw_script_row(ui, row, self.busy, &mut sel_script, &mut run_script_name);
                                                                }
                                                            });
                                                    } else {
                                                        draw_script_row(ui, script, self.busy, &mut sel_script, &mut run_script_name);
                                                    }
                                                }
                                            });
                                    }
                                    continue;
                                }
                            }
                            draw_script_row(ui, script, self.busy, &mut sel_script, &mut run_script_name);
                        }
                        self.selected_script = sel_script;
                        if let Some(name) = run_script_name {
                            self.submit(native!({"op":"run_table_script","name":name}));
                        }
                    });
            });
        egui::CentralPanel::default()
            .frame(frame)
            .show_inside(ui, |ui| {
                let heading_menu = table_panel_heading(
                    ui,
                    &tf!(
                        "Columns ({}/{})",
                        "列 ({}/{})",
                        self.snapshot.columns.len(),
                        self.selected_columns
                            .len()
                            .max(usize::from(!self.selected_column.is_empty()))
                    ),
                );
                egui::Popup::menu(&heading_menu).show(|ui| self.columns_menu(ui));
                egui::TopBottomPanel::bottom("column_labels")
                    .exact_height(line)
                    .frame(egui::Frame::new().fill(Color32::from_gray(247)))
                    .show_inside(ui, |ui| {
                        ui.weak(t("▹  Labels", "▹  标记"));
                    });
                let cf_resp = ui.add(
                    egui::TextEdit::singleline(&mut self.column_filter)
                        .hint_text(t("Filter", "过滤器"))
                        .desired_width(f32::INFINITY),
                );
                crate::text_menu::attach(&cf_resp, &mut self.column_filter, true);
                egui::ScrollArea::vertical()
                    .id_salt("table_column_list")
                    .min_scrolled_height(0.0)
                    .auto_shrink([false, false])
                    .show(ui, |ui| {
                        let mut pending_col_prop: Option<(String, crate::column_menu::Action)> = None;
                        let mut open_formula_for: Option<String> = None;
                        let filter_q = self.column_filter.to_lowercase();
                        let all_cols = self.snapshot.columns.clone();
                        let col_attrs = self.snapshot.column_options["attributes"].clone();
                        let col_props_map = self.snapshot.column_options["properties"].clone();
                        let formula_map = self.snapshot.column_options["formula_columns"].clone();

                        // Build ordered sidebar entries: ungrouped columns at top level and
                        // grouped columns folded under collapsible group headers.
                        enum SidebarColItem {
                            Single(Column),
                            Group(String, Vec<Column>),
                        }
                        let mut items: Vec<SidebarColItem> = Vec::new();
                        let mut emitted_col_groups: HashSet<String> = HashSet::new();
                        for col in &all_cols {
                            let grp = col_attrs[col.name.as_str()]["group"]
                                .as_str()
                                .filter(|s| !s.is_empty());
                            if let Some(g) = grp {
                                if emitted_col_groups.insert(g.to_owned()) {
                                    let members: Vec<Column> = all_cols
                                        .iter()
                                        .filter(|c| col_attrs[c.name.as_str()]["group"].as_str() == Some(g))
                                        .cloned()
                                        .collect();
                                    items.push(SidebarColItem::Group(g.to_owned(), members));
                                }
                            } else {
                                items.push(SidebarColItem::Single(col.clone()));
                            }
                        }

                        let table_gen = self.snapshot.table_generation;
                        let mut draw_col_row = |this: &mut Self, ui: &mut Ui, col: &Column| {
                            let col_props: Vec<String> = col_props_map[col.name.as_str()]
                                .as_array()
                                .into_iter()
                                .flatten()
                                .filter_map(|v| v.as_str().map(str::to_owned))
                                .collect();
                            let has_formula = formula_map[col.name.as_str()] == true
                                || col_props.iter().any(|p| p == "formula");
                            let other_props: Vec<String> = col_props
                                .iter()
                                .filter(|p| p.as_str() != "formula")
                                .cloned()
                                .collect();
                            ui.horizontal(|ui| {
                                // Clicking the marker opens an explicit choice; selection must not
                                // silently cycle Continuous -> Nominal on an empty table.
                                model_marker(ui, col).context_menu(|ui| {
                                    if menu(ui, t("Change Modeling Type", "更改建模类型"), "")
                                    {
                                        this.submit(
                                            native!({"op":"cycle_modeling_type","column":col.name}),
                                        );
                                    }
                                });
                                let is_sel = this.selected_column == col.name
                                    || this.selected_columns.contains(&col.name);
                                let (resp, text_w) = column_list_name(ui, is_sel, &col.name, line);
                                let resp = resp.on_hover_text(&col.data_type);
                                let mut badge_clicked = false;
                                let mut next_bx = resp.rect.left() + 3.0 + text_w + 2.0;

                                // Formula "+" badge (opens Formula Editor on click)
                                if has_formula {
                                    let badge_size = egui::vec2(14.0, (line * 0.72).clamp(12.0, 15.0));
                                    let bx = next_bx
                                        .min(resp.rect.right() - badge_size.x - if other_props.is_empty() { 2.0 } else { 16.0 })
                                        .max(resp.rect.left() + 2.0);
                                    let by = resp.rect.center().y - badge_size.y * 0.5;
                                    let badge_rect = egui::Rect::from_min_size(egui::pos2(bx, by), badge_size);
                                    let badge_id = ui.id().with(("col_formula_plus", &col.name));
                                    let badge = ui
                                        .interact(badge_rect, badge_id, egui::Sense::click())
                                        .on_hover_cursor(egui::CursorIcon::PointingHand)
                                        .on_hover_text(t("Formula — click to open Formula Editor", "公式 — 点击打开公式编辑器"));
                                    if badge.clicked() {
                                        badge_clicked = true;
                                        open_formula_for = Some(col.name.clone());
                                    }
                                    if ui.is_rect_visible(badge_rect) {
                                        if badge.hovered() {
                                            ui.painter().rect_filled(
                                                badge_rect,
                                                2.5,
                                                Color32::from_rgba_unmultiplied(35, 105, 169, 44),
                                            );
                                        }
                                        let c = badge_rect.center();
                                        let stroke = egui::Stroke::new(
                                            2.2_f32,
                                            if is_sel {
                                                Color32::WHITE
                                            } else if badge.hovered() {
                                                BLUE
                                            } else {
                                                Color32::from_rgb(55, 86, 128)
                                            },
                                        );
                                        ui.painter().line_segment([c - egui::vec2(3.8, 0.0), c + egui::vec2(3.8, 0.0)], stroke);
                                        ui.painter().line_segment([c - egui::vec2(0.0, 3.8), c + egui::vec2(0.0, 3.8)], stroke);
                                    }
                                    next_bx = bx + badge_size.x + 2.0;
                                }

                                // Other column properties "*" badge
                                if !other_props.is_empty() {
                                    let badge_size = egui::vec2(13.0, (line * 0.68).clamp(11.0, 14.0));
                                    let bx = next_bx
                                        .min(resp.rect.right() - badge_size.x - 2.0)
                                        .max(resp.rect.left() + 2.0);
                                    let by = resp.rect.top() + 0.5;
                                    let badge_rect = egui::Rect::from_min_size(egui::pos2(bx, by), badge_size);
                                    let badge_id = ui.id().with(("col_prop_star", &col.name));
                                    let badge = ui
                                        .interact(badge_rect, badge_id, egui::Sense::click())
                                        .on_hover_cursor(egui::CursorIcon::PointingHand)
                                        .on_hover_text(other_props.join(", "));
                                    badge_clicked |= badge.clicked() || badge.secondary_clicked();
                                    if ui.is_rect_visible(badge_rect) {
                                        if badge.hovered() {
                                            ui.painter().rect_filled(
                                                badge_rect,
                                                2.0,
                                                Color32::from_rgba_unmultiplied(43, 108, 176, 36),
                                            );
                                        }
                                        ui.painter().text(
                                            badge_rect.center(),
                                            egui::Align2::CENTER_CENTER,
                                            "✳",
                                            egui::FontId::proportional(9.5),
                                            if is_sel || badge.hovered() {
                                                BLUE
                                            } else {
                                                Color32::from_gray(65)
                                            },
                                        );
                                    }
                                    egui::Popup::menu(&badge).show(|ui| {
                                        ui.set_min_width(130.0);
                                        for pid in &col_props {
                                            let (lbl, act) = crate::column_menu::property_menu_entry(pid);
                                            if ui.button(lbl).clicked() {
                                                pending_col_prop = Some((col.name.clone(), act));
                                                ui.close();
                                            }
                                        }
                                    });
                                }
                                if resp.clicked() && !badge_clicked {
                                    this.selected_column = col.name.clone();
                                    if ui.input(|i| i.modifiers.ctrl || i.modifiers.command) {
                                        if !this.selected_columns.remove(&col.name) {
                                            this.selected_columns.insert(col.name.clone());
                                        }
                                    } else {
                                        this.selected_columns = HashSet::from([col.name.clone()]);
                                    }
                                }
                                if resp.secondary_clicked() && !is_sel {
                                    this.selected_column = col.name.clone();
                                    this.selected_columns = HashSet::from([col.name.clone()]);
                                }
                                resp.context_menu(|ui| {
                                    let names = this.menu_columns();
                                    let mut command = None;
                                    ui.add_enabled_ui(!this.busy, |ui| {
                                        command = crate::column_menu::header_menu(
                                            ui,
                                            &this.snapshot,
                                            &names,
                                            &mut this.column_menu_filter,
                                        );
                                    });
                                    if let Some(command) = command {
                                        let ctx = ui.ctx().clone();
                                        this.run_menu(command, &ctx);
                                    }
                                });
                            });
                        };

                        for item in items {
                            match item {
                                SidebarColItem::Single(col) => {
                                    if filter_q.is_empty() || col.name.to_lowercase().contains(&filter_q) {
                                        draw_col_row(self, ui, &col);
                                    }
                                }
                                SidebarColItem::Group(gname, members) => {
                                    let filtered_members: Vec<&Column> = members
                                        .iter()
                                        .filter(|c| filter_q.is_empty() || c.name.to_lowercase().contains(&filter_q))
                                        .collect();
                                    if filtered_members.is_empty() && !gname.to_lowercase().contains(&filter_q) {
                                        continue;
                                    }
                                    let sel_cnt = members
                                        .iter()
                                        .filter(|c| self.selected_column == c.name || self.selected_columns.contains(&c.name))
                                        .count();
                                    let hdr = format!("{gname} ({}/{sel_cnt})", members.len());
                                    let default_open = !filter_q.is_empty() || members.len() <= 20;
                                    egui::CollapsingHeader::new(hdr)
                                        .id_salt(("col_grp", table_gen, &gname, !filter_q.is_empty()))
                                        .default_open(default_open)
                                        .show(ui, |ui| {
                                            let show_list: Vec<&Column> = if filtered_members.is_empty() {
                                                members.iter().collect()
                                            } else {
                                                filtered_members
                                            };
                                            for col in show_list {
                                                draw_col_row(self, ui, col);
                                            }
                                        });
                                }
                            }
                        }
                        if let Some(cname) = open_formula_for {
                            self.selected_column = cname.clone();
                            self.selected_columns = HashSet::from([cname]);
                            self.open_formula_editor();
                        }
                        if let Some((cname, act)) = pending_col_prop {
                            self.selected_column = cname.clone();
                            self.selected_columns = HashSet::from([cname]);
                            self.apply_column_action(act);
                        }
                    });
            });
        let divider = egui::Rect::from_center_size(
            scripts_panel.response.rect.center_bottom(),
            egui::vec2(split_bounds.width(), 6.0),
        );
        let response = ui
            .interact(divider, ui.id().with("scripts_split"), egui::Sense::drag())
            .on_hover_cursor(egui::CursorIcon::ResizeVertical);
        if response.dragged() {
            if let Some(pos) = response.interact_pointer_pos() {
                self.scripts_fraction =
                    ((pos.y - split_bounds.top()) / split_bounds.height()).clamp(0.1, 0.9);
            }
        }
    }

    fn display_page(&self) -> &Page {
        self.table_filter.as_ref().and_then(|view|view.page.as_ref()).unwrap_or(&self.snapshot.page)
    }
    fn display_index(&self, row: usize) -> Option<usize> {
        if let Some(view) = &self.table_filter { if view.page.is_some() {return view.row_ids.iter().position(|r|*r==row);} }
        row.checked_sub(self.snapshot.page.offset+1)
    }
    fn open_table_filter(&mut self, column: &str) {
        if let Some(view) = &mut self.table_filter { view.add(column); }
        else { self.table_filter=Some(crate::table_filter::TableFilter::new(&self.snapshot,column)); }
    }
    fn open_data_filter(&mut self) {
        if !self.snapshot.loaded { return; }
        if let Some(filter) = &mut self.data_filter { filter.focus = true; filter.hidden = false; filter.minimize = Some(false); filter.used = std::time::Instant::now(); }
        else { self.data_filter = Some(crate::data_filter::DataFilter::new(&self.snapshot)); }
        self.send_next();
    }

    fn data_filter_window(&mut self, ctx: &egui::Context) {
        if self.data_filter.as_ref().is_none_or(|filter| filter.hidden) { return; }
        ctx.show_viewport_immediate(
            egui::ViewportId::from_hash_of("data_filter_window"),
            egui::ViewportBuilder::default()
                .with_icon(crate::icons::application_icon())
                .with_app_id("org.qingfeng.QingFeng")
                .with_title(crate::data_filter::DataFilter::title(&self.snapshot))
                .with_inner_size([320.0, 600.0])
                .with_min_inner_size([240.0, 300.0])
                .with_window_level(if self.data_filter.as_ref().is_some_and(|filter| filter.floating) {
                    egui::WindowLevel::AlwaysOnTop } else { egui::WindowLevel::Normal }),
            |child, _class| self.data_filter_surface(child),
        );
    }

    fn data_filter_surface(&mut self, ctx: &egui::Context) {
        let Some(mut filter) = self.data_filter.take() else { return; };
        if filter.generation != self.snapshot.table_generation || !self.snapshot.loaded { return; }
        let mut request = None;
        let blocked = self.confirm_replace.is_some() || self.after_save.is_some();
        if let Some(minimized) = filter.minimize.take() {
            ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(minimized));
        }
        filter.minimized = ctx.input(|input| input.viewport().minimized).unwrap_or(false);
        if filter.focus {
            ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
            filter.focus = false;
        }
        let focused = ctx.input(|input| input.focused);
        if focused && !filter.focused { filter.used = std::time::Instant::now(); }
        filter.focused = focused;
        if ctx.input(|input| input.viewport().close_requested()) {
            // Do not drop the window or optional restore baseline until
            // Julia confirms Close. An error leaves its controls usable.
            ctx.send_viewport_cmd(egui::ViewportCommand::CancelClose);
            if !blocked { filter.request_close(); }
        }
        egui::CentralPanel::default().show(ctx, |ui| {
            ui.add_enabled_ui(!blocked, |ui| {
                request = filter.show(ui, &self.snapshot, self.busy || !self.online() || blocked);
            });
        });
        if filter.is_updating() || self.busy { ctx.request_repaint_after(Duration::from_millis(50)); }
        for action in filter.actions.drain(..) {
            match action {
                crate::data_filter::Action::Copy(text) => ctx.copy_text(text),
                crate::data_filter::Action::ScriptWindow(text) => { self.scripts.new_document(ScriptLanguage::Jsl, text); }
            }
        }
        self.data_filter = Some(filter);
        if let Some(request) = request { self.submit(request); }
    }
    fn open_row_editor(&mut self, row: usize) {
        if row == 0 || row > self.snapshot.page.total {return;}
        let editor = crate::row_editor::RowEditor::new(&self.snapshot,row);
        let request = editor.read_request();
        self.modal_view=self.tab;
        self.row_editor=Some(editor);
        self.select_cell(row,self.selected_cell.map_or(0,|(_,c)|c));
        self.submit(request);
    }

    fn open_row_statistics(&mut self) {
        self.modal_view = self.tab;
        let mut selected = self.selected_columns.clone();
        if selected.is_empty() && !self.selected_column.is_empty() { selected.insert(self.selected_column.clone()); }
        self.row_statistics = Some(crate::row_statistics::RowStatistics::new(&self.snapshot, &selected));
    }

    fn summary_query(&self) -> Value {
        let terms: Vec<_> = self.table_filter.as_ref().into_iter().flat_map(|view| &view.terms)
            .map(|term| native!({"column":term.column,"values":term.values})).collect();
        native!({"op":"table_summary", "table_generation":self.snapshot.table_generation,
            "terms":terms,"join":self.table_filter.as_ref().map_or("and", |v|v.join.as_str()),
            "invert":self.table_filter.as_ref().is_some_and(|v|v.invert),
            "track_selection":self.header_summary.track_selection,"include_excluded":self.header_summary.include_excluded})
    }

    fn summary_controls(&mut self, ui: &mut Ui) {
        let graphs = ui.checkbox(&mut self.show_graphs,t("Show Header Graphs","显示标题图形")).changed();
        let stats = ui.checkbox(&mut self.show_stats,t("Show Header Statistics","显示标题统计量")).changed();
        if graphs || stats {
            self.prefs.show_column_stats = self.show_stats;
            self.prefs.show_header_graphs = self.show_graphs;
            if let Err(error) = self.persist_preferences() { self.error = error; }
        }
        ui.checkbox(&mut self.header_summary.track_selection,t("Track Row Selection","跟踪行选择"))
            .on_hover_text(t("Only selected rows; no selection gives an empty summary.","仅统计选定行；未选行时统计范围为空。"));
        ui.checkbox(&mut self.header_summary.include_excluded,t("Include Excluded Rows","包括已排除行"));
        ui.weak(t("Scope: current filter view, including hidden rows.","范围：当前过滤视图，包括隐藏行。"));
        if self.snapshot.loaded && menu(ui,t("Row Statistics...","行统计..."),"") { self.open_row_statistics(); }
    }
    fn select_cell(&mut self, row: usize, ci: usize) {
        self.last_row_click=None;
        self.selected_columns.clear();
        self.header_drag=None;
        self.column_anchor=None;
        self.selected_cell = Some((row, ci));
        self.grid_scroll_to = Some(row);
        if let Some(col) = self.snapshot.columns.get(ci) {
            self.selected_column = col.name.clone();
        }
    }

    fn append_entry_column(&mut self, row: usize, column_count: usize, grow_rows: bool) {
        // An absolute target is safe even when two clicks arrive before the
        // engine replies. submit() validates the current cell draft first.
        self.submit(native!({"op":"ensure_columns", "count":column_count, "entry_row":row,"grow_rows":grow_rows,
            "locale":if crate::i18n::current_locale() == crate::i18n::Locale::English {"en"} else {"zh-CN"}}));
    }

    fn header_drag_at(&mut self, ui: &Ui, response: &egui::Response, columns: bool, index: usize) {
        if !ui.is_enabled() {
            return;
        }
        if response.drag_started_by(egui::PointerButton::Primary) {
            self.header_drag = Some(HeaderDrag {
                columns,
                first: index,
                last: index,
                additive: ui.input(|i| i.modifiers.ctrl || i.modifiers.command),
            });
        }
        if let Some(drag) = self.header_drag.as_mut().filter(|d| d.columns == columns) {
            if let Some(pos) = ui.input(|i| i.pointer.latest_pos()) {
                let rect = response.rect.intersect(ui.clip_rect());
                if (columns && pos.x >= rect.left() && pos.x <= rect.right())
                    || (!columns && pos.y >= rect.top() && pos.y <= rect.bottom())
                {
                    drag.last = index;
                }
            }
        }
    }

    fn column_is_selected(&self, ci: usize) -> bool {
        let selected = self
            .snapshot
            .columns
            .get(ci)
            .is_some_and(|c| self.selected_columns.contains(&c.name));
        match self.header_drag.filter(|d| d.columns) {
            Some(d) => d.contains(ci) || (d.additive && selected),
            None => selected,
        }
    }

    fn row_is_selected(&self, row: usize) -> bool {
        let selected = self.display_index(row)
            .and_then(|i| self.display_page().states.get(i))
            .is_some_and(|s| s.contains('S'));
        match self.header_drag.filter(|d| !d.columns) {
            Some(d) => d.contains(row) || (d.additive && selected),
            None => selected,
        }
    }

    fn select_column_header(&mut self, ci: usize, modifiers: egui::Modifiers) {
        self.selected_cell=None;
        self.last_row_click=None;
        if !modifiers.ctrl && !modifiers.command {
            self.selected_columns.clear();
        }
        if modifiers.shift {
            let anchor = self.column_anchor.unwrap_or(ci);
            for index in anchor.min(ci)..=anchor.max(ci) {
                if let Some(col) = self.snapshot.columns.get(index) {
                    self.selected_columns.insert(col.name.clone());
                }
            }
        } else {
            let name = self.snapshot.columns[ci].name.clone();
            if !self.selected_columns.remove(&name) {
                self.selected_columns.insert(name);
            }
            self.column_anchor = Some(ci);
        }
        self.selected_column = self.snapshot.columns[ci].name.clone();
    }

    fn grid_next_row(&self, row: usize, forward: bool) -> usize {
        if let Some(view)=&self.table_filter {
            if let Some(index)=view.row_ids.iter().position(|r|*r==row) {
                return view.row_ids.get(if forward {index+1}else{index.saturating_sub(1)}).copied().unwrap_or(row);
            }
            return row;
        }
        if forward {row.saturating_add(1)}else{row.saturating_sub(1).max(1)}
    }
    fn move_to_cell(&mut self, row: usize, ci: usize) {
        self.select_cell(row, ci);
        if self.table_filter.is_some() {return;}
        let page = &self.snapshot.page;
        if row <= page.total && (row <= page.offset || row > page.offset + page.rows.len()) {
            let limit = page.limit.max(1);
            self.submit(native!({"op":"page", "offset":(row - 1) / limit * limit}));
        }
    }

    fn restore_cell_edit(&mut self) {
        self.after_edit = None;
        if let Some(mut edit) = self.submitted_edit.take() {
            edit.focus = true;
            if let Some(ci) = self
                .snapshot
                .columns
                .iter()
                .position(|c| c.name == edit.column)
            {
                self.select_cell(edit.row, ci);
            }
            self.edit = Some(edit);
        }
    }

    fn start_cell_edit(&mut self, row: usize, ci: usize, replacement: Option<String>) {
        let Some(col) = self.snapshot.columns.get(ci) else {
            return;
        };
        if !col.editable {
            return;
        }
        let value = replacement.unwrap_or_else(|| {
            self.display_index(row)
                .and_then(|i| self.display_page().rows.get(i))
                .and_then(|r| r.get(ci))
                .cloned()
                .unwrap_or_default()
        });
        self.edit = Some(EditCell {
            row,
            column: col.name.clone(),
            value,
            focus: true,
        });
        self.select_cell(row, ci);
    }

    fn commit_cell_edit(&mut self, next: Option<(usize, usize, bool)>) {
        if let Some(edit) = &self.edit {
            self.after_edit = next;
            self.submit(edit.request());
        }
    }

    fn grid_keyboard(&mut self, ctx: &egui::Context) {
        if self.busy || self.edit.is_some() || ctx.wants_keyboard_input() {
            return;
        }
        for (modifiers,letter,action,key) in [(egui::Modifiers::COMMAND | egui::Modifiers::SHIFT,egui::Key::Z,"redo","can_redo"),
            (egui::Modifiers::COMMAND,egui::Key::Y,"redo","can_redo"),
            (egui::Modifiers::COMMAND,egui::Key::Z,"undo","can_undo")] {
            if self.snapshot.table_options[key]==true && ctx.input_mut(|i|i.consume_key(modifiers,letter)) {
                self.submit(native!({"op":"table_options","action":action,"table_generation":self.snapshot.table_generation}));return;
            }
        }
        let Some((row, ci)) = self.selected_cell else {
            return;
        };
        let mut typed = String::new();
        ctx.input_mut(|input| {
            let text_allowed =
                !input.modifiers.ctrl && !input.modifiers.command && !input.modifiers.alt;
            input.events.retain(|event| match event {
                egui::Event::Text(text) if text_allowed => {
                    typed.push_str(text);
                    false
                }
                egui::Event::Paste(text) => {
                    typed.push_str(text);
                    false
                }
                _ => true,
            });
        });
        if !typed.is_empty() {
            self.start_cell_edit(row, ci, Some(typed));
            return;
        }
        let pressed = |key| ctx.input_mut(|i| i.consume_key(egui::Modifiers::NONE, key));
        if pressed(egui::Key::F2) || pressed(egui::Key::Enter) {
            self.start_cell_edit(row, ci, None);
        } else if pressed(egui::Key::ArrowDown) {
            self.move_to_cell(
                self.grid_next_row(row,true)
                    .min(self.snapshot.page.total.saturating_add(1).max(row)),
                ci,
            );
        } else if pressed(egui::Key::ArrowUp) {
            self.move_to_cell(self.grid_next_row(row,false), ci);
        } else if pressed(egui::Key::ArrowLeft) {
            let visible=crate::column_menu::visible_indices(&self.snapshot);
            let current=visible.iter().position(|i|*i==ci).unwrap_or(0);
            if let Some(&column)=visible.get(current.saturating_sub(1)) {self.select_cell(row,column);}
        } else if pressed(egui::Key::ArrowRight) {
            let visible=crate::column_menu::visible_indices(&self.snapshot);
            let current=visible.iter().position(|i|*i==ci).unwrap_or(0);
            if let Some(&column)=visible.get((current+1).min(visible.len().saturating_sub(1))) {self.select_cell(row,column);}
        }
    }

    fn parse_hex_color(hex: &str) -> Option<Color32> {
        let s = hex.trim().strip_prefix('#')?;
        if s.len() != 6 { return None; }
        let r = u8::from_str_radix(&s[0..2], 16).ok()?;
        let g = u8::from_str_radix(&s[2..4], 16).ok()?;
        let b = u8::from_str_radix(&s[4..6], 16).ok()?;
        Some(Color32::from_rgb(r, g, b))
    }

    fn grid_cell(
        &mut self,
        ui: &mut Ui,
        row: usize,
        ci: usize,
        col: &Column,
        value: &str,
        accessible: bool,
        actions: &mut Vec<CellAction>,
        commands: &mut Vec<Value>,
    ) {
        paint_grid_cell(ui, false, false);
        if !accessible {
            return;
        }
        let rect = ui.max_rect().shrink(1.0);
        let ccolors = &self.snapshot.column_options["cell_colors"];
        let cell_key = format!("{row}:{}", col.name);
        let col_key = format!("*:{}", col.name);
        if let Some(tint) = ccolors[cell_key.as_str()]
            .as_str()
            .or_else(|| ccolors[col_key.as_str()].as_str())
            .and_then(Self::parse_hex_color)
        {
            ui.painter().rect_filled(rect, 0.0, tint);
        }
        if self.row_is_selected(row) || self.column_is_selected(ci) || self.cell_in_range(row, ci) {
            ui.painter()
                .rect_filled(rect, 0.0, Color32::from_rgba_unmultiplied(170, 216, 228, 175));
        }
        let selected = self.selected_cell == Some((row, ci));
        if selected {
            ui.painter().rect_filled(rect, 0.0, Color32::from_gray(198));
            ui.painter().rect_stroke(
                rect,
                0.0,
                egui::Stroke::new(1.0_f32, TABLE_TEAL),
                egui::StrokeKind::Inside,
            );
        }
        let editing = self
            .edit
            .as_ref()
            .is_some_and(|e| e.row == row && e.column == col.name);
        if editing {
            let enter = ui.input(|i| i.key_pressed(egui::Key::Enter));
            let tab = ui.input_mut(|i| i.consume_key(egui::Modifiers::NONE, egui::Key::Tab));
            let escape = ui.input(|i| i.key_pressed(egui::Key::Escape));
            let edit = self.edit.as_mut().unwrap();
            let response = ui.put(
                rect,
                egui::TextEdit::singleline(&mut edit.value)
                    .lock_focus(true)
                    .id(egui::Id::new((
                        "cell_editor",
                        self.snapshot.table_generation,
                        row,
                        ci,
                    )))
                    .desired_width(rect.width())
                    .margin(egui::vec2(3.0, 1.0)),
            );
            let menu_open = crate::text_menu::attach(&response, &mut edit.value, true);
            if edit.focus {
                response.request_focus();
                edit.focus = false;
            }
            if ui.is_enabled() {
                if escape {
                    actions.push(CellAction::Cancel);
                } else if enter {
                    actions.push(CellAction::Commit(Some((self.grid_next_row(row,true), ci))));
                } else if tab {
                    let visible=crate::column_menu::visible_indices(&self.snapshot);
                    let position=visible.iter().position(|index|*index==ci).unwrap_or(0);
                    let next = if ui.input(|i| i.modifiers.shift) {
                        if position>0 {(row,visible[position-1])}
                        else {(self.grid_next_row(row,false),visible.last().copied().unwrap_or(ci))}
                    } else if position+1<visible.len() {(row,visible[position+1])}
                    else {(self.grid_next_row(row,true),visible.first().copied().unwrap_or(ci))};
                    actions.push(CellAction::Commit(Some(next)));
                } else if response.lost_focus() && !menu_open {
                    actions.push(CellAction::Commit(None));
                }
            }
        } else {
            let response = ui.interact(rect, ui.id().with(("cell", row, ci)), egui::Sense::click_and_drag())
                .on_hover_text(value);
            // Long Float64 strings can clip their sign when right-aligned.
            // Compact the display only; editing and copying keep the raw value.
            let format=self.snapshot.column_options["attributes"][col.name.as_str()]["format"].as_str().unwrap_or("");
            let display = if let Some(places)=format.strip_prefix("Fixed Dec ").and_then(|v|v.parse::<usize>().ok()).filter(|p|*p<=12) {
                value.parse::<f64>().ok().map(|v|std::borrow::Cow::Owned(format!("{v:.places$}")))
                    .unwrap_or_else(||crate::table_layout::display_cell(value,col.data_type=="Numeric"))
            } else {crate::table_layout::display_cell(value, col.data_type == "Numeric")};
            let (pos, align) = if col.data_type == "Numeric" {
                (
                    rect.right_center() - egui::vec2(5.0, 0.0),
                    egui::Align2::RIGHT_CENTER,
                )
            } else {
                (
                    rect.left_center() + egui::vec2(4.0, 0.0),
                    egui::Align2::LEFT_CENTER,
                )
            };
            ui.painter().text(
                pos,
                align,
                display.as_ref(),
                egui::TextStyle::Body.resolve(ui.style()),
                ui.visuals().text_color(),
            );
            if response.drag_started_by(egui::PointerButton::Primary) {
                self.cell_range = Some(((row, ci), (row, ci)));
                self.cell_dragging = true;
                actions.push(CellAction::Select(row, ci));
            }
            if self.cell_dragging && ui.rect_contains_pointer(rect) {
                if let Some((anchor, _)) = self.cell_range {
                    self.cell_range = Some((anchor, (row, ci)));
                }
            }
            if response.clicked() {
                if ui.input(|i| i.modifiers.shift) {
                    let anchor = self.selected_cell.unwrap_or((row, ci));
                    self.cell_range = Some((anchor, (row, ci)));
                } else {
                    self.cell_range = Some(((row, ci), (row, ci)));
                    actions.push(CellAction::Select(row, ci));
                }
            }
            if response.double_clicked() && col.editable {
                self.cell_dragging = false;
                actions.push(CellAction::Start(row, ci));
            }
            response.context_menu(|ui| {
                ui.set_min_width(200.0);
                if menu(ui, t("Select Matching Cells", "选择匹配的单元格"), "") {
                    let cmp = if value.is_empty() { "is_missing" } else { "eq" };
                    commands.push(native!({
                        "op": "row_filter_apply",
                        "table_generation": self.snapshot.table_generation,
                        "column": col.name.clone(),
                        "comparison": cmp,
                        "value": value.to_owned(),
                        "action": "select",
                    }));
                }
                ui.menu_button(t("Color Cells", "为单元格着色"), |ui| {
                    let target_cols = if self.selected_columns.len() > 1 && self.selected_columns.contains(&col.name) {
                        self.selected_columns.iter().cloned().collect::<Vec<_>>()
                    } else {
                        vec![col.name.clone()]
                    };
                    let use_sel_rows = self.row_is_selected(row) && self.snapshot.rows_panel.selected > 1;
                    if ui.button(t("Clear Color", "清除颜色")).clicked() {
                        commands.push(native!({
                            "op": "color_cells",
                            "table_generation": self.snapshot.table_generation,
                            "columns": target_cols.clone(),
                            "row": row,
                            "selected_rows": use_sel_rows,
                            "color": "",
                        }));
                        ui.close();
                    }
                    ui.horizontal_wrapped(|ui| {
                        for (hex, c) in [
                            ("#FFF3B0", Color32::from_rgb(255, 243, 176)),
                            ("#FFD6A5", Color32::from_rgb(255, 214, 165)),
                            ("#FFADAD", Color32::from_rgb(255, 173, 173)),
                            ("#CAFFBF", Color32::from_rgb(202, 255, 191)),
                            ("#9BF6FF", Color32::from_rgb(155, 246, 255)),
                            ("#A0C4FF", Color32::from_rgb(160, 196, 255)),
                            ("#BDB2FF", Color32::from_rgb(189, 178, 255)),
                            ("#FFC6FF", Color32::from_rgb(255, 198, 255)),
                        ] {
                            let (sr, resp) = ui.allocate_exact_size(egui::vec2(20.0, 20.0), egui::Sense::click());
                            ui.painter().rect_filled(sr, 2.0, c);
                            ui.painter().rect_stroke(sr, 2.0, egui::Stroke::new(0.8_f32, Color32::GRAY), egui::StrokeKind::Inside);
                            if resp.clicked() {
                                commands.push(native!({
                                    "op": "color_cells",
                                    "table_generation": self.snapshot.table_generation,
                                    "columns": target_cols.clone(),
                                    "row": row,
                                    "selected_rows": use_sel_rows,
                                    "color": hex,
                                }));
                                ui.close();
                            }
                        }
                    });
                    ui.separator();
                    ui.horizontal(|ui| {
                        ui.color_edit_button_srgb(&mut self.cell_color_rgb);
                        if ui.button(t("Apply Custom", "应用自定义")).clicked() {
                            let [r, g, b] = self.cell_color_rgb;
                            let hex = format!("#{r:02X}{g:02X}{b:02X}");
                            commands.push(native!({
                                "op": "color_cells",
                                "table_generation": self.snapshot.table_generation,
                                "columns": target_cols,
                                "row": row,
                                "selected_rows": use_sel_rows,
                                "color": hex,
                            }));
                            ui.close();
                        }
                    });
                });
                ui.separator();
                if col.editable && menu(ui, t("Cut", "剪切"), "Ctrl+X") {
                    ui.ctx().copy_text(value.to_owned());
                    commands.push(native!({"op":"set_cell","row":row,"column":col.name.clone(),"value":"","grow":false}));
                }
                if menu(ui, t("Copy", "复制"), "Ctrl+C") {
                    ui.ctx().copy_text(value.to_owned());
                }
                if menu(ui, t("Copy With Column Names", "带列名一起复制"), "Ctrl+Shift+C") {
                    ui.ctx().copy_text(format!("{}\n{}", col.name, value));
                }
                if col.editable && menu(ui, t("Clear", "清除"), "") {
                    commands.push(native!({"op":"set_cell","row":row,"column":col.name.clone(),"value":"","grow":false}));
                }
                ui.separator();
                if menu(ui, t("Sort Ascending", "升序排序"), "") {
                    commands.push(native!({"op":"sort_rows","column":col.name.clone(),"descending":false}));
                }
                if menu(ui, t("Sort Descending", "降序排序"), "") {
                    commands.push(native!({"op":"sort_rows","column":col.name.clone(),"descending":true}));
                }
                if col.editable && menu(ui, t("Edit Cell", "编辑单元格"), "F2") {
                    actions.push(CellAction::Start(row, ci));
                }
                if menu(ui, t("Row Editor...", "行编辑器..."), "") {
                    self.open_row_editor(row);
                }
            });
        }
    }

    fn data(&mut self, ui: &mut Ui) {
        if !self.snapshot.loaded {
            return;
        }
        if ui.is_enabled() {
            self.grid_keyboard(ui.ctx());
        }
        let page = self.display_page().clone();
        let filtered = self.table_filter.as_ref().is_some_and(|v|v.page.is_some());
        let row_ids = self.table_filter.as_ref().map(|v|v.row_ids.clone()).unwrap_or_default();
        let columns = self.snapshot.columns.clone();
        let visible=crate::column_menu::visible_indices(&self.snapshot);
        if columns.is_empty() {
            if ui.button(t("New Column...", "新建列...")).clicked() {
                self.modal_view = self.tab;
                self.new_column = Some((String::new(), true));
            }
            return;
        }
        let mut actions = vec![];
        let mut commands = vec![];
        if (self.show_stats || self.show_graphs) && !self.busy && self.edit.is_none() {
            let query = self.summary_query();
            if let Some(request) = self.header_summary.request(query) { commands.push(request); }
        }
        let row_height = ui.text_style_height(&egui::TextStyle::Body).max(16.0) + 9.0;
        let show_header_groups = self.snapshot.table_options["header_groups"] != false
            && visible.iter().any(|&ci| {
                self.snapshot.column_options["attributes"][columns[ci].name.as_str()]["group"]
                    .as_str()
                    .is_some_and(|g| !g.is_empty())
            });
        let show_subgroups = show_header_groups && visible.iter().any(|&index| {
            let attrs = &self.snapshot.column_options["attributes"][columns[index].name.as_str()];
            attrs["group"].as_str().is_some() && attrs["subgroup"].as_str().is_some()
        });
        let show_column_tags = self.snapshot.table_options["header_tags"] != false && visible.iter().any(|&index| {
            self.snapshot.column_options["attributes"][columns[index].name.as_str()]["tags"].as_array().is_some_and(|tags| !tags.is_empty())
        });
        let band_height = if show_header_groups { row_height - 4.0 } else { 0.0 };
        let group_band = if show_subgroups { 2.0 * band_height } else { band_height };
        let title_height = row_height + 5.0 + group_band + if show_column_tags { 14.0 } else { 0.0 };
        let header_height = title_height + crate::table_statistics::extra_height(ui,self.show_graphs,self.show_stats);
        let body_height = (ui.available_height() - header_height).max(1.0);
        let last_page = !filtered && page.offset + page.rows.len() >= page.total;
        let displayed_rows = (page.rows.len() + usize::from(last_page))
            .max(((body_height / row_height).ceil() as usize).min(4096));
        let viewport_left=ui.clip_rect().left();
        let gutter_width=if self.show_stats {TABLE_ROW_GUTTER.max(90.0)} else {TABLE_ROW_GUTTER};
        let frozen_count=visible.iter().take_while(|&&ci| self.snapshot.column_options["attributes"][columns[ci].name.as_str()]["frozen"]==true).count();
        let mut frozen_left=Vec::new();
        let mut frozen_right=viewport_left+gutter_width;
        for &ci in visible.iter().take(frozen_count) {
            frozen_left.push(frozen_right);
            frozen_right+=self.column_widths.get(&columns[ci].name).copied().unwrap_or(TABLE_COLUMN_WIDTH);
        }
        egui::ScrollArea::horizontal().id_salt("spreadsheet_horizontal")
            .scroll_source(egui::scroll_area::ScrollSource { drag: self.pan_tables, ..Default::default() })
            .auto_shrink([false, false]).show(ui, |ui| {
                ui.spacing_mut().item_spacing = egui::Vec2::ZERO;
                // The grid paints its own borders. TableBuilder's resize
                // guides otherwise draw through the frozen columns.
                ui.visuals_mut().widgets.noninteractive.bg_stroke=egui::Stroke::NONE;
                let table_salt = ("spreadsheet_grid_v3", self.snapshot.table_generation, visible.clone());
                let table_id = ui.id().with(egui::Id::new(&table_salt));
                let mut fit_column = None;
                for (display_index, &ci) in visible.iter().enumerate() {
                    let col=&columns[ci];
                    if crate::table_layout::header_boundary_double_clicked(ui, table_id, display_index + 1, header_height) {
                        fit_column = Some(col.clone());
                    }
                }
                if let Some(col) = fit_column {
                    // If multiple columns are selected and this column is among them,
                    // auto-fit every selected column in table order.
                    let targets: Vec<Column> = if self.selected_columns.len() > 1 && self.selected_columns.contains(&col.name) {
                        columns.iter().filter(|c| self.selected_columns.contains(&c.name)).cloned().collect()
                    } else {
                        vec![col]
                    };
                    if !filtered && page.offset == 0 && page.rows.len() == page.total {
                        for tcol in targets {
                            if let Some(ci) = columns.iter().position(|c| c.name == tcol.name) {
                                let width = crate::table_layout::fit_values(
                                    ui.ctx(),
                                    crate::table_layout::fit_header(ui.ctx(), &tcol.name),
                                    page.rows.iter().filter_map(|row| row.get(ci)).map(String::as_str),
                                    tcol.data_type == "Numeric",
                                );
                                self.column_width_apply.insert(tcol.name, width);
                            }
                        }
                    } else if self.column_autofit.is_none() {
                        let mut iter = targets.into_iter();
                        if let Some(first) = iter.next() {
                            self.column_autofit_queue.clear();
                            for rest in iter {
                                self.column_autofit_queue.push_back((rest.name, rest.data_type == "Numeric"));
                            }
                            let fit = crate::table_layout::ColumnAutoFit::new(
                                ui.ctx(), first.name, self.snapshot.table_generation, first.data_type == "Numeric");
                            commands.push(fit.request());
                            self.column_autofit = Some(fit);
                        }
                    }
                }
                let header_painter = ui.painter().clone();
                let group_font = egui::TextStyle::Body.resolve(ui.style());
                let mut table = TableBuilder::new(ui)
                    .id_salt(table_salt)
                    .striped(false).resizable(true).auto_shrink([false,false])
                    .drag_to_scroll(self.pan_tables).min_scrolled_height(0.0).max_scroll_height(body_height)
                    .cell_layout(egui::Layout::left_to_right(egui::Align::Center))
                    .column(GridColumn::exact(if self.show_stats {TABLE_ROW_GUTTER.max(90.0)} else {TABLE_ROW_GUTTER}).resizable(false));
                for &ci in &visible {
                    let col=&columns[ci];
                    // egui discards its widths when the column count changes.
                    // Carry the existing widths into the new table geometry.
                    let width = self.column_widths.get(&col.name).copied().unwrap_or(TABLE_COLUMN_WIDTH);
                    table = table.column(if let Some(fitted) = self.column_width_apply.remove(&col.name) {
                        // Pin for this frame to update egui's persisted width;
                        // ordinary manual resizing resumes on the next frame.
                        GridColumn::exact(fitted).resizable(true)
                    } else { GridColumn::initial(width).at_least(55.0).clip(true) });
                }
                table = table.column(GridColumn::remainder().clip(true).resizable(false));
                if let Some(row) = self.grid_scroll_to {
                    if let Some(index) = self.display_index(row).filter(|index|*index<displayed_rows) {
                        self.grid_scroll_to = None;
                        table = table.scroll_to_row(index, None);
                    }
                }
                let mut group_spans: Vec<(String, egui::Rect)> = Vec::new();
                let mut subgroup_spans: Vec<(String, egui::Rect)> = Vec::new();
                table.header(header_height, |mut header| {
                    header.col(|ui| {crate::column_menu::cell_ui(ui,viewport_left,true,frozen_right,|ui| {
                        paint_grid_cell(ui,true,false);
                        let full = ui.max_rect();
                        let corner = egui::Rect::from_min_max(full.min,egui::pos2(full.right(),full.top()+title_height+
                            if self.show_graphs {crate::table_statistics::graph_height(ui)} else {0.0}));
                        if self.show_stats {crate::table_statistics::labels(ui,egui::Rect::from_min_max(corner.left_bottom(),full.max));}
                        if self.show_stats && self.show_graphs {crate::table_statistics::divider(ui,full,corner.bottom());}
                        let response = ui.interact(corner,ui.id().with("table_summary_menu"),egui::Sense::click());
                        let controls = crate::table_corner::show(ui,corner,title_height,self.show_stats,self.show_graphs,self.show_table_sidebar);
                        if controls.statistics.clicked() { self.show_stats = !self.show_stats; }
                        if controls.graphs.clicked() { self.show_graphs = !self.show_graphs; }
                        if controls.sidebar.clicked() { self.show_table_sidebar = !self.show_table_sidebar; }
                        if controls.statistics.clicked() || controls.graphs.clicked() {
                            self.prefs.show_column_stats=self.show_stats; self.prefs.show_header_graphs=self.show_graphs;
                            if let Err(error)=self.persist_preferences() {self.error=error;}
                        }
                        response.context_menu(|ui|self.summary_controls(ui));
                        controls.statistics.context_menu(|ui|self.summary_controls(ui));
                        controls.graphs.context_menu(|ui|self.summary_controls(ui));
                        egui::Popup::menu(&controls.rows).show(|ui| self.rows_menu(ui));
                        egui::Popup::menu(&controls.columns).show(|ui| self.columns_menu(ui));
                        let hint = if !self.header_summary.error.is_empty() {self.header_summary.error.clone()}
                            else if self.header_summary.data["limited"] == true {t("Header summaries are disabled above 1,000,000 rows.","超过 1,000,000 行时不计算标题汇总。").into()}
                            else {format!("{}\n{}: {}",t("Σ: statistics. Bars: graphs. Triangle: left panel. Right-click: options.","Σ：统计量；柱状图：图形；三角形：左面板。右键设置。"),t("Rows in summary","统计范围行数"),self.header_summary.data["rows"])};
                        response.on_hover_text(hint);
                    });});
                    for (display_index,&ci) in visible.iter().enumerate() {
                        let col=&columns[ci];
                        header.col(|ui| {crate::column_menu::cell_ui(ui,frozen_left.get(display_index).copied().unwrap_or(0.0),display_index<frozen_count,frozen_right,|ui| {
                            paint_grid_cell(ui, true, false);
                            let full = ui.max_rect();
                            let title_full = egui::Rect::from_min_size(full.min, egui::vec2(full.width(), title_height));
                            let rect = egui::Rect::from_min_max(
                                egui::pos2(full.left(), full.top() + group_band),
                                egui::pos2(full.right(), full.top() + title_height),
                            );
                            if show_header_groups && let Some(name) = self.snapshot.column_options["attributes"][col.name.as_str()]["group"]
                                .as_str().filter(|name| !name.is_empty())
                            {
                                let subgroup = self.snapshot.column_options["attributes"][col.name.as_str()]["subgroup"].as_str();
                                for (caption, top, spans) in [(Some(name), full.top(), &mut group_spans),
                                    (subgroup, full.top() + band_height, &mut subgroup_spans)] {
                                    let Some(name) = caption else { continue; };
                                    let cell = egui::Rect::from_min_size(egui::pos2(full.left(), top), egui::vec2(full.width(), band_height))
                                        .intersect(ui.clip_rect()).intersect(header_painter.clip_rect());
                                    if !cell.is_positive() { continue; }
                                    match spans.last_mut() {
                                        Some((previous, span)) if previous.as_str() == name && (span.right() - cell.left()).abs() < 0.5 => {
                                            span.max.x = cell.right();
                                        }
                                        _ => spans.push((name.to_owned(), cell)),
                                    }
                                }
                            }
                            if self.show_stats || self.show_graphs {
                                let data = if self.header_summary.data_query == self.summary_query() && self.header_summary.error.is_empty() {
                                    self.header_summary.column(&col.name)
                                } else { &Value::Null };
                                if let Some(bar_click) = crate::table_statistics::paint(ui,egui::Rect::from_min_max(title_full.left_bottom(),full.max),data,self.show_graphs,self.show_stats) {
                                    let add = ui.input(|i| i.modifiers.ctrl || i.modifiers.command);
                                    let req = match bar_click {
                                        crate::table_statistics::BarClick::Continuous { low, high, is_top } => native!({
                                            "op": "select_summary_bar",
                                            "table_generation": self.snapshot.table_generation,
                                            "column": col.name.clone(),
                                            "kind": "continuous",
                                            "low": low,
                                            "high": high,
                                            "is_top": is_top,
                                            "add": add,
                                        }),
                                        crate::table_statistics::BarClick::Categorical { label } => native!({
                                            "op": "select_summary_bar",
                                            "table_generation": self.snapshot.table_generation,
                                            "column": col.name.clone(),
                                            "kind": "categorical",
                                            "label": label,
                                            "add": add,
                                        }),
                                    };
                                    commands.push(req);
                                }
                            }
                            let prev_width = self.column_widths.get(&col.name).copied();
                            self.column_widths.insert(col.name.clone(), rect.width());
                            // Batch column resize: when multiple columns are selected and this
                            // column's right border is dragged, apply the new width to all selected columns.
                            if let Some(prev_w) = prev_width {
                                if (rect.width() - prev_w).abs() > 0.5
                                    && self.selected_columns.len() > 1
                                    && self.selected_columns.contains(&col.name)
                                    && crate::table_layout::header_boundary_dragged(ui, table_id, display_index + 1)
                                {
                                    let new_w = rect.width().clamp(crate::table_layout::AUTO_WIDTH_MIN, crate::table_layout::AUTO_WIDTH_MAX);
                                    for other in &self.selected_columns {
                                        if other != &col.name {
                                            self.column_width_apply.insert(other.clone(), new_w);
                                        }
                                    }
                                    ui.ctx().request_repaint();
                                }
                            }
                            if self.grid_scroll_column.as_deref()==Some(col.name.as_str()) {
                                self.grid_scroll_column=None;
                                if display_index>=frozen_count {ui.scroll_to_rect(rect,Some(egui::Align::Center));}
                            }
                            let selected = self.column_is_selected(ci) || (self.selected_columns.is_empty() && self.header_drag.is_none() && self.selected_column == col.name);
                            let renaming_here = self.inline_col_rename.as_ref().is_some_and(|(old, _, _)| old == &col.name);
                            if selected && !renaming_here { ui.painter().rect_filled(rect, 0.0, TABLE_TEAL); }
                            if renaming_here {
                                let enter = ui.input(|i| i.key_pressed(egui::Key::Enter));
                                let esc = ui.input(|i| i.key_pressed(egui::Key::Escape));
                                let (old_name, draft, req_focus) = self.inline_col_rename.as_mut().unwrap();
                                let edit_rect = rect.shrink2(egui::vec2(3.0, 2.0));
                                let resp = ui.put(
                                    edit_rect,
                                    egui::TextEdit::singleline(draft)
                                        .id(egui::Id::new(("inline_col_rename", &*old_name)))
                                        .desired_width(edit_rect.width()),
                                );
                                let menu_open = crate::text_menu::attach(&resp, draft, true);
                                if *req_focus {
                                    resp.request_focus();
                                    *req_focus = false;
                                }
                                if esc {
                                    self.inline_col_rename = None;
                                } else if enter || (resp.lost_focus() && !menu_open) {
                                    let old_s = old_name.clone();
                                    let new_s = draft.trim().to_owned();
                                    self.inline_col_rename = None;
                                    if !new_s.is_empty() && new_s != old_s {
                                        commands.push(native!({"op": "rename_column", "old": old_s, "new": new_s}));
                                    }
                                }
                            } else {
                            ui.painter().text(egui::pos2(rect.center().x, rect.bottom()-14.0), egui::Align2::CENTER_CENTER,
                                &col.name, egui::TextStyle::Body.resolve(ui.style()), if selected {Color32::WHITE} else {Color32::BLACK});
                            let attrs=&self.snapshot.column_options["attributes"][col.name.as_str()];
                            let mut tags=String::new();
                            if self.snapshot.table_options["header_tags"]!=false {
                                if let Some(labels) = attrs["tags"].as_array() {
                                    tags.push_str(&labels.iter().filter_map(Value::as_str).collect::<Vec<_>>().join(", "));
                                }
                                for (key,label) in [("label","L"),("frozen","▣"),("excluded","E"),("marker","M")] {
                                    if attrs[key]==true {tags.push_str(label);tags.push(' ');}
                                }
                                if let Some(role)=attrs["role"].as_str().filter(|r|*r!="none") {tags.push_str(role);}
                            }
                            if !tags.is_empty() {ui.painter().text(rect.left_top()+egui::vec2(3.0,1.0),egui::Align2::LEFT_TOP,tags,
                                egui::TextStyle::Small.resolve(ui.style()),if selected{Color32::WHITE}else{BLUE});}
                            let show_funnel = self.snapshot.table_options["filter_icons"]!=false && (selected || self.table_filter.as_ref().is_some_and(|view|view.terms.iter().any(|term|term.column==col.name)));
                            let funnel_rect = egui::Rect::from_min_size(egui::pos2(rect.right()-20.0,rect.top()+1.0),egui::vec2(16.0,14.0));
                            let mut hit_rect=rect.shrink2(egui::vec2(3.0,0.0));
                            if show_funnel {
                                hit_rect.max.x=funnel_rect.left();
                                let active=self.table_filter.as_ref().is_some_and(|view|view.terms.iter().any(|term|term.column==col.name));
                                if crate::table_filter::funnel(ui,funnel_rect,active).clicked() {self.open_table_filter(&col.name);}
                            }
                            let response = ui.interact(hit_rect, ui.id().with(&col.name), egui::Sense::click_and_drag());
                            self.header_drag_at(ui, &response, true, ci);
                            if response.double_clicked() {
                                self.inline_col_rename = Some((col.name.clone(), col.name.clone(), true));
                            } else if response.clicked() {
                                let mods = ui.input(|i| i.modifiers);
                                if selected && !mods.shift && !mods.ctrl && !mods.command && self.selected_columns.len() <= 1 {
                                    self.inline_col_rename = Some((col.name.clone(), col.name.clone(), true));
                                } else {
                                    self.select_column_header(ci, mods);
                                }
                            }
                            if response.secondary_clicked() {
                                let selected = self.selected_columns.contains(&col.name)
                                    || self.selected_columns.is_empty() && self.selected_column == col.name;
                                if !selected {
                                    self.select_column_header(ci, egui::Modifiers::NONE);
                                }
                            }
                            response.context_menu(|ui| {
                                let names = self.menu_columns();
                                let mut command = None;
                                ui.add_enabled_ui(!self.busy, |ui| {
                                    command = crate::column_menu::header_menu(
                                        ui,
                                        &self.snapshot,
                                        &names,
                                        &mut self.column_menu_filter,
                                    );
                                });
                                if let Some(command) = command {
                                    let ctx = ui.ctx().clone();
                                    self.run_menu(command, &ctx);
                                }
                            });
                            }
                        });});
                    }
                    let border = egui::Stroke::new(1.0_f32, Color32::from_gray(190));
                    for (name, span) in group_spans.into_iter().chain(subgroup_spans) {
                        let painter = header_painter.with_clip_rect(span);
                        painter.rect_filled(span, 0.0, Color32::from_gray(245));
                        painter.hline(span.x_range(), span.bottom() - 0.5, border);
                        painter.vline(span.right() - 0.5, span.y_range(), border);
                        if span.width() > 20.0 {
                            painter.text(span.center(), egui::Align2::CENTER_CENTER, name, group_font.clone(), Color32::from_gray(35));
                        }
                    }
                    header.col(|ui| {
                        let mut clip=ui.clip_rect();clip.min.x=clip.min.x.max(frozen_right);ui.set_clip_rect(clip);
                        paint_grid_cell(ui,true,true);
                        if self.show_stats && self.show_graphs {
                            let full=ui.max_rect();
                            crate::table_statistics::divider(ui,full,full.top()+title_height+crate::table_statistics::graph_height(ui));
                        }
                        let response = ui.interact(ui.max_rect(), ui.id().with("new_column_header"), egui::Sense::click());
                        if response.clicked() {
                            if let Some(pos) = response.interact_pointer_pos() {
                                actions.push(CellAction::AddColumn(self.selected_cell.map_or(1, |c|c.0),
                                    entry_column_at(ui.max_rect(), pos, columns.len()), false));
                            }
                        }
                        response.on_hover_text(t("Click to add columns up to this position", "单击补齐到此位置的所有列"));
                    });
                }).body(|body| {
                    body.rows(row_height, displayed_rows, |mut row| {
                        let index=row.index(); let absolute=if filtered {row_ids.get(index).copied().unwrap_or(0)}else{page.offset+index+1};
                        let real=index<page.rows.len();
                        let state=page.states.get(index).map(String::as_str).unwrap_or("");
                        row.col(|ui| {crate::column_menu::cell_ui(ui,viewport_left,true,frozen_right,|ui| {
                            paint_grid_cell(ui,true,false);
                            let rect=ui.max_rect();
                            let selected=self.selected_cell.is_some_and(|(r,_)|r==absolute) || self.row_is_selected(absolute);
                            if selected {ui.painter().rect_filled(rect.shrink(0.5),0.0,TABLE_TEAL);}
                            if real {
                                ui.painter().text(rect.right_center()-egui::vec2(7.0,0.0),egui::Align2::RIGHT_CENTER,
                                    absolute.to_string(),egui::TextStyle::Body.resolve(ui.style()),if selected {Color32::WHITE}else{Color32::BLACK});
                                let color=page.colors.get(index).copied().unwrap_or(0);
                                let marker=page.markers.get(index).copied().unwrap_or(0);
                                // Match reference: selected rows highlight in teal without printing 'S' in the gutter.
                                let state_flags: String = state.chars().filter(|&c| c != 'S').collect();
                                let state_text=format!("{}{}{}",state_flags,if color>0 && marker==0 {"●"}else{""},crate::row_menu::marker(marker));
                                if !state_text.is_empty() {ui.painter().text(rect.left_center()+egui::vec2(6.0,0.0),egui::Align2::LEFT_CENTER,state_text,
                                    egui::TextStyle::Small.resolve(ui.style()),if color>0{crate::row_menu::color(color)}else if selected {Color32::WHITE}else{BLUE});}
                                let response=ui.interact(rect,ui.id().with(absolute),egui::Sense::click_and_drag());
                                self.header_drag_at(ui, &response, false, absolute);
                                // egui counts clicks globally, including a preceding
                                // cell click. Track consecutive clicks on this row.
                                let double_click = response.clicked() && self.last_row_click.is_some_and(|(r,time)|
                                    r==absolute && ui.input(|i| i.time)-time < ui.ctx().options(|o|o.input_options.max_double_click_delay));
                                if response.clicked() {self.last_row_click=Some((absolute,ui.input(|i|i.time)));}
                                if double_click {
                                    self.open_row_editor(absolute);
                                } else if response.clicked() {
                                    if ui.input(|i|i.modifiers.shift) {
                                        commands.push(native!({"op":"select_row_range","first":self.row_anchor.unwrap_or(absolute),"last":absolute,"mode":if ui.input(|i|i.modifiers.ctrl || i.modifiers.command) {"add"}else{"replace"}}));
                                    } else {
                                        self.row_anchor=Some(absolute);
                                        commands.push(native!({"op":"row_state","kind":"select","row":absolute,"on":!state.contains('S')}));
                                    }
                                }
                                let multi_row = state.contains('S') && self.snapshot.rows_panel.selected > 1;
                                response.context_menu(|ui| {
                                    ui.set_min_width(195.0);
                                    let row_req = |action: &str| native!({
                                        "op": "row_menu",
                                        "action": action,
                                        "table_generation": self.snapshot.table_generation,
                                        "row": absolute,
                                        "columns": self.menu_columns(),
                                    });
                                    if menu(ui, t("Hide and Exclude", "隐藏和排除"), "Ctrl+Shift+E") {
                                        if multi_row {
                                            commands.push(row_req("hide_exclude"));
                                        } else {
                                            let on = !(state.contains('H') && state.contains('E'));
                                            commands.push(native!({"op":"row_state","kind":"hide","row":absolute,"on":on}));
                                            commands.push(native!({"op":"row_state","kind":"exclude","row":absolute,"on":on}));
                                        }
                                    }
                                    if menu(ui, t("Exclude / Unexclude", "排除/取消排除"), "Ctrl+E") {
                                        if multi_row {
                                            commands.push(row_req("toggle_exclude"));
                                        } else {
                                            commands.push(native!({"op":"row_state","kind":"exclude","row":absolute,"on":!state.contains('E')}));
                                        }
                                    }
                                    if menu(ui, t("Hide / Unhide", "隐藏/取消隐藏"), "") {
                                        if multi_row {
                                            commands.push(row_req("toggle_hide"));
                                        } else {
                                            commands.push(native!({"op":"row_state","kind":"hide","row":absolute,"on":!state.contains('H')}));
                                        }
                                    }
                                    if menu(ui, t("Label / Unlabel", "添加标签/取消标签"), "") {
                                        if multi_row {
                                            commands.push(row_req("toggle_label"));
                                        } else {
                                            commands.push(native!({"op":"row_state","kind":"label","row":absolute,"on":!state.contains('L')}));
                                        }
                                    }
                                    ui.menu_button(t("Colors", "着色"), |ui| {
                                        if ui.button(t("Default", "默认")).clicked() {
                                            let mut r = row_req("color"); r["value"] = native!(0u64);
                                            commands.push(r); ui.close();
                                        }
                                        ui.horizontal_wrapped(|ui| {
                                            for idx in 1..=12usize {
                                                let (sr, resp) = ui.allocate_exact_size(egui::vec2(18.0, 18.0), egui::Sense::click());
                                                ui.painter().rect_filled(sr, 2.0, crate::row_menu::color(idx));
                                                if resp.clicked() {
                                                    let mut r = row_req("color"); r["value"] = native!(idx);
                                                    commands.push(r); ui.close();
                                                }
                                            }
                                        });
                                    });
                                    ui.menu_button(t("Markers", "标记"), |ui| {
                                        if ui.button(t("Default", "默认")).clicked() {
                                            let mut r = row_req("marker"); r["value"] = native!(0u64);
                                            commands.push(r); ui.close();
                                        }
                                        for idx in 1..=9usize {
                                            if ui.button(format!("{} {idx}", crate::row_menu::marker(idx))).clicked() {
                                                let mut r = row_req("marker"); r["value"] = native!(idx);
                                                commands.push(r); ui.close();
                                            }
                                        }
                                    });
                                    ui.separator();
                                    if menu(ui, t("Select All Rows", "全选行"), "Ctrl+A") {
                                        commands.push(row_req("select_all"));
                                    }
                                    if menu(ui, t("Invert Row Selection", "反选行"), "") {
                                        commands.push(row_req("invert_selection"));
                                    }
                                    if menu(ui, t("Clear Row States", "清除行状态"), "") {
                                        commands.push(row_req("clear_row_states"));
                                    }
                                    ui.separator();
                                    if menu(ui, t("Row Editor...", "行编辑器..."), "") { self.open_row_editor(absolute); }
                                    if menu(ui, t("Add Rows...", "添加行..."), "") {
                                        self.modal_view = self.tab;
                                        self.add_rows = Some(1);
                                    }
                                    let del_label = if multi_row {
                                        t("Delete Selected Rows", "删除选定行")
                                    } else { t("Delete Row", "删除行") };
                                    if menu(ui, del_label, "") { commands.push(native!({"op":"delete_rows","row":absolute})); }
                                });
                            } else if !filtered && absolute > page.total {
                                let response=ui.interact(rect,ui.id().with(("blank_row",absolute)),egui::Sense::click());
                                if response.clicked() {actions.push(CellAction::Select(absolute,0));}
                            }
                        });});
                        for (display_index,&ci) in visible.iter().enumerate() {
                            let col=&columns[ci];
                            row.col(|ui| {crate::column_menu::cell_ui(ui,frozen_left.get(display_index).copied().unwrap_or(0.0),display_index<frozen_count,frozen_right,|ui| {
                                let value=page.rows.get(index).and_then(|r|r.get(ci)).map(String::as_str).unwrap_or("");
                                self.grid_cell(ui,absolute,ci,col,value,real || (!filtered && absolute>page.total),&mut actions,&mut commands);
                            });});
                        }
                        row.col(|ui| {
                            let mut clip=ui.clip_rect();clip.min.x=clip.min.x.max(frozen_right);ui.set_clip_rect(clip);
                            paint_grid_cell(ui,false,true);
                            if !filtered && (real || absolute > page.total) {
                                let response = ui.interact(ui.max_rect(), ui.id().with(("new_column",absolute)), egui::Sense::click());
                                if response.clicked() {
                                    if let Some(pos) = response.interact_pointer_pos() {
                                        actions.push(CellAction::AddColumn(absolute, entry_column_at(ui.max_rect(), pos, columns.len()), true));
                                    }
                                }
                                response.on_hover_text(t("Click to add columns up to this position", "单击补齐到此位置的所有列"));
                            }
                        });
                    });
                });
            });
        for action in actions {
            match action {
                CellAction::AddColumn(row, count, grow_rows) => {
                    self.append_entry_column(row, count, grow_rows)
                }
                CellAction::Cancel => {
                    self.edit = None;
                    self.after_edit = None;
                    ui.ctx().memory_mut(|m| m.stop_text_input());
                }
                CellAction::Commit(next) => {
                    if next.is_some() {
                        ui.ctx().memory_mut(|m| m.stop_text_input());
                        self.focus_grid = true;
                    }
                    self.commit_cell_edit(next.map(|(r, c)| (r, c, false)));
                }
                CellAction::Select(r, c) | CellAction::Start(r, c) => {
                    let start = matches!(action, CellAction::Start(..));
                    if r > self.snapshot.page.total {
                        self.submit(native!({"op":"ensure_rows","count":r,"entry_column":c,"start_edit":start}));
                    } else if self.edit.is_some() {
                        self.commit_cell_edit(Some((r, c, start)));
                    } else if self.submitted_edit.is_some() {
                        self.after_edit = Some((r, c, start));
                    } else {
                        ui.ctx().memory_mut(|m| m.stop_text_input());
                        self.select_cell(r, c);
                        if start {
                            self.start_cell_edit(r, c, None);
                        }
                    }
                }
            }
        }
        if ui.input(|i| i.key_pressed(egui::Key::Escape)) {
            self.header_drag = None;
            self.cell_dragging = false;
        }
        if ui.input(|i| i.pointer.button_released(egui::PointerButton::Primary)) {
            self.cell_dragging = false;
            if let Some(drag) = self.header_drag.take() {
                if drag.columns {
                    if !drag.additive {
                        self.selected_columns.clear();
                    }
                    for ci in drag.first.min(drag.last)..=drag.first.max(drag.last) {
                        self.selected_columns.insert(columns[ci].name.clone());
                    }
                    self.selected_column = columns[drag.first].name.clone();
                    self.column_anchor = Some(drag.first);
                } else {
                    self.row_anchor = Some(drag.first);
                    commands.push(native!({"op":"select_row_range","first":drag.first,"last":drag.last,"mode":if drag.additive {"add"}else{"replace"}}));
                }
            }
        }
        for command in commands {
            if command["op"] == "table_summary" {
                // A background read must never commit an edit started in this frame.
                if self.edit.is_none() {
                    self.pending.push_back(command);
                    self.send_next();
                } else { self.header_summary.dirty = true; }
            } else { self.submit(command); }
        }
    }

    fn report(&mut self, ui: &mut Ui) {
        if !self.snapshot.report.ok {
            ui.label(t(
                "Launch an analysis from the Analyze menu.",
                "从“分析”菜单启动分析以生成报告。",
            ));
            return;
        }
        ui.horizontal(|ui| {
            // Red-Triangle Platform Menu (standard Platform commands)
            ui.menu_button(
                RichText::new(t("▼ Platform", "▼ 平台")).color(Color32::from_rgb(185, 35, 35)).strong(),
                |ui| {
                    use crate::workspace_tools::PlatformAction;
                    let can_redo = self.last_launch_request.is_some() && !self.busy;
                    if ui.add_enabled(can_redo, egui::Button::new(t("Redo Analysis", "重做分析"))).clicked() {
                        self.run_platform_action(PlatformAction::RedoAnalysis, ui.ctx());
                        ui.close();
                    }
                    if ui.add_enabled(self.last_platform.is_some() && !self.busy, egui::Button::new(t("Relaunch Analysis", "重新启动分析"))).clicked() {
                        self.run_platform_action(PlatformAction::RelaunchAnalysis, ui.ctx());
                        ui.close();
                    }
                    ui.separator();
                    if ui.add_enabled(self.snapshot.loaded && !self.busy, egui::Button::new(t("Local Data Filter", "本地数据过滤器"))).clicked() {
                        self.run_platform_action(PlatformAction::LocalDataFilter, ui.ctx());
                        ui.close();
                    }
                    ui.separator();
                    if ui.button(t("Copy Script", "复制脚本")).clicked() {
                        self.run_platform_action(PlatformAction::CopyScript, ui.ctx());
                        ui.close();
                    }
                    if ui.add_enabled(self.snapshot.loaded && !self.busy, egui::Button::new(t("Save Script to Data Table", "保存脚本至数据表"))).clicked() {
                        self.run_platform_action(PlatformAction::SaveScriptToTable, ui.ctx());
                        ui.close();
                    }
                    if ui.button(t("Save Script to Script Window", "保存脚本至脚本窗口")).clicked() {
                        self.run_platform_action(PlatformAction::SaveScriptToWindow, ui.ctx());
                        ui.close();
                    }
                },
            );
            ui.heading(crate::fit_report::label(&self.snapshot.report.title));
            let is_stepwise = self
                .snapshot
                .report
                .nodes
                .first()
                .is_some_and(|n| n.meta["layout"] == "stepwise_report");
            let can_make_sls = is_stepwise
                && self
                    .snapshot
                    .report
                    .nodes
                    .first()
                    .is_some_and(|n| n.meta["can_make_model"] == true);
            if is_stepwise {
                if ui
                    .add_enabled(
                        !self.busy && can_make_sls,
                        egui::Button::new(t("Make Model", "构建模型")),
                    )
                    .on_hover_text(t(
                        "Take current model and create a model window with that model.",
                        "使用当前模型并创建带有该模型的模型窗口。",
                    ))
                    .clicked()
                {
                    self.fit_model = Some(crate::fit_model::FitModel::new(&self.snapshot));
                    self.submit(native!({
                        "op": "fit_model_source",
                        "table_generation": self.snapshot.table_generation,
                        "from_report": true,
                    }));
                }
                if ui
                    .add_enabled(
                        !self.busy && can_make_sls,
                        egui::Button::new(
                            egui::RichText::new(t("Run Model", "运行模型"))
                                .color(egui::Color32::WHITE),
                        )
                        .fill(egui::Color32::from_rgb(0, 105, 190)),
                    )
                    .on_hover_text(t(
                        "Take current model and fit it in a separate full-featured fitting platform.",
                        "采用当前模型并将其拟合至单独的全特性拟合平台。",
                    ))
                    .clicked()
                {
                    self.submit(native!({
                        "op": "fit_model_stepwise_to_sls",
                        "table_generation": self.snapshot.table_generation,
                        "language": if crate::i18n::current_locale() == crate::i18n::Locale::English { "en" } else { "zh-CN" },
                    }));
                }
            }
            if ui.button(t("Save Report...", "保存报告...")).clicked() {
                self.publish_file = Some(crate::file_dialogs::PublishFileDialog::new(&self.snapshot));
            }
            if ui.button(t("Copy Report Text", "复制报告文本")).clicked() {
                ui.ctx().copy_text(self.snapshot.report_text.clone());
            }
            if self.plot_tools.mode != crate::workspace_tools::ToolMode::Arrow
                || (self.plot_tools.zoom - 1.0).abs() > 0.01
                || !self.plot_tools.annotations.is_empty()
            {
                ui.separator();
                ui.small(format!(
                    "{}: {} ({:.0}%)",
                    t("Tool", "工具"),
                    self.plot_tools.mode.label(),
                    self.plot_tools.zoom * 100.0
                ));
                if self.plot_tools.mode == crate::workspace_tools::ToolMode::Annotate {
                    ui.add(egui::TextEdit::singleline(&mut self.plot_tools.note_draft).desired_width(90.0));
                }
                if !self.plot_tools.last_readout.is_empty() {
                    ui.small(&self.plot_tools.last_readout);
                }
                if ui.small_button(t("Reset View", "重置视图")).clicked() {
                    self.plot_tools.reset_view();
                }
                if !self.plot_tools.annotations.is_empty()
                    && ui.small_button(t("Clear Notes", "清除标注")).clicked()
                {
                    self.plot_tools.annotations.clear();
                }
            }
        });
        if !self.snapshot.plot_error.is_empty() {
            ui.colored_label(RED, &self.snapshot.plot_error);
        }
        let root_layout = self.snapshot.report.nodes.first().and_then(|n| n.meta["layout"].as_str()).unwrap_or("");
        let is_fit = root_layout == "fit_group";
        let is_formula_profiler = root_layout == "formula_profiler";
        let mut fit_action = None;
        let mut profiler_req = None;
        let mut missing_plots = Vec::new();
        egui::ScrollArea::both()
            .id_salt("report_scroll")
            .scroll_source(egui::scroll_area::ScrollSource {drag:false,..Default::default()})
            .show(ui, |ui| {
                if is_fit || is_formula_profiler {
                    if self.fit_profilers.generation != self.snapshot.table_generation {
                        self.fit_profilers.reset_for_new_report(self.snapshot.table_generation);
                    }
                    profiler_req = self.fit_profilers.show(ui, self.busy);
                    if is_fit {
                        ui.separator();
                        let (act, missing) = crate::fit_report::show(
                            ui,
                            self.report_seq,
                            &self.snapshot.report.nodes,
                            &self.snapshot.columns,
                            &self.snapshot.plot_paths,
                            &mut self.textures,
                            self.busy,
                        );
                        fit_action = act;
                        missing_plots = missing;
                    }
                } else {
                    render_nodes(
                        ui,
                        self.report_seq,
                        &self.snapshot.report.nodes,
                        &self.snapshot.plot_paths,
                        &mut self.textures,
                        &mut self.plot_tools,
                        0,
                        self.snapshot.report.nodes.len(),
                        &mut missing_plots,
                    );
                }
            });
        missing_plots.retain(|idx| !self.requested_plot_renders.contains(idx));
        missing_plots.sort_unstable();
        missing_plots.dedup();
        if !missing_plots.is_empty() && !self.busy && !self.pending_plot_render {
            for &idx in &missing_plots {
                self.requested_plot_renders.insert(idx);
            }
            self.pending_plot_render = true;
            self.submit(native!({
                "op": "render_report_plots",
                "report_seq": self.report_seq,
                "indices": missing_plots,
            }));
        }
        if let Some(req) = profiler_req {
            self.submit(req);
        }
        if let Some(action) = fit_action {
            if let Some(kind) = action.save_column {
                self.submit(native!({
                    "op": "fit_model_save_column",
                    "table_generation": self.snapshot.table_generation,
                    "response": action.response,
                    "kind": kind,
                }));
            } else if action.open_validation {
                self.fit_profilers.show_validation = true;
                if !self.fit_profilers.pending {
                    self.fit_profilers.pending = true;
                    let req = self.fit_profilers.build_validation_request();
                    self.submit(req);
                }
            } else if action.open_profiler || action.open_contour || action.open_optimization {
                if action.open_profiler { self.fit_profilers.show_profiler = true; }
                if action.open_contour { self.fit_profilers.show_contour = true; }
                if action.open_optimization { self.fit_profilers.show_optimization = true; }
                if !self.fit_profilers.loaded && !self.fit_profilers.pending {
                    self.fit_profilers.pending = true;
                    let req = self.fit_profilers.build_profile_request();
                    self.submit(req);
                }
            } else if let Some(effects) = action.edit_effects {
                self.submit(native!({
                    "op": "fit_model_edit_effects",
                    "table_generation": self.snapshot.table_generation,
                    "response": action.response,
                    "effects": effects,
                }));
            } else if action.delete {
                self.submit(native!({"op":"fit_model_delete","table_generation":self.snapshot.table_generation,
                    "response":action.response,"effect_indices":action.effects}));
            } else {
                self.fit_model = Some(crate::fit_model::FitModel::new(&self.snapshot));
                self.submit(native!({"op":"fit_model_source","table_generation":self.snapshot.table_generation,
                    "from_report":true,"response":action.response}));
            }
        }
    }

    fn script(&mut self, ui: &mut Ui) {
        ui.horizontal(|ui| {
            ui.heading(t("Log", "日志"));
            if ui
                .button(t("Copy Session Script", "复制会话脚本"))
                .clicked()
            {
                ui.ctx().copy_text(self.snapshot.script.clone());
            }
            if ui
                .button(t("Edit Session Script", "编辑会话脚本"))
                .clicked()
            {
                self.scripts
                    .new_document(ScriptLanguage::Jsl, self.snapshot.script.clone());
            }
        });
        let mut start_log = self.prefs.start_log;
        if ui.checkbox(&mut start_log, t("Open the log window at startup", "启动时打开日志窗口")).changed() {
            let mut prefs = self.prefs.clone();
            prefs.start_log = start_log;
            match self.prefs_path.as_ref().map_err(Clone::clone).and_then(|path| prefs.save_to(path)) {
                Ok(()) => self.prefs = prefs,
                Err(error) => self.error = error,
            }
        }
        egui::ScrollArea::both().show(ui, |ui| {
            let text = RichText::new(&self.snapshot.script)
                .monospace()
                .size(self.prefs.script_font_size);
            if self.prefs.log_wrap {
                ui.add(egui::Label::new(text).wrap());
            } else {
                ui.add(egui::Label::new(text).extend());
            }
            if !self.output.is_empty() {
                ui.separator();
                ui.label(&self.output);
            }
        });
    }

    fn dialogs(&mut self, ctx: &egui::Context) {
        self.table_command_dialogs(ctx);
        if let Some(mut dialog) = self.row_statistics.take() {
            let (request, open) = dialog.show(ctx,&self.snapshot,self.busy);
            if open { self.row_statistics=Some(dialog); }
            if let Some(request)=request { self.submit(request); }
        }
        if let Some(mut editor) = self.row_editor.take() {
            let (request, open) = editor.show(ctx,&self.snapshot,self.busy);
            if open {self.row_editor=Some(editor);}
            if let Some(request)=request {self.submit(request);}
        }
        if self.confirm_replace.is_none() && self.after_save.is_none() && self.picker.is_none() {
            if let Some(mut dialog) = self.excel_import.take() {
                if dialog.generation == self.snapshot.table_generation {
                    let importing = self.busy && self.active_request.as_ref()
                        .is_some_and(|request| request["op"] == "excel_import_run");
                    let (request, open) = dialog.show(ctx, self.busy, importing);
                    if open { self.excel_import = Some(dialog); }
                    if let Some(request) = request { self.submit(request); }
                }
            }
        }
        if cfg!(test) {
            if let Some(mut dialog) = self.fit_model.take() {
                let (request, open) = dialog.show(ctx, &self.snapshot, self.busy);
                if open { self.fit_model = Some(dialog); }
                if let Some(request) = request { self.submit(request); }
            }
            if let Some(mut dialog) = self.tables_dialog.take() {
                let (request, open) = dialog.show(ctx, &self.snapshot, self.busy);
                if open { self.tables_dialog = Some(dialog); }
                if let Some(request) = request { self.submit(request); }
            }
            if let Some(mut dialog) = self.classical_doe.take() {
                let (request, open) = dialog.show(ctx, self.busy);
                if open { self.classical_doe = Some(dialog); }
                if let Some(request) = request { self.submit(request); }
            }
            if let Some(mut dialog) = self.sample_size.take() {
                let (request, open) = dialog.show(ctx, self.busy);
                if open { self.sample_size = Some(dialog); }
                if let Some(request) = request { self.submit(request); }
            }
            if let Some(mut dialog) = self.doc_dialog.take() {
                let (request, open) = dialog.show(ctx, self.busy, &self.snapshot.script);
                if open { self.doc_dialog = Some(dialog); }
                if let Some(request) = request { self.submit(request); }
            }
            if let Some(mut dialog) = self.bayesopt_sim.take() {
                let (request, open) = dialog.show(ctx, &self.snapshot, self.busy);
                if open { self.bayesopt_sim = Some(dialog); }
                if let Some(request) = request { self.submit(request); }
            }
            if let Some(mut dialog) = self.bayesopt_launch.take() {
                let (request, open) = dialog.show(ctx, &self.snapshot, self.busy);
                if dialog.open_simulator_requested {
                    self.bayesopt_sim = Some(crate::bayesopt_sim::BayesOptSimDialog::new(&self.snapshot));
                }
                if dialog.browse_candidate_requested {
                    let root = std::env::var_os("QF_ROOT")
                        .map(PathBuf::from)
                        .unwrap_or_else(|| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(".."));
                    let dir = self
                        .saved_path
                        .as_deref()
                        .and_then(|p| std::path::Path::new(p).parent().map(std::path::Path::to_path_buf))
                        .unwrap_or_else(|| {
                            if self.prefs.default_directory.is_empty() {
                                root.join("examples")
                            } else {
                                PathBuf::from(&self.prefs.default_directory)
                            }
                        });
                    self.bo_cand_picker = Some((crate::files::FilePicker::new(false, &dir, ""), false));
                }
                if open { self.bayesopt_launch = Some(dialog); }
                if let Some(request) = request { self.submit(request); }
            }
            if let Some(mut win) = self.bayesopt_platform.take() {
                let (request, open) = win.show(ctx, self.busy);
                if win.browse_candidate_requested {
                    let root = std::env::var_os("QF_ROOT")
                        .map(PathBuf::from)
                        .unwrap_or_else(|| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(".."));
                    let dir = self
                        .saved_path
                        .as_deref()
                        .and_then(|p| std::path::Path::new(p).parent().map(std::path::Path::to_path_buf))
                        .unwrap_or_else(|| {
                            if self.prefs.default_directory.is_empty() {
                                root.join("examples")
                            } else {
                                PathBuf::from(&self.prefs.default_directory)
                            }
                        });
                    self.bo_cand_picker = Some((crate::files::FilePicker::new(false, &dir, ""), true));
                }
                if win.open_launch_requested {
                    self.bayesopt_launch = Some(crate::bayesopt_platform::BayesOptLaunchDialog::new(&self.snapshot));
                }
                if win.open_simulator_requested {
                    self.bayesopt_sim = Some(crate::bayesopt_sim::BayesOptSimDialog::new(&self.snapshot));
                }
                if open { self.bayesopt_platform = Some(win); }
                if let Some(request) = request { self.submit(request); }
            }
        }
        if let Some((mut picker, for_platform)) = self.bo_cand_picker.take() {
            let mut open = true;
            let chosen = picker.show(ctx, &mut open);
            if let Some(path) = chosen {
                if for_platform {
                    if let Some(win) = &mut self.bayesopt_platform {
                        let req = win.set_candidate_path(path);
                        self.submit(req);
                    }
                } else if let Some(dlg) = &mut self.bayesopt_launch {
                    dlg.candidate_path = path;
                }
            } else if open {
                self.bo_cand_picker = Some((picker, for_platform));
            }
        }
        if let Some(mut dialog) = self.oc_curve.take() {
            let (request, open) = dialog.show(ctx, self.busy);
            if open { self.oc_curve = Some(dialog); }
            if let Some(request) = request { self.submit(request); }
        }
        if let Some(mut dialog) = self.import_multiple.take() {
            let (request, open) = dialog.show(ctx, self.busy);
            if open { self.import_multiple = Some(dialog); }
            if let Some(request) = request { self.submit(request); }
        }
        if let Some(mut dialog) = self.publish_file.take() {
            let (request, open) = dialog.show(ctx, self.busy);
            if open { self.publish_file = Some(dialog); }
            if let Some(request) = request { self.submit(request); }
        }
        if let Some(mut dialog) = self.snippets_dialog.take() {
            let (action, open) = dialog.show(ctx);
            if open { self.snippets_dialog = Some(dialog); }
            if let Some(crate::productivity_dialogs::SnippetAction::Insert(code)) = action {
                if !self.snapshot.script.is_empty() && !self.snapshot.script.ends_with('\n') {
                    self.snapshot.script.push('\n');
                }
                self.snapshot.script.push_str(&code);
                self.show_view(Tab::Script);
                self.status = t("Inserted snippet into active script.", "已将代码段插入当前脚本。").into();
            }
        }
        if let Some(mut dialog) = self.script_debug.take() {
            let (request, open) = dialog.show(ctx, self.busy);
            if open { self.script_debug = Some(dialog); }
            if let Some(request) = request { self.submit(request); }
        }
        if let Some(mut dialog) = self.running_queries.take() {
            let (request, open) = dialog.show(ctx, self.busy);
            if open { self.running_queries = Some(dialog); }
            if let Some(request) = request { self.submit(request); }
        }
        if let Some(mut dialog) = self.customize_menus.take() {
            let (revert, open) = dialog.show(
                ctx,
                &mut self.show_toolbar_labels,
                &mut self.show_status_bar,
                &mut self.show_thumbnail_panel,
            );
            if open { self.customize_menus = Some(dialog); }
            if revert {
                self.show_toolbar_labels = true;
                self.show_status_bar = true;
                self.show_thumbnail_panel = false;
                self.status = t("Restored menu and toolbar defaults.", "已恢复菜单与工具栏默认设置。").into();
            }
        }
        if let Some(mut dialog) = self.combine_windows.take() {
            let (request, open) = dialog.show(ctx, self.busy);
            if open { self.combine_windows = Some(dialog); }
            if let Some(request) = request { self.submit(request); }
        }
        if let Some(mut dialog) = self.move_to_project.take() {
            let (request, open) = dialog.show(ctx, self.busy);
            if open { self.move_to_project = Some(dialog); }
            if let Some(request) = request { self.submit(request); }
        }
        if let Some(mut dialog) = self.help_palette.take() {
            let (action, open) = dialog.show(ctx, self.busy);
            if open { self.help_palette = Some(dialog); }
            if let Some(act) = action {
                use crate::productivity_dialogs::HelpAction;
                match act {
                    HelpAction::EngineRequest(r) => self.submit(r),
                    HelpAction::LaunchPlatform(p) => self.launch_dialog(p),
                    HelpAction::OpenBayesOptSim => {
                        self.modal_view = self.tab;
                        self.bayesopt_sim = Some(crate::bayesopt_sim::BayesOptSimDialog::new(&self.snapshot));
                    }
                    HelpAction::OpenCustomDesign => self.show_view(Tab::Design),
                    HelpAction::OpenEasyDoe => self.show_view(Tab::EasyDoe),
                    HelpAction::OpenQueryBuilder => self.open_table_command(crate::table_menu::Command::QueryBuilder),
                    HelpAction::OpenSamplePath(p) => self.submit(native!({"op": "open", "path": p})),
                    HelpAction::InsertScript(code) => {
                        if !self.snapshot.script.is_empty() && !self.snapshot.script.ends_with('\n') {
                            self.snapshot.script.push('\n');
                        }
                        self.snapshot.script.push_str(&code);
                        self.show_view(Tab::Script);
                    }
                    HelpAction::RunScript(code) => {
                        self.submit(native!({"op": "run_script", "script": code}));
                    }
                }
            }
        }
        if let Some(act) = crate::file_dialogs::show_print_preview(ctx, &mut self.print_preview_open, &self.snapshot, &self.prefs) {
            match act {
                crate::file_dialogs::PrintPreviewAction::OpenPageSetup => {
                    self.prefs_dialog
                        .get_or_insert_with(|| crate::preferences::PrefsDialog::new(&self.prefs))
                        .set_page(crate::preferences::Page::Print);
                    self.preferences_open = true;
                }
                crate::file_dialogs::PrintPreviewAction::PublishHtml => {
                    self.publish_file = Some(crate::file_dialogs::PublishFileDialog::new(&self.snapshot));
                }
            }
        }
        if let Some(mut dialog) = self.find_replace.take() {
            let (action, open) = dialog.show(ctx, self.busy);
            if open { self.find_replace = Some(dialog); }
            if let Some(act) = action {
                match act {
                    crate::workspace_tools::FindAction::Find { backward } => self.run_find_step(backward),
                    crate::workspace_tools::FindAction::Replace { all, and_next } => self.run_replace_step(all, and_next),
                    crate::workspace_tools::FindAction::GoToLine(line) => {
                        self.status = format!("Line {line}");
                        if self.tab == Tab::Data && self.snapshot.loaded && line <= self.snapshot.page.total {
                            self.select_cell(line, 0);
                        }
                    }
                }
            }
        }
        if let Some(mut dialog) = self.set_title.take() {
            let (request, open) = dialog.show(ctx, self.busy);
            if open { self.set_title = Some(dialog); }
            if let Some(request) = request { self.submit(request); }
        }
        if let Some(mut dialog) = self.starter.take() {
            let (choice, open) = dialog.show(ctx);
            if open { self.starter = Some(dialog); }
            if let Some(ch) = choice {
                use crate::workspace_tools::StarterChoice;
                match ch {
                    StarterChoice::NewTable => self.new_table(),
                    StarterChoice::OpenFile => self.open_picker(false),
                    StarterChoice::SampleData => { self.modal_view = self.tab; self.samples_open = true; }
                    StarterChoice::CustomDesign => self.show_view(Tab::Design),
                    StarterChoice::EasyDoe => self.show_view(Tab::EasyDoe),
                    StarterChoice::ScreeningDesign => self.show_view(Tab::Screening),
                    StarterChoice::EvaluateDesign => self.run_menu(crate::menu_bar::Cmd::EvaluateDesign, ctx),
                    StarterChoice::BayesOptSim => self.run_menu(crate::menu_bar::Cmd::BayesOptSimulator, ctx),
                    StarterChoice::Launch(p) => self.launch_dialog(p),
                }
            }
        }
        if self.report_properties_open {
            let mut open = true;
            egui::Window::new(t("Report Properties", "报告属性"))
                .open(&mut open)
                .resizable(false)
                .default_width(380.0)
                .show(ctx, |ui| {
                    ui.label(format!("{}: {}", t("Platform", "平台"), self.snapshot.report.platform));
                    ui.label(format!("{}: {}", t("Title", "标题"), self.snapshot.report.title));
                    ui.label(format!("{}: {}", t("Nodes", "节点数"), self.snapshot.report.nodes.len()));
                    ui.label(format!("{}: {}", t("Plots", "图形数"), self.snapshot.plot_paths.len()));
                    ui.separator();
                    ui.small(t("Reproducible Script:", "可复现脚本:"));
                    egui::ScrollArea::vertical().max_height(120.0).show(ui, |ui| {
                        ui.monospace(&self.snapshot.script);
                    });
                });
            self.report_properties_open = open;
        }
        if let Some(mut dialog) = self.evaluate_design.take() {
            let (request, open) = dialog.show(ctx, &self.snapshot, self.busy);
            if open { self.evaluate_design = Some(dialog); }
            if let Some(request) = request { self.submit(request); }
        }
        if let Some(mut dialog) = self.compare_designs.take() {
            let (request, open) = dialog.show(ctx, self.busy);
            if open { self.compare_designs = Some(dialog); }
            if let Some(request) = request { self.submit(request); }
        }
        if let Some(mut dialog) = self.row_filter.take() {
            let (request, open) = dialog.show(ctx, &self.snapshot, self.busy);
            if open { self.row_filter = Some(dialog); }
            if let Some(request) = request { self.submit(request); }
        }
        if self.confirm_replace.is_some() {
            let mut answer = None;
            let modal = egui::Modal::new(egui::Id::new("save_changes")).show(ctx, |ui| {
                let reverting = self
                    .confirm_replace
                    .as_ref()
                    .is_some_and(|r| r["op"] == "revert");
                ui.strong(if reverting {
                    t("Discard Changes and Revert?", "放弃更改并恢复？")
                } else {
                    t("Save Changes", "保存更改")
                });
                ui.label(tf!(
                    "Save changes to “{}”?",
                    "是否保存对“{}”的更改？",
                    self.snapshot.title
                ));
                ui.add_enabled_ui(!self.busy, |ui| {
                    ui.horizontal(|ui| {
                        if !reverting && ui.button(t("Save", "保存")).clicked() {
                            answer = Some(ReplaceChoice::Save);
                        }
                        if ui
                            .button(if reverting {
                                t("Revert", "恢复")
                            } else {
                                t("Don't Save", "不保存")
                            })
                            .clicked()
                        {
                            answer = Some(ReplaceChoice::Discard);
                        }
                        if ui.button(t("Cancel", "取消")).clicked() {
                            answer = Some(ReplaceChoice::Cancel);
                        }
                    });
                });
            });
            if let Some(answer) = answer {
                self.resolve_replace(answer);
            } else if modal.should_close() {
                self.resolve_replace(ReplaceChoice::Cancel);
            }
        }
        if let Some(mut picker) = self.picker.take() {
            let mut open = true;
            let chosen = picker.show(ctx, &mut open);
            if let Some(path) = chosen.as_ref() {
                if let Some(mut request) = self.picker_easy.take() {
                    request["path"] = native!(path);
                    self.submit(request);
                } else if self.picker_script {
                    match std::fs::write(&path, &self.snapshot.script) {
                        Ok(()) => {
                            self.status =
                                tf!("Saved session script: {path}", "已保存会话脚本：{path}")
                        }
                        Err(e) => self.error = e.to_string(),
                    }
                } else if picker.save {
                    self.submit(
                        native!({"op":if self.picker_export {"export"} else {"save"},"path":path}),
                    );
                } else if self.picker_augment {
                    self.submit(native!({"op":"augment_design_open","path":path}));
                } else {
                    self.open_path(path.clone());
                }
            }
            if open {
                self.picker = Some(picker);
            } else if chosen.is_none() {
                self.picker_easy = None;
                self.after_save = None;
            }
        }
        if let Some(mut path) = self.quick_open.take() {
            let mut open = true;
            let mut chosen = false;
            egui::Window::new(t("Quick Open", "快速打开"))
                .open(&mut open)
                .collapsible(false)
                .default_width(550.0)
                .show(ctx, |ui| {
                    ui.label(t("File name or full path", "文件名或完整路径"));
                    let response = ui.text_edit_singleline(&mut path);
                    chosen = ui
                        .add_enabled(
                            !path.trim().is_empty(),
                            egui::Button::new(t("Open", "打开")),
                        )
                        .clicked()
                        || (response.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter)));
                });
            if chosen {
                self.open_path(path.trim().into());
            } else if open {
                self.quick_open = Some(path);
            }
        }
        if let Some(mut db) = self.database.take() {
            let mut open = true;
            let mut refresh = false;
            let mut import = false;
            egui::Window::new(t("Select Database Connection", "选择数据库连接"))
                .open(&mut open)
                .default_width(580.0)
                .show(ctx, |ui| {
                    ui.strong(t("Connection", "连接"));
                    ui.label(t("SQLite database file", "SQLite 数据库文件"));
                    if ui.text_edit_singleline(&mut db.path).changed() {
                        db.tables.clear();
                        db.selected.clear();
                    }
                    refresh = ui
                        .add_enabled(
                            self.online() && !self.busy && !db.path.trim().is_empty(),
                            egui::Button::new(t("Connect / Refresh", "连接 / 刷新")),
                        )
                        .clicked();
                    ui.separator();
                    ui.strong(t("Schema – Tables", "架构 - 表"));
                    ui.horizontal_top(|ui| {
                        ui.allocate_ui(egui::vec2(160.0, 240.0), |ui| {
                            let _ = ui.selectable_label(true, "main");
                        });
                        egui::ScrollArea::vertical()
                            .max_height(240.0)
                            .show(ui, |ui| {
                                for name in &db.tables {
                                    ui.selectable_value(&mut db.selected, name.clone(), name);
                                }
                            });
                    });
                    ui.separator();
                    import = ui
                        .add_enabled(
                            self.online() && !self.busy && !db.selected.is_empty(),
                            egui::Button::new(t("Open Table", "打开表")),
                        )
                        .clicked();
                });
            if refresh {
                db.tables.clear();
                db.selected.clear();
                self.submit(native!({"op":"database_tables","path":db.path}));
            }
            if import {
                self.submit(native!({"op":"database_open","path":db.path,"table":db.selected}));
            } else if open {
                self.database = Some(db);
            }
        }
        if let Some(mut launcher) = self.launcher.take() {
            let mut open = true;
            let mut close_launcher = false;
            let mut run = false;
            egui::Window::new(t("Launch Analysis", "启动分析"))
                .open(&mut open)
                .default_width(800.0)
                .collapsible(false)
                .show(ctx, |ui| {
                    egui::ComboBox::from_id_salt("platform_choice")
                        .selected_text(
                            self.snapshot
                                .platforms
                                .iter()
                                .find(|p| p.name == launcher.platform)
                                .map(|p| platform_label(&p.name, &p.label))
                                .unwrap_or(t("Select an Analysis Platform", "选择分析平台")),
                        )
                        .show_ui(ui, |ui| {
                            for p in &self.snapshot.platforms {
                                if ui
                                    .selectable_value(
                                        &mut launcher.platform,
                                        p.name.clone(),
                                        &p.label,
                                    )
                                    .changed()
                                {
                                    launcher.roles.clear();
                                }
                            }
                        });
                    ui.separator();
                    if launcher.platform == "FitModel" { return; }
                    let platform = self
                        .snapshot
                        .platforms
                        .iter()
                        .find(|p| p.name == launcher.platform)
                        .cloned()
                        .unwrap_or_default();
                    ui.horizontal_top(|ui| {
                        ui.vertical(|ui| {
                            ui.set_width(220.0);
                            ui.strong(t("Select Columns", "选择列"));
                            ui.add(
                                egui::TextEdit::singleline(&mut launcher.search)
                                    .hint_text(t("Filter", "过滤器"))
                                    .desired_width(210.0),
                            );
                            egui::ScrollArea::vertical()
                                .id_salt("launcher_columns")
                                .max_height(350.0)
                                .show(ui, |ui| {
                                    for col in self.snapshot.columns.iter().filter(|c| {
                                        c.name
                                            .to_lowercase()
                                            .contains(&launcher.search.to_lowercase())
                                    }) {
                                        if ui
                                            .selectable_label(
                                                launcher.selected.contains(&col.name),
                                                RichText::new(format!(
                                                    "{} {}",
                                                    model_icon(col),
                                                    col.name
                                                ))
                                                .color(model_color(col)),
                                            )
                                            .clicked()
                                        {
                                            if !launcher.selected.remove(&col.name) {
                                                launcher.selected.insert(col.name.clone());
                                            }
                                        }
                                    }
                                });
                        });
                        ui.separator();
                        ui.vertical(|ui| {
                            ui.set_width(370.0);
                            ui.strong(t("Cast Selected Columns into Roles", "将选定列指定给角色"));
                            for role in &platform.roles {
                                ui.horizontal(|ui| {
                                    if ui
                                        .add_sized([145.0, 30.0], egui::Button::new(&role.label))
                                        .on_hover_text(t("Assign selected columns", "指定选定列"))
                                        .clicked()
                                    {
                                        let selected: Vec<_> = self
                                            .snapshot
                                            .columns
                                            .iter()
                                            .filter(|c| {
                                                launcher.selected.contains(&c.name)
                                                    && (role.kinds == "any" || c.kind == role.kinds)
                                            })
                                            .map(|c| c.name.clone())
                                            .collect();
                                        let assigned =
                                            launcher.roles.entry(role.key.clone()).or_default();
                                        if role.max == 1 {
                                            assigned.clear();
                                        }
                                        for name in selected {
                                            if !assigned.contains(&name)
                                                && (role.max < 0
                                                    || assigned.len() < role.max as usize)
                                            {
                                                assigned.push(name);
                                            }
                                        }
                                    }
                                    egui::Frame::group(ui.style()).fill(Color32::WHITE).show(
                                        ui,
                                        |ui| {
                                            ui.set_min_size(egui::vec2(175.0, 45.0));
                                            let assigned =
                                                launcher.roles.entry(role.key.clone()).or_default();
                                            if assigned.is_empty() {
                                                ui.weak(if role.min > 0 {
                                                    t("Required", "必需")
                                                } else {
                                                    t("Optional", "可选")
                                                });
                                            }
                                            let mut remove = None;
                                            for (i, name) in assigned.iter().enumerate() {
                                                if ui
                                                    .selectable_label(false, format!("{name}  ×"))
                                                    .clicked()
                                                {
                                                    remove = Some(i);
                                                }
                                            }
                                            if let Some(index) = remove {
                                                assigned.remove(index);
                                            }
                                        },
                                    );
                                });
                            }
                            if launcher.platform == "DOE" {
                                ui.weak(t("Create a full factorial design from the assigned factor columns.", "使用指定的因子列创建全因子设计。"));
                            }
                            if launcher.platform == "ControlChart" {
                                ui.separator();
                                ui.strong(t("Chart Options", "控制图选项"));
                                let opts = &mut launcher.options;
                                let chart_label = |c: &str| match c {
                                    "imr" => t("IMR (Individual & Moving Range)", "单值-移动极差 (IMR)"),
                                    "xbar_r" => t("XBar and R", "均值与极差 (XBar/R)"),
                                    "xbar_s" => t("XBar and S", "均值与标准差 (XBar/S)"),
                                    "xbar" => t("XBar", "均值 (XBar)"),
                                    "r" => t("R (Range)", "极差 (R)"),
                                    "s" => t("S (Std Dev)", "标准差 (S)"),
                                    "im" => t("Individual Measurement", "单值 (IM)"),
                                    "mr" => t("Moving Range", "移动极差 (MR)"),
                                    "run" => t("Run Chart", "运行图"),
                                    "p" => t("P (Proportion)", "P 控制图"),
                                    "np" => t("NP (Count Defective)", "NP 控制图"),
                                    "c" => t("C (Defect Count)", "C 控制图"),
                                    "u" => t("U (Defects per Unit)", "U 控制图"),
                                    "levey_jennings" => t("Levey Jennings", "Levey Jennings 控制图"),
                                    "presummarize" => t("Presummarize (IMR on Means/SD)", "预先汇总 (均值/标准差 IMR)"),
                                    "uwma" => t("UWMA (Moving Average)", "UWMA 控制图"),
                                    "ewma" => t("EWMA", "EWMA 控制图"),
                                    "cusum" => t("CUSUM", "CUSUM 控制图"),
                                    _ => t("Auto (from X / Sample Size)", "自动（按 X / 样本大小）"),
                                };
                                egui::Grid::new("cc_launcher_opts").num_columns(2).spacing([8.0, 4.0]).show(ui, |ui| {
                                    ui.label(t("Chart Type:", "图型:"));
                                    egui::ComboBox::from_id_salt("cc_chart_preset").width(210.0)
                                        .selected_text(chart_label(&opts.cc_chart))
                                        .show_ui(ui, |ui| {
                                            for id in [
                                                "auto", "imr", "xbar_r", "xbar_s", "xbar", "r", "s", "im", "mr",
                                                "run", "p", "np", "c", "u", "levey_jennings", "presummarize",
                                                "uwma", "ewma", "cusum",
                                            ] {
                                                if ui.selectable_label(opts.cc_chart == id, chart_label(id)).clicked() {
                                                    opts.cc_chart = id.into();
                                                }
                                            }
                                        });
                                    ui.end_row();

                                    ui.label(t("K Sigma:", "K Sigma:"));
                                    ui.add(egui::TextEdit::singleline(&mut opts.cc_k).desired_width(90.0));
                                    ui.end_row();

                                    let needs_size = matches!(opts.cc_chart.as_str(), "p" | "np" | "u");
                                    ui.label(if needs_size {
                                        t("Sample Size (n or col):", "样本大小（常数或列名）:")
                                    } else {
                                        t("Sample Size (optional):", "样本大小（可选）:")
                                    });
                                    ui.add(
                                        egui::TextEdit::singleline(&mut opts.cc_sample_size)
                                            .hint_text(if needs_size { t("required: e.g. 50", "必需，如 50 或列名") } else { t("optional: n or col", "可选：常数或列名") })
                                            .desired_width(140.0),
                                    );
                                    ui.end_row();

                                    ui.label(t("Phase (optional):", "阶段列（可选）:"));
                                    egui::ComboBox::from_id_salt("cc_phase_col").width(150.0)
                                        .selected_text(if opts.cc_phase.is_empty() { t("None", "无") } else { opts.cc_phase.as_str() })
                                        .show_ui(ui, |ui| {
                                            if ui.selectable_label(opts.cc_phase.is_empty(), t("None", "无")).clicked() {
                                                opts.cc_phase.clear();
                                            }
                                            for c in &self.snapshot.columns {
                                                if ui.selectable_label(opts.cc_phase == c.name, &c.name).clicked() {
                                                    opts.cc_phase = c.name.clone();
                                                }
                                            }
                                        });
                                    ui.end_row();

                                    match opts.cc_chart.as_str() {
                                        "ewma" => {
                                            ui.label(t("Weight (λ):", "权重 (λ):"));
                                            ui.add(egui::TextEdit::singleline(&mut opts.cc_weight).desired_width(90.0));
                                            ui.end_row();
                                        }
                                        "uwma" => {
                                            ui.label(t("Moving Avg Span:", "移动平均跨度:"));
                                            ui.add(egui::TextEdit::singleline(&mut opts.cc_span).desired_width(90.0));
                                            ui.end_row();
                                        }
                                        "cusum" => {
                                            ui.label(t("H / Shift / Head Start:", "H / 偏移 / 初始值:"));
                                            ui.horizontal(|ui| {
                                                ui.add(egui::TextEdit::singleline(&mut opts.cc_h).desired_width(48.0));
                                                ui.add(egui::TextEdit::singleline(&mut opts.cc_shift).desired_width(48.0));
                                                ui.add(egui::TextEdit::singleline(&mut opts.cc_head_start).desired_width(48.0));
                                            });
                                            ui.end_row();
                                        }
                                        "presummarize" => {
                                            ui.label(t("Summarize On:", "汇总指标:"));
                                            ui.horizontal(|ui| {
                                                ui.selectable_value(&mut opts.cc_on, "means".into(), t("Group Means", "组均值"));
                                                ui.selectable_value(&mut opts.cc_on, "std_devs".into(), t("Group Std Devs", "组标准差"));
                                            });
                                            ui.end_row();
                                        }
                                        "imr" | "im" | "mr" => {
                                            ui.label(t("Range Span:", "极差跨度:"));
                                            ui.horizontal(|ui| {
                                                ui.add(egui::TextEdit::singleline(&mut opts.cc_range_span).desired_width(50.0));
                                                ui.checkbox(&mut opts.cc_median_mr, t("Median MR", "中位数极差"));
                                            });
                                            ui.end_row();
                                        }
                                        _ => {}
                                    }
                                });
                                ui.horizontal(|ui| {
                                    if opts.cc_chart == "cusum" {
                                        ui.checkbox(&mut opts.cc_two_sided, t("Two Sided", "双侧"));
                                        ui.checkbox(&mut opts.cc_data_units, t("Data Units", "数据单位"));
                                    } else {
                                        ui.checkbox(&mut opts.cc_tests, t("Tests 1–8", "检验 1–8"));
                                        if matches!(opts.cc_chart.as_str(), "auto" | "xbar_r" | "xbar_s" | "xbar" | "p" | "np" | "c" | "u") {
                                            ui.checkbox(&mut opts.cc_oc_curve, t("OC Curve", "OC 曲线"));
                                        }
                                    }
                                });
                                if matches!(opts.cc_chart.as_str(), "auto" | "imr" | "im") && opts.cc_phase.is_empty() {
                                    ui.checkbox(&mut opts.cc_capability, t("Process capability for individual charts", "单值图附带过程能力分析"));
                                    if opts.cc_capability {
                                        ui.weak(t("Blank limits use each column's Spec Limits. Without LSL or USL, only charts are shown.",
                                            "留空时读取各列的规格限。没有下限或上限时只显示控制图。"));
                                        ui.horizontal_wrapped(|ui| {
                                            for (label, value) in [("LSL", &mut opts.pc_lsl), (t("Target", "目标"), &mut opts.pc_target), ("USL", &mut opts.pc_usl)] {
                                                ui.label(label);
                                                ui.add(egui::TextEdit::singleline(value).hint_text(".").desired_width(65.0));
                                            }
                                        });
                                        ui.horizontal_wrapped(|ui| {
                                            ui.checkbox(&mut opts.cc_show_specs, t("Show spec limits", "显示规格线"));
                                            ui.checkbox(&mut opts.cc_probability, t("Normal probability plot", "正态概率图"));
                                        });
                                    }
                                }
                            } else if launcher.platform == "ProcessCapability" {
                                ui.separator();
                                ui.strong(t("Spec Limits (optional override)", "规格限（可选覆盖）"));
                                ui.weak(t("Blank uses each column's Spec Limits property.", "留空时自动读取各列的规格限属性。"));
                                let opts = &mut launcher.options;
                                egui::Grid::new("pc_launcher_opts").num_columns(4).spacing([6.0, 4.0]).show(ui, |ui| {
                                    ui.label("LSL:");
                                    ui.add(egui::TextEdit::singleline(&mut opts.pc_lsl).desired_width(72.0));
                                    ui.label(t("Target:", "目标:"));
                                    ui.add(egui::TextEdit::singleline(&mut opts.pc_target).desired_width(72.0));
                                    ui.end_row();
                                    ui.label("USL:");
                                    ui.add(egui::TextEdit::singleline(&mut opts.pc_usl).desired_width(72.0));
                                    ui.label(t("Sigma:", "标准差:"));
                                    ui.add(egui::TextEdit::singleline(&mut opts.pc_sigma).desired_width(72.0));
                                    ui.end_row();
                                    ui.label("Alpha:");
                                    ui.add(egui::TextEdit::singleline(&mut opts.alpha).desired_width(72.0));
                                    ui.label(""); ui.label("");
                                    ui.end_row();
                                });
                            } else if launcher.platform == "MatchedPairs" {
                                ui.horizontal(|ui| {
                                    ui.label("Alpha:");
                                    ui.add(egui::TextEdit::singleline(&mut launcher.options.alpha).desired_width(72.0));
                                });
                            } else if launcher.platform == "GraphBuilder" {
                                ui.separator();
                                ui.strong(t("Graph Elements", "图形元素"));
                                let opts = &mut launcher.options;
                                let elem_label = |e: &str| match e {
                                    "points" => t("Points", "散点"),
                                    "line" => t("Line", "折线"),
                                    "smoother" => t("Smoother", "平滑曲线"),
                                    "bar" => t("Bar", "条形图"),
                                    "boxplot" => t("Box Plot", "箱线图"),
                                    "histogram" => t("Histogram", "直方图"),
                                    "heatmap" => t("Heatmap", "热图"),
                                    "contour" => t("Contour", "等高线"),
                                    _ => t("Auto", "自动"),
                                };
                                egui::Grid::new("gb_opts_grid").num_columns(2).spacing([8.0, 4.0]).show(ui, |ui| {
                                    ui.label(t("Element:", "图形元素:"));
                                    egui::ComboBox::from_id_salt("gb_elem_combo").width(170.0)
                                        .selected_text(elem_label(&opts.gb_element))
                                        .show_ui(ui, |ui| {
                                            for id in ["auto", "points", "line", "smoother", "bar", "boxplot", "histogram", "heatmap", "contour"] {
                                                if ui.selectable_label(opts.gb_element == id, elem_label(id)).clicked() {
                                                    opts.gb_element = id.into();
                                                }
                                            }
                                        });
                                    ui.end_row();
                                    ui.label(t("Title (optional):", "标题（可选）:"));
                                    ui.add(egui::TextEdit::singleline(&mut opts.gb_title).desired_width(170.0));
                                    ui.end_row();
                                });
                                ui.checkbox(&mut opts.gb_show_legend, t("Show Legend", "显示图例"));
                            } else if launcher.platform == "ScatterplotMatrix" {
                                ui.checkbox(&mut launcher.options.sm_ellipses, t("Density Ellipses (95%)", "密度椭圆 (95%)"));
                            } else if matches!(launcher.platform.as_str(), "ParallelPlot" | "CellPlot") {
                                ui.checkbox(&mut launcher.options.scale_standardized, t("Standardize Columns", "标准化列尺度"));
                            } else if launcher.platform == "Tabulate" {
                                ui.horizontal(|ui| {
                                    ui.label(t("Statistic:", "统计量:"));
                                    egui::ComboBox::from_id_salt("tab_stat_combo").width(130.0)
                                        .selected_text(&launcher.options.tabulate_stat)
                                        .show_ui(ui, |ui| {
                                            for s in ["mean", "std", "min", "max", "sum", "median", "n", "pct_total"] {
                                                ui.selectable_value(&mut launcher.options.tabulate_stat, s.into(), s);
                                            }
                                        });
                                });
                            } else if matches!(launcher.platform.as_str(), "TimeSeries" | "TimeSeriesForecast") {
                                ui.horizontal(|ui| {
                                    ui.label(t("Forecast Periods:", "预测步数:"));
                                    ui.add(egui::TextEdit::singleline(&mut launcher.options.ts_horizon).desired_width(70.0));
                                });
                            } else if launcher.platform == "BayesianOptimization" {
                                if ui.button(t("Open Bayes Opt Simulator...", "打开贝叶斯优化模拟器...")).clicked() {
                                    self.bayesopt_sim = Some(crate::bayesopt_sim::BayesOptSimDialog::new(&self.snapshot));
                                    close_launcher = true;
                                }
                            }
                            ui.checkbox(&mut launcher.keep_open, t("Keep Dialog Open", "保持对话框打开"));
                        });
                        ui.separator();
                        ui.vertical(|ui| {
                            ui.strong(t("Action", "操作"));
                            let valid = platform.roles.iter().all(|r| {
                                launcher.roles.get(&r.key).map_or(0, Vec::len) >= r.min as usize
                            });
                            if ui
                                .add_enabled(
                                    valid && !self.busy,
                                    egui::Button::new(t("OK", "确定")).min_size(egui::vec2(75.0, 30.0)),
                                )
                                .clicked()
                            {
                                run = true;
                            }
                            if ui.button(t("Remove All", "移除全部")).clicked() {
                                launcher.roles.clear();
                            }
                        });
                    });
                });
            if close_launcher {
                open = false;
            }
            if open && launcher.platform == "FitModel" {
                self.launch_dialog("FitModel");
                open = false;
            }
            if run {
                let mut req = native!({"op":"launch","platform":launcher.platform,"roles":launcher.roles});
                if launcher.platform == "ControlChart" {
                    let o = &launcher.options;
                    let mut map = native!({"chart": o.cc_chart.clone(), "k": o.cc_k.clone()});
                    if !o.cc_sample_size.trim().is_empty() { map["sample_size"] = native!(o.cc_sample_size.clone()); }
                    if !o.cc_phase.is_empty() { map["phase"] = native!(o.cc_phase.clone()); }
                    if !o.cc_sigma.trim().is_empty() { map["sigma"] = native!(o.cc_sigma.clone()); }
                    match o.cc_chart.as_str() {
                        "ewma" => { map["weight"] = native!(o.cc_weight.clone()); }
                        "uwma" => { map["span"] = native!(o.cc_span.clone()); }
                        "cusum" => {
                            map["h"] = native!(o.cc_h.clone());
                            map["shift"] = native!(o.cc_shift.clone());
                            map["head_start"] = native!(o.cc_head_start.clone());
                            map["two_sided"] = native!(o.cc_two_sided);
                            map["data_units"] = native!(o.cc_data_units);
                        }
                        "presummarize" => { map["on"] = native!(o.cc_on.clone()); }
                        "imr" | "im" | "mr" => {
                            map["range_span"] = native!(o.cc_range_span.clone());
                            map["median_moving_range"] = native!(o.cc_median_mr);
                        }
                        _ => {}
                    }
                    if o.cc_tests && o.cc_chart != "cusum" { map["tests"] = native!(true); }
                    if matches!(o.cc_chart.as_str(), "auto" | "imr" | "im") && o.cc_phase.is_empty() {
                        map["auto_capability"] = native!(o.cc_capability);
                        if o.cc_capability {
                            map["show_spec_limits"] = native!(o.cc_show_specs);
                            map["normal_quantile_plot"] = native!(o.cc_probability);
                            for (key, value) in [("lsl", &o.pc_lsl), ("target", &o.pc_target), ("usl", &o.pc_usl)] {
                                if !matches!(value.trim(), "" | ".") { map[key] = native!(value.clone()); }
                            }
                        }
                    }
                    if o.cc_oc_curve && matches!(o.cc_chart.as_str(), "auto" | "xbar_r" | "xbar_s" | "xbar" | "p" | "np" | "c" | "u") {
                        map["oc_curve"] = native!(true);
                    }
                    req["options"] = map;
                } else if launcher.platform == "ProcessCapability" {
                    let o = &launcher.options;
                    let mut map = native!({});
                    if !o.pc_lsl.trim().is_empty() { map["lsl"] = native!(o.pc_lsl.clone()); }
                    if !o.pc_target.trim().is_empty() { map["target"] = native!(o.pc_target.clone()); }
                    if !o.pc_usl.trim().is_empty() { map["usl"] = native!(o.pc_usl.clone()); }
                    if !o.pc_sigma.trim().is_empty() { map["sigma"] = native!(o.pc_sigma.clone()); }
                    if !o.alpha.trim().is_empty() { map["alpha"] = native!(o.alpha.clone()); }
                    req["options"] = map;
                } else if launcher.platform == "MatchedPairs" && !launcher.options.alpha.trim().is_empty() {
                    req["options"] = native!({"alpha": launcher.options.alpha.clone()});
                } else if launcher.platform == "GraphBuilder" {
                    let o = &launcher.options;
                    let mut map = native!({"element": o.gb_element.clone(), "show_legend": o.gb_show_legend});
                    if !o.gb_title.trim().is_empty() { map["title"] = native!(o.gb_title.clone()); }
                    req["options"] = map;
                } else if launcher.platform == "ScatterplotMatrix" {
                    req["options"] = native!({"density_ellipses": launcher.options.sm_ellipses});
                } else if matches!(launcher.platform.as_str(), "ParallelPlot" | "CellPlot") {
                    req["options"] = native!({"scale": if launcher.options.scale_standardized { "standardized" } else { "raw" }});
                } else if launcher.platform == "Tabulate" {
                    req["options"] = native!({"stat": launcher.options.tabulate_stat.clone()});
                } else if matches!(launcher.platform.as_str(), "TimeSeries" | "TimeSeriesForecast") && !launcher.options.ts_horizon.trim().is_empty() {
                    req["options"] = native!({"horizon": launcher.options.ts_horizon.clone()});
                }
                self.last_platform = Some(launcher.platform.clone());
                self.last_roles = launcher.roles.clone();
                self.last_launch_request = Some(req.clone());
                self.submit(req);
                if !launcher.keep_open {
                    open = false;
                }
            }
            if open {
                self.launcher = Some(launcher);
            }
        }
        if self.samples_open {
            let mut open = true;
            let mut path = None;
            egui::Window::new(t("Sample Index", "样本索引"))
                .open(&mut open)
                .default_width(580.0)
                .show(ctx, |ui| {
                    ui.add(
                        egui::TextEdit::singleline(&mut self.sample_filter)
                            .hint_text(t("Filter Samples", "过滤样本"))
                            .desired_width(f32::INFINITY),
                    );
                    if ui
                        .button(t("Load Built-in Sample", "加载内置样本"))
                        .clicked()
                    {
                        path = Some(None);
                    }
                    egui::ScrollArea::vertical()
                        .max_height(430.0)
                        .show(ui, |ui| {
                            for sample in self.snapshot.samples.iter().filter(|s| {
                                s.name
                                    .to_lowercase()
                                    .contains(&self.sample_filter.to_lowercase())
                            }) {
                                if ui
                                    .selectable_label(
                                        false,
                                        format!("{}    {}", sample.name, sample.kind),
                                    )
                                    .on_hover_text(&sample.path)
                                    .double_clicked()
                                {
                                    path = Some(Some(sample.path.clone()));
                                }
                            }
                        });
                    ui.weak(t("Double-click to open a sample.", "双击打开样本。"));
                });
            if let Some(path) = path {
                match path {
                    Some(path) => self.open_path(path),
                    None => self.submit(native!({"op":"sample"})),
                }
                open = false;
            }
            self.samples_open = open;
        }
        if let Some((old, mut name)) = self.rename.take() {
            let mut open = true;
            let mut save = false;
            egui::Window::new(t("Rename Column", "重命名列"))
                .open(&mut open)
                .collapsible(false)
                .show(ctx, |ui| {
                    ui.label(&old);
                    ui.text_edit_singleline(&mut name);
                    save = ui.button(t("OK", "确定")).clicked();
                });
            if save {
                self.submit(native!({"op":"rename_column","old":old,"new":name}));
            } else if open {
                self.modal_view = self.tab;
                self.rename = Some((old, name));
            }
        }
        if let Some((mut name, mut numeric)) = self.new_column.take() {
            let mut open = true;
            let mut save = false;
            egui::Window::new(t("New Column", "新建列"))
                .open(&mut open)
                .collapsible(false)
                .show(ctx, |ui| {
                    ui.label(t("Column Name", "列名"));
                    ui.text_edit_singleline(&mut name);
                    ui.horizontal(|ui| {
                        ui.radio_value(&mut numeric, true, t("Numeric", "数值"));
                        ui.radio_value(&mut numeric, false, t("Character", "字符"));
                    });
                    save = ui
                        .add_enabled(
                            !name.trim().is_empty() && !self.busy,
                            egui::Button::new(t("OK", "确定")),
                        )
                        .clicked();
                });
            if save {
                self.submit(native!({"op":"new_column","name":name,"type":if numeric {"Numeric"} else {"Character"}}));
            } else if open {
                self.modal_view = self.tab;
                self.new_column = Some((name, numeric));
            }
        }
        if let Some(mut count) = self.add_rows.take() {
            let mut open = true;
            let mut save = false;
            egui::Window::new(t("Add Rows", "添加行"))
                .open(&mut open)
                .collapsible(false)
                .show(ctx, |ui| {
                    ui.label(t("Number of rows to add", "要添加的行数"));
                    ui.add(egui::DragValue::new(&mut count).range(1..=1_000_000));
                    save = ui.button(t("OK", "确定")).clicked();
                });
            if save {
                self.submit(native!({"op":"add_rows","count":count}));
            } else if open {
                self.modal_view = self.tab;
                self.add_rows = Some(count);
            }
        }
        if self.preferences_open {
            if self.prefs_dialog.is_none() {
                self.prefs_dialog = Some(PrefsDialog::new(&self.prefs));
            }
            let mut open = true;
            if let Some(prefs) = self.prefs_dialog.as_mut().unwrap().show(ctx, &mut open) {
                self.apply_preferences(ctx, prefs);
            }
            self.preferences_open = open;
            if !open {
                self.prefs_dialog = None;
            }
        }
        egui::Window::new(t("About QingFeng", "关于清风 · QingFeng"))
            .open(&mut self.about_open)
            .resizable(false)
            .show(ctx, |ui| {
                ui.vertical_centered(|ui| {
                    ui.add_space(4.0);
                    crate::icons::application_logo(ui, 112.0);
                    ui.add_space(6.0);
                    ui.heading(t("QingFeng 0.0.1", "清风 · QingFeng 0.0.1"));
                    ui.label(
                        RichText::new(t("Let patterns emerge.", "清风拂来，洞见自生"))
                            .italics()
                            .color(Color32::from_gray(90)),
                    );
                    ui.add_space(4.0);
                    ui.label(t(
                        "Open-Source Interactive Statistical Discovery & DOE Workbench",
                        "开源交互式统计发现与实验设计工作台",
                    ));
                    ui.hyperlink_to("https://jdoe.dpdns.org", "https://jdoe.dpdns.org");
                    ui.add_space(4.0);
                    ui.separator();
                    ui.weak("MIT License • Rust / egui • Julia • jlrs");
                });
            });
    }

    fn set_scale(&mut self, ctx: &egui::Context, scale: f32) {
        if !scale.is_finite() || scale <= 0.0 {
            return;
        }
        let mut prefs = self.prefs.clone();
        prefs.ui_scale = scale;
        match prefs.save() {
            Ok(()) => self.apply_preferences(ctx, prefs),
            Err(error) => self.error = error,
        }
    }
    fn copy_cell(&self, ctx: &egui::Context) {
        if let Some((row, col)) = self.selected_cell {
            if let Some(value) = self.display_index(row)
                .and_then(|r| self.display_page().rows.get(r))
                .and_then(|r| r.get(col))
            {
                ctx.copy_text(value.clone());
            }
        }
    }
    fn shortcuts(&mut self, ctx: &egui::Context) {
        if let Some(scale) = crate::preferences::zoom_shortcut(ctx, self.prefs.ui_scale) {
            self.set_scale(ctx, scale);
        }
        if self.confirm_replace.is_some()
            || self.after_save.is_some()
            || self.picker.is_some()
            || self.quick_open.is_some()
            || self.database.is_some()
            || self.row_filter.is_some()
            || self.row_statistics.is_some()
            || self.row_menu_dialog.is_some()
            || (cfg!(test) && self.formula_editor.is_some())
            || self.column_dialog.is_some()
            || self.row_editor.is_some()
            || self.evaluate_design.is_some()
            || self.compare_designs.is_some()
            || (cfg!(test) && self.fit_model.is_some())
            || self.oc_curve.is_some()
            || (cfg!(test) && self.tables_dialog.is_some())
            || (cfg!(test) && self.classical_doe.is_some())
            || (cfg!(test) && self.sample_size.is_some())
            || (cfg!(test) && self.doc_dialog.is_some())
            || self.set_title.is_some()
            || self.excel_import.is_some()
            || self.preferences_open
        {
            return;
        }
        let key = |key| ctx.input_mut(|i| i.consume_key(egui::Modifiers::CTRL, key));
        if ctx.input_mut(|i| {
            i.consume_key(egui::Modifiers::CTRL | egui::Modifiers::SHIFT, egui::Key::Y)
        }) {
            self.scripts
                .new_document(ScriptLanguage::Julia, String::new());
        }
        if ctx.input_mut(|i| {
            i.consume_key(egui::Modifiers::CTRL | egui::Modifiers::SHIFT, egui::Key::L)
        }) {
            self.activate_view(ctx, Tab::Script);
        }
        if key(egui::Key::Comma) {
            self.modal_view = self.tab;
            self.help_palette = Some(crate::productivity_dialogs::HelpPaletteDialog::new(
                crate::productivity_dialogs::HelpTab::Search,
            ));
        }
        if key(egui::Key::T) {
            self.scripts
                .new_document(ScriptLanguage::Jsl, String::new());
        }
        if key(egui::Key::Q) {
            self.submit(native!({"op":"app_quit"}));
        }
        if key(egui::Key::Num1) {
            self.activate_view(ctx, Tab::Home);
        }
        if key(egui::Key::Num2) {
            // Window List lives in the Home window.
            self.activate_view(ctx, Tab::Home);
        }
        if key(egui::Key::Num3) {
            self.activate_view(ctx, Tab::Report);
        }
        if key(egui::Key::Num4) {
            self.activate_view(ctx, Tab::Script);
        }
        if key(egui::Key::F) {
            if self.tab == Tab::Home {
                self.show_view(Tab::Home);
                self.focus_filter = true;
            } else {
                self.modal_view = self.tab;
                let dlg = self.find_replace.get_or_insert_with(Default::default);
                dlg.show_replace = false;
                dlg.goto_line_mode = false;
            }
        }
        if key(egui::Key::H) && matches!(self.tab, Tab::Data | Tab::Script) {
            self.modal_view = self.tab;
            let dlg = self.find_replace.get_or_insert_with(Default::default);
            dlg.show_replace = true;
            dlg.goto_line_mode = false;
        }
        if !ctx.wants_keyboard_input() && ctx.input_mut(|i| i.consume_key(egui::Modifiers::NONE, egui::Key::F3)) {
            self.run_find_step(false);
        }
        if key(egui::Key::L) && self.last_platform.is_some() && !self.busy {
            self.recall_last_platform();
        }
        if key(egui::Key::W) {
            self.close_view();
        }
        if key(egui::Key::K) {
            self.modal_view = self.tab;
            self.preferences_open = true;
        }
        if !ctx.wants_keyboard_input() && key(egui::Key::C) {
            self.copy_active(ctx);
        }
        if !ctx.wants_keyboard_input() && self.tab == Tab::Data && self.snapshot.loaded && !self.busy {
            let shift_paste = ctx.input_mut(|i| {
                i.consume_key(egui::Modifiers::CTRL | egui::Modifiers::SHIFT, egui::Key::V)
            });
            if shift_paste {
                self.paste_with_column_names(ctx);
            }
            let pending_names = self.pending_paste_with_names;
            let pasted: Option<(String, bool)> = ctx.input_mut(|i| {
                let shift = i.modifiers.shift;
                let mut found = None;
                i.events.retain(|ev| {
                    if found.is_none() {
                        if let egui::Event::Paste(text) = ev {
                            let is_tabular = text.contains('\t')
                                || text.contains('\n')
                                || text.contains('\r')
                                || text.contains(',');
                            if pending_names || shift || is_tabular {
                                found = Some((text.clone(), shift));
                                return false;
                            }
                        }
                    }
                    true
                });
                found
            });
            if let Some((text, shift)) = pasted {
                let with_names = std::mem::take(&mut self.pending_paste_with_names) || shift;
                self.paste_text_into_table(text, with_names);
            }
        }
        if self.online() && !self.busy {
            if ctx.input_mut(|i| {
                i.consume_key(egui::Modifiers::CTRL | egui::Modifiers::SHIFT, egui::Key::D)
            }) {
                self.database = Some(DatabaseDialog::default());
                self.modal_view = self.tab;
            }
            if key(egui::Key::O) {
                self.open_picker(false);
            }
            if ctx.input_mut(|i| {
                i.consume_key(egui::Modifiers::ALT | egui::Modifiers::SHIFT, egui::Key::O)
            }) {
                self.quick_open = Some(String::new());
                self.modal_view = self.tab;
            }
            if key(egui::Key::S) && self.snapshot.loaded && self.tab == Tab::Data {
                self.save_current();
            }
            if key(egui::Key::N) {
                self.new_table();
            }
            if ctx.input_mut(|i| i.consume_key(egui::Modifiers::NONE, egui::Key::F5))
                || (!ctx.wants_keyboard_input() && key(egui::Key::D))
            {
                self.submit(native!({"op":"refresh"}));
            }
        }
    }
}

impl Workbench {
    fn view_open(&self, view: Tab) -> bool {
        match view {
            Tab::Home => true,
            Tab::Data => self.data_open,
            Tab::Report => self.report_open,
            Tab::Script => self.script_open,
            Tab::Design => self.design_open,
            Tab::EasyDoe => self.easy_doe_open,
            Tab::Augment => self.augment_open,
            Tab::Screening => self.screening_open,
            Tab::ScreeningFit => self.screening_fit_open,
        }
    }

    fn viewport_id_for(view: Tab) -> egui::ViewportId {
        match view {
            Tab::Home => egui::ViewportId::ROOT,
            Tab::Screening => egui::ViewportId::from_hash_of("screening_window"),
            Tab::ScreeningFit => egui::ViewportId::from_hash_of("screening_fit_window"),
            Tab::Augment => egui::ViewportId::from_hash_of("augment_window"),
            Tab::EasyDoe => egui::ViewportId::from_hash_of("easy_doe_window"),
            Tab::Design => egui::ViewportId::from_hash_of("design_window"),
            Tab::Data => egui::ViewportId::from_hash_of("data_window"),
            Tab::Report => egui::ViewportId::from_hash_of("report_window"),
            Tab::Script => egui::ViewportId::from_hash_of("script_window"),
        }
    }

    fn window_title_for(&self, view: Tab) -> String {
        match view {
            Tab::Home => t("QingFeng Home", "QingFeng 主窗口").into(),
            Tab::Screening => t("Definitive Screening Design - QingFeng", "确定性筛选设计 - QingFeng").into(),
            Tab::ScreeningFit => t("Fit Definitive Screening - QingFeng", "拟合确定性筛选 - QingFeng").into(),
            Tab::Augment => t("DOE - Augment Design - QingFeng", "实验设计 - 扩充设计 - QingFeng").into(),
            Tab::EasyDoe => t("Easy DOE - QingFeng", "轻松实验设计 - QingFeng").into(),
            Tab::Design => t("DOE - Custom Design - QingFeng", "实验设计 - 定制设计 - QingFeng").into(),
            Tab::Data => format!("{} - QingFeng", self.snapshot.title),
            Tab::Report => format!("{} - QingFeng", self.snapshot.report.title),
            Tab::Script => t("Log - QingFeng", "日志 - QingFeng").into(),
        }
    }

    #[cfg(target_os = "linux")]
    fn window_captions_for(&self, view: Tab) -> Vec<String> {
        match view {
            Tab::Home => vec!["QingFeng Home".into(), "QingFeng 主窗口".into()],
            _ => vec![self.window_title_for(view)],
        }
    }

    fn activate_view(&mut self, ctx: &egui::Context, view: Tab) {
        #[cfg(target_os = "linux")]
        let was_open = self.view_open(view) && !self.window_hidden.contains(&view);
        self.show_view(view);
        let id = Self::viewport_id_for(view);
        // Only send viewport commands to already-created windows; newly opened
        // child viewports receive initial focus from `show_viewport_immediate`
        // + `self.focus_view` on their first frame (sending commands before
        // winit creates the surface can crash some Wayland/GL drivers).
        #[cfg(target_os = "linux")]
        let send_now = was_open || view == Tab::Home;
        #[cfg(not(target_os = "linux"))]
        let send_now = true;
        if send_now {
            ctx.send_viewport_cmd_to(id, egui::ViewportCommand::Minimized(false));
            ctx.send_viewport_cmd_to(id, egui::ViewportCommand::Visible(true));
            ctx.send_viewport_cmd_to(id, egui::ViewportCommand::Focus);
            ctx.request_repaint_of(id);
        }
        ctx.request_repaint_of(egui::ViewportId::ROOT);
        #[cfg(target_os = "linux")]
        if !cfg!(test)
            && was_open
            && std::env::var_os("WAYLAND_DISPLAY").is_some_and(|v| !v.is_empty())
        {
            activate_window_on_wayland(ctx, id, self.window_captions_for(view));
        }
    }

    fn show_view(&mut self, view: Tab) {
        if !self.view_open(view) {
            self.window_opened.insert(view, std::time::Instant::now());
        }
        match view {
            Tab::Home => {}
            Tab::Data => self.data_open = true,
            Tab::Report => self.report_open = true,
            Tab::Script => self.script_open = true,
            Tab::Design => self.design_open = true,
            Tab::EasyDoe => self.easy_doe_open = true,
            Tab::Augment => self.augment_open = true,
            Tab::Screening => self.screening_open = true,
            Tab::ScreeningFit => self.screening_fit_open = true,
        }
        self.window_hidden.remove(&view);
        self.window_minimize.insert(view, false);
        self.window_used.insert(view, std::time::Instant::now());
        self.focus_view = Some(view);
    }
    fn close_view(&mut self) {
        match self.tab {
            Tab::Home => {}
            Tab::Data => self.submit(native!({"op":"close"})),
            Tab::Report => self.report_open = false,
            Tab::Script => self.script_open = false,
            Tab::Design => {
                self.design_open = false;
                self.custom_design.close_explorer();
            }
            Tab::EasyDoe => self.easy_doe_open = false,
            Tab::Augment => self.augment_open = false,
            Tab::Screening => self.screening_open = false,
            Tab::ScreeningFit => self.screening_fit_open = false,
        }
    }
    fn surface(&mut self, ctx: &egui::Context, view: Tab) {
        if !self.prefs_applied {
            self.apply_preferences(ctx, self.prefs.clone());
        }
        // eframe's immediate Glow viewports clear to transparent black. Panel
        // geometry can leave gaps for a frame while dragging/resizing/zooming;
        // cover the complete viewport independently of that geometry.
        ctx.layer_painter(egui::LayerId::background()).rect_filled(
            ctx.viewport_rect(),
            0.0,
            Color32::from_gray(247),
        );
        if ctx.input(|i| i.pointer.any_down()) {
            ctx.request_repaint_after(Duration::from_millis(16));
        }
        self.tab = view;
        if ctx.wants_keyboard_input() { self.clipboard_focus=ctx.memory(|m|m.focused()); }
        let focused = ctx.input(|i| i.focused);
        if focused && !self.window_focused.get(&view).copied().unwrap_or(false) {
            self.window_used.insert(view, std::time::Instant::now());
        }
        self.window_focused.insert(view, focused);
        let blocked = self.confirm_replace.is_some()
            || self.after_save.is_some()
            || self.picker.is_some()
            || self.quick_open.is_some()
            || self.database.is_some()
            || self.row_filter.is_some()
            || self.row_statistics.is_some()
            || self.row_menu_dialog.is_some()
            || (cfg!(test) && self.formula_editor.is_some())
            || self.column_dialog.is_some()
            || self.row_editor.is_some()
            || self.evaluate_design.is_some()
            || self.compare_designs.is_some()
            || (cfg!(test) && self.fit_model.is_some())
            || self.oc_curve.is_some()
            || (cfg!(test) && self.tables_dialog.is_some())
            || (cfg!(test) && self.classical_doe.is_some())
            || (cfg!(test) && self.sample_size.is_some())
            || (cfg!(test) && self.doc_dialog.is_some())
            || self.set_title.is_some()
            || self.excel_import.is_some()
            || self.preferences_open;
        if view == Tab::Data && self.focus_grid && !self.busy && !blocked {
            // Tab may schedule egui's previous widget for the following frame.
            // Reclaim keyboard input in the data viewport after Julia completes.
            ctx.memory_mut(|m| m.stop_text_input());
            self.focus_grid = false;
        }
        if view == Tab::Home && self.focus_filter {
            ctx.memory_mut(|m| m.request_focus(egui::Id::new("home_filter")));
            self.focus_filter = false;
        }
        self.shortcuts(ctx);
        if view != Tab::Home {
            if let Some(minimized) = self.window_minimize.remove(&view) {
                ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(minimized));
            }
            if ctx.input(|i| i.viewport().minimized).unwrap_or(false) {
                self.window_minimized.insert(view);
            } else {
                self.window_minimized.remove(&view);
            }
        }
        if self.focus_view == Some(view) {
            ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(false));
            ctx.send_viewport_cmd(egui::ViewportCommand::Visible(true));
            ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
            self.focus_view = None;
        }
        if self.busy || self.loading() {
            ctx.request_repaint_after(Duration::from_millis(50));
        }
        egui::TopBottomPanel::top(egui::Id::new(("menus", ctx.viewport_id(), view)))
            .frame(
                egui::Frame::new()
                    .fill(Color32::from_gray(248))
                    .inner_margin(egui::Margin::symmetric(6, 2)),
            )
            .show(ctx, |ui| {
                ui.add_enabled_ui(!blocked, |ui| {
                    self.menus(ui, ctx);
                    if view==Tab::Home {self.toolbar(ui);}else{self.data_toolbar(ui);}
                });
            });
        let blocked = self.confirm_replace.is_some()
            || self.after_save.is_some()
            || self.picker.is_some()
            || self.quick_open.is_some()
            || self.database.is_some()
            || self.row_filter.is_some()
            || self.row_statistics.is_some()
            || self.row_menu_dialog.is_some()
            || (cfg!(test) && self.formula_editor.is_some())
            || self.column_dialog.is_some()
            || self.row_editor.is_some()
            || self.evaluate_design.is_some()
            || self.compare_designs.is_some()
            || (cfg!(test) && self.fit_model.is_some())
            || self.oc_curve.is_some()
            || (cfg!(test) && self.tables_dialog.is_some())
            || (cfg!(test) && self.classical_doe.is_some())
            || (cfg!(test) && self.sample_size.is_some())
            || (cfg!(test) && self.doc_dialog.is_some())
            || self.set_title.is_some()
            || self.excel_import.is_some()
            || self.preferences_open;
        // Keep the same viewport geometry during every request. Inserting this
        // panel only while busy moved the table, sidebar split and modal anchor.
        if self.show_status_bar {
            let status_height = egui::TextStyle::Body.resolve(&ctx.style()).size.max(16.0) + 12.0;
            egui::TopBottomPanel::bottom(egui::Id::new(("status", ctx.viewport_id(), view)))
                .exact_height(status_height).show(
                ctx,
                |ui| {
                    // Status text at the left; window shortcuts at the right edge.
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        self.status_tools = [egui::Rect::NOTHING; 2];
                        if matches!(view, Tab::Report | Tab::ScreeningFit) && self.snapshot.loaded {
                            let data = crate::icons::button(ui, crate::icons::Icon::NewTable, "", true)
                                .on_hover_text(t("View Associated Data", "查看相关的数据"));
                            self.status_tools[1] = data.rect;
                            if data.clicked() {
                                self.activate_view(ctx, Tab::Data);
                            }
                        }
                        if view != Tab::Home {
                            let home = crate::icons::button(ui, crate::icons::Icon::Home, "", true)
                                .on_hover_text(t("QingFeng Home Window", "QingFeng 主窗口"));
                            self.status_tools[0] = home.rect;
                            if home.clicked() {
                                self.activate_view(ctx, Tab::Home);
                            }
                            ui.separator();
                        }
                        ui.with_layout(egui::Layout::left_to_right(egui::Align::Center), |ui| {
                            if self.busy || self.loading() {
                                ui.spinner();
                            }
                            if !self.error.is_empty() {
                                if ui.small_button(t("Dismiss", "关闭提示")).clicked() {
                                    self.error.clear();
                                }
                                ui.add(egui::Label::new(RichText::new(&self.error).color(RED)).truncate())
                                    .on_hover_text(&self.error);
                            } else if self.loading() {
                                let status = self.startup_status();
                                ui.add(egui::Label::new(&status).truncate()).on_hover_text(&status);
                            } else if self.busy {
                                ui.add(egui::Label::new(&self.status).truncate()).on_hover_text(&self.status);
                            } else {
                                ui.weak(t("Ready", "就绪"));
                            }
                        });
                    });
                },
            );
        }
        if view == Tab::Data && self.snapshot.loaded && self.show_thumbnail_panel {
            egui::TopBottomPanel::bottom(egui::Id::new(("thumbnail_panel", ctx.viewport_id())))
                .show(ctx, |ui| {
                    ui.horizontal(|ui| {
                        ui.strong(t("Thumbnail Panel", "缩略图面板"));
                        ui.separator();
                        ui.small(format!(
                            "{} × {} | {}: {} | {}: {} | {}: {}",
                            self.snapshot.page.total,
                            self.snapshot.columns.len(),
                            t("Selected", "选定"),
                            self.snapshot.rows_panel.selected,
                            t("Excluded", "排除"),
                            self.snapshot.rows_panel.excluded,
                            t("Hidden", "隐藏"),
                            self.snapshot.rows_panel.hidden,
                        ));
                    });
                });
        }
        if view == Tab::Data && self.snapshot.loaded && !self.snapshot.import_warnings.is_empty() {
            egui::TopBottomPanel::top("import_notes").show(ctx, |ui| {
                egui::CollapsingHeader::new(t("Import Notes", "导入说明")).default_open(true).show(ui, |ui| {
                    for note in &self.snapshot.import_warnings {
                        let text = match note.as_str() {
                            "JMP row states are preserved as raw metadata and have not been applied; review row exclusions before analysis." => t("Imported row states were not applied. Review excluded rows before analysis.", "尚未应用导入的行状态，请在分析前检查需要排除的行。"),
                            "JMP formulas are stored as cached values and are not recalculated." => t("Imported formula columns show saved values and are not recalculated.", "导入的公式列显示文件中保存的结果，暂不重新计算。"),
                            _ => note.as_str(),
                        };
                        ui.label(text);
                    }
                });
            });
        }
        if view == Tab::Data && self.snapshot.loaded {
            egui::TopBottomPanel::bottom("table_navigation")
                .frame(egui::Frame::new().fill(Color32::from_gray(246)))
                .show(ctx, |ui| {
                    ui.horizontal(|ui| {
                        if self.display_page().total > self.display_page().limit.max(100) {
                            let page = self.display_page();
                            let previous = page.offset.saturating_sub(page.limit.max(100));
                            let next = page.offset + page.limit.max(100);
                            let has_previous = page.offset > 0;
                            let has_next = next < page.total;
                            ui.label(format!(
                                "{}–{} / {}",
                                page.offset + 1,
                                page.offset + page.rows.len(),
                                page.total
                            ));
                            if ui
                                .add_enabled(!self.busy && has_previous, egui::Button::new("‹"))
                                .clicked()
                            {
                                if let Some(view)=&mut self.table_filter {view.offset=previous;view.refresh=true;}
                                else {self.submit(native!({"op":"page","offset":previous}));}
                            }
                            if ui
                                .add_enabled(!self.busy && has_next, egui::Button::new("›"))
                                .clicked()
                            {
                                if let Some(view)=&mut self.table_filter {view.offset=next;view.refresh=true;}
                                else {self.submit(native!({"op":"page","offset":next}));}
                            }
                        }
                    });
                });
        }
        if view == Tab::Data && self.snapshot.loaded && self.show_table_sidebar {
            egui::SidePanel::left("table_panels_v2")
                .default_width(178.0)
                .width_range(140.0..=400.0)
                .frame(egui::Frame::new().fill(Color32::from_gray(240)))
                .resizable(true)
                .show(ctx, |ui| {
                    ui.add_enabled_ui(!self.busy && !blocked, |ui| {
                        // Short requests still serialize edits, without fading
                        // the entire data surface out and back on each click.
                        if self.busy && !blocked || self.row_editor.is_some() { ui.set_opacity(1.0); }
                        // At large zoom factors the three panels need more
                        // space than the viewport provides. Scroll the sidebar
                        // instead of allowing its Columns panel to collapse.
                        let height = ui.available_height().max(340.0);
                        egui::ScrollArea::vertical()
                            .id_salt("table_sidebar_scroll")
                            .auto_shrink([false, false])
                            .show(ui, |ui| {
                                ui.set_height(height);
                                self.sidebar(ui);
                            });
                    });
                });
        }
        if view == Tab::Data && self.snapshot.loaded {
            if let Some(mut filter) = self.table_filter.take() {
                let mut request=None;
                egui::SidePanel::right("table_filter_panel").default_width(230.0).width_range(190.0..=420.0).show(ctx,|ui| {
                    ui.add_enabled_ui(!blocked,|ui| {request=filter.show(ui,&self.snapshot,self.busy);});
                });
                self.table_filter=Some(filter);
                if let Some(request)=request {self.submit(request);}
            }
        }
        egui::CentralPanel::default()
            .frame(
                (if view == Tab::Data {
                    egui::Frame::new()
                } else {
                    egui::Frame::central_panel(&ctx.style())
                })
                .fill(if view == Tab::Home {
                    Color32::from_gray(250)
                } else if view == Tab::EasyDoe {
                    Color32::from_gray(248)
                } else {
                    Color32::WHITE
                }),
            )
            .show(ctx, |ui| {
                ui.add_enabled_ui(!blocked, |ui| match view {
                    Tab::Home => {
                        self.home(ui);
                        if self.loading() && !self.demo && !cfg!(test) {
                            egui::Area::new(egui::Id::new("qf_splash_screen"))
                                .anchor(egui::Align2::CENTER_CENTER, egui::Vec2::ZERO)
                                .order(egui::Order::Foreground)
                                .show(ctx, |ui| {
                                    egui::Frame::window(&ctx.style())
                                        .fill(Color32::WHITE)
                                        .inner_margin(egui::Margin::symmetric(36, 28))
                                        .show(ui, |ui| {
                                            ui.set_min_width(320.0);
                                            ui.vertical_centered(|ui| {
                                                crate::icons::application_logo(ui, 112.0);
                                                ui.add_space(8.0);
                                                ui.heading(t("QingFeng", "清风 · QingFeng"));
                                                ui.add_space(2.0);
                                                ui.label(
                                                    RichText::new(t(
                                                        "Let patterns emerge.",
                                                        "清风拂来，洞见自生",
                                                    ))
                                                    .italics()
                                                    .color(Color32::from_gray(90)),
                                                );
                                                ui.add_space(12.0);
                                                ui.horizontal(|ui| {
                                                    ui.spinner();
                                                    ui.weak(self.startup_status());
                                                });
                                            });
                                        });
                                });
                        }
                    }
                    Tab::Data => {
                        let selecting=self.active_request.as_ref().is_some_and(|r|(r["op"]=="column_stats" || r["op"]=="table_summary") || r["op"]=="row_state" && r["kind"]=="select");
                        ui.add_enabled_ui(!self.busy || selecting, |ui| {
                            if self.busy && !blocked || self.row_editor.is_some() { ui.set_opacity(1.0); }
                            if let Some(mut filter)=self.table_filter.take() {
                                let (close,save)=filter.header(ui,self.busy);
                                let request=save.then(||filter.request(true));
                                if !close {self.table_filter=Some(filter);}
                                if let Some(request)=request {self.submit(request);}
                            }
                            self.data(ui);
                        });
                    }
                    Tab::Report => self.report(ui),
                    Tab::Script => self.script(ui),
                    Tab::Design => {
                        if let Some(request) = self.custom_design.show(ui, self.busy || !self.online())
                        {
                            self.submit(request);
                        }
                    }
                    Tab::Screening => {
                        if let Some(request) = self.screening.show(ui, self.busy || !self.online()) { self.submit(request); }
                    }
                    Tab::ScreeningFit => {
                        if let Some(request) = self.screening_fit.show(ui, self.busy || !self.online(), self.snapshot.loaded) { self.submit(request); }
                    }
                    Tab::Augment => {
                        if let Some(request) = self.augment_design.show(ui, self.busy || !self.online()) {
                            if request["op"] == "augment_design_choose" {
                                self.open_augment_picker();
                            } else {
                                self.submit(request);
                            }
                        }
                    }
                    Tab::EasyDoe => {
                        if let Some(request) = self.easy_doe.show(ui, self.busy || !self.online()) {
                            if request["file_dialog"].as_bool() == Some(true) {
                                self.open_picker(request["op"] == "easy_doe_definition_save");
                                if let Some(picker) = &mut self.picker {
                                    picker.for_easy_doe(request["title"].as_str().unwrap_or("Easy DOE"),
                                        &format!("{}.qf", request["part"]));
                                }
                                self.picker_easy = Some(request);
                            } else {
                                self.submit(request);
                            }
                        }
                    }
                });
            });
        if self.modal_view == view {
            self.dialogs(ctx);
        }
    }
    fn tool_viewports(&mut self, ctx: &egui::Context) {
        if cfg!(test) {
            return;
        }
        if self.design_open && self.custom_design.explorer_open() {
            let id = egui::ViewportId::from_hash_of("design_explorer_report");
            ctx.show_viewport_immediate(
                id,
                egui::ViewportBuilder::default()
                    .with_icon(crate::icons::application_icon())
                    .with_app_id("org.qingfeng.QingFeng")
                    .with_title(t("Report: Design Explorer - QingFeng", "报表：设计探索器 - QingFeng"))
                    .with_inner_size([825.0, 850.0])
                    .with_min_inner_size([520.0, 420.0]),
                |child, _class| {
                    if child.input(|input| input.viewport().close_requested()) {
                        self.custom_design.close_explorer();
                        return;
                    }
                    egui::TopBottomPanel::top(egui::Id::new(("explorer_menus", id))).show(child, |ui| {
                        self.menus(ui, child);
                        self.toolbar(ui);
                    });
                    egui::CentralPanel::default()
                        .frame(egui::Frame::new().fill(Color32::from_gray(248)).inner_margin(8))
                        .show(child, |ui| {
                            if self.busy { ui.spinner(); }
                            if !self.error.is_empty() { ui.colored_label(RED, &self.error); }
                            let busy = self.busy || !self.online();
                            if let Some(request) = self.custom_design.show_explorer(ui, busy) {
                                self.submit(request);
                            }
                        });
                },
            );
        }
        // 1. Classical / Special Purpose DOE (incl. DOE - Full Factorial Design)
        if let Some(mut dialog) = self.classical_doe.take() {
            let is_ff = dialog.kind == crate::classical_doe::ClassicalKind::FullFactorial;
            let title = if is_ff {
                format!("DOE - {} - QingFeng", dialog.kind.title())
            } else {
                format!("{} - QingFeng", dialog.kind.title())
            };
            let id = egui::ViewportId::from_hash_of(("classical_doe_os_win", dialog.kind.id()));
            let size = if is_ff { [960.0, 680.0] } else { [760.0, 620.0] };
            let mut keep = true;
            let mut req = None;
            ctx.show_viewport_immediate(
                id,
                egui::ViewportBuilder::default()
                    .with_icon(crate::icons::application_icon())
                    .with_app_id("org.qingfeng.QingFeng")
                    .with_title(title)
                    .with_inner_size(size)
                    .with_min_inner_size([560.0, 420.0])
                    .with_resizable(true),
                |child, _class| {
                    if child.input(|i| i.viewport().close_requested()) {
                        keep = false;
                        return;
                    }
                    egui::TopBottomPanel::top(egui::Id::new(("cdoe_menus", id)))
                        .frame(
                            egui::Frame::new()
                                .fill(Color32::from_gray(248))
                                .inner_margin(egui::Margin::symmetric(6, 2)),
                        )
                        .show(child, |ui| {
                            self.menus(ui, child);
                        });
                    egui::CentralPanel::default()
                        .frame(egui::Frame::new().fill(Color32::from_gray(247)).inner_margin(10))
                        .show(child, |ui| {
                            let (r, k) = dialog.show_ui(ui, self.busy);
                            req = r;
                            keep = k;
                        });
                },
            );
            if keep { self.classical_doe = Some(dialog); }
            if let Some(r) = req { self.submit(r); }
        }

        // 2. Fit Model specification window
        if let Some(mut dialog) = self.fit_model.take() {
            let mut keep = true;
            let mut req = None;
            let id = egui::ViewportId::from_hash_of("fit_model_os_win");
            ctx.show_viewport_immediate(
                id,
                egui::ViewportBuilder::default()
                    .with_icon(crate::icons::application_icon())
                    .with_app_id("org.qingfeng.QingFeng")
                    .with_title(format!("{} - QingFeng", t("Fit Model", "拟合模型")))
                    .with_inner_size([840.0, 640.0])
                    .with_min_inner_size([540.0, 400.0])
                    .with_resizable(true),
                |child, _class| {
                    if child.input(|i| i.viewport().close_requested()) {
                        keep = false;
                        return;
                    }
                    egui::CentralPanel::default()
                        .frame(egui::Frame::new().fill(Color32::from_gray(248)).inner_margin(10))
                        .show(child, |ui| {
                            req = dialog.show_ui(ui, child, &self.snapshot, self.busy);
                        });
                },
            );
            if keep { self.fit_model = Some(dialog); }
            if let Some(r) = req { self.submit(r); }
        }

        // 3. Tables operations & QingFeng Query Builder
        if let Some(mut dialog) = self.tables_dialog.take() {
            let mut keep = true;
            let mut req = None;
            let id = egui::ViewportId::from_hash_of(("tables_op_os_win", dialog.command.label()));
            let title = format!("{} — {} - QingFeng", t("Tables", "表"), dialog.command.label());
            let size = if dialog.command == crate::table_menu::Command::QueryBuilder {
                [880.0, 640.0]
            } else {
                [680.0, 520.0]
            };
            ctx.show_viewport_immediate(
                id,
                egui::ViewportBuilder::default()
                    .with_icon(crate::icons::application_icon())
                    .with_app_id("org.qingfeng.QingFeng")
                    .with_title(title)
                    .with_inner_size(size)
                    .with_min_inner_size([520.0, 380.0])
                    .with_resizable(true),
                |child, _class| {
                    if child.input(|i| i.viewport().close_requested()) {
                        keep = false;
                        return;
                    }
                    egui::CentralPanel::default()
                        .frame(egui::Frame::new().fill(Color32::from_gray(247)).inner_margin(10))
                        .show(child, |ui| {
                            egui::ScrollArea::vertical().id_salt("tables_os_scroll").show(ui, |ui| {
                                let (r, k) = dialog.show_ui(ui, &self.snapshot, self.busy);
                                req = r;
                                keep = k;
                            });
                        });
                },
            );
            if keep { self.tables_dialog = Some(dialog); }
            if let Some(r) = req { self.submit(r); }
        }

        // 4. Bayes Opt Simulator
        if let Some(mut dialog) = self.bayesopt_sim.take() {
            let mut keep = true;
            let mut req = None;
            let id = egui::ViewportId::from_hash_of("bayesopt_sim_os_win");
            ctx.show_viewport_immediate(
                id,
                egui::ViewportBuilder::default()
                    .with_icon(crate::icons::application_icon())
                    .with_app_id("org.qingfeng.QingFeng")
                    .with_title(format!("{} - QingFeng", t("Bayes Opt Simulator", "贝叶斯优化模拟器")))
                    .with_inner_size([840.0, 620.0])
                    .with_min_inner_size([580.0, 420.0])
                    .with_resizable(true),
                |child, _class| {
                    if child.input(|i| i.viewport().close_requested()) {
                        keep = false;
                        return;
                    }
                    egui::CentralPanel::default()
                        .frame(egui::Frame::new().fill(Color32::from_gray(247)).inner_margin(10))
                        .show(child, |ui| {
                            egui::ScrollArea::vertical().id_salt("bo_os_scroll").show(ui, |ui| {
                                let (r, k) = dialog.show_ui(ui, &self.snapshot, self.busy);
                                req = r;
                                keep = k;
                            });
                        });
                },
            );
            if keep { self.bayesopt_sim = Some(dialog); }
            if let Some(r) = req { self.submit(r); }
        }

        // 4b. Bayesian Optimization Launch Dialog
        if let Some(mut dialog) = self.bayesopt_launch.take() {
            let mut keep = true;
            let mut req = None;
            let id = egui::ViewportId::from_hash_of("bayesopt_launch_os_win");
            ctx.show_viewport_immediate(
                id,
                egui::ViewportBuilder::default()
                    .with_icon(crate::icons::application_icon())
                    .with_app_id("org.qingfeng.QingFeng")
                    .with_title(format!("{} - QingFeng", t("Bayesian Optimization", "贝叶斯优化")))
                    .with_inner_size([800.0, 560.0])
                    .with_min_inner_size([620.0, 420.0])
                    .with_resizable(true),
                |child, _class| {
                    if child.input(|i| i.viewport().close_requested()) {
                        keep = false;
                        return;
                    }
                    egui::CentralPanel::default()
                        .frame(egui::Frame::new().fill(Color32::from_gray(247)).inner_margin(10))
                        .show(child, |ui| {
                            egui::ScrollArea::vertical().id_salt("bo_launch_os_scroll").show(ui, |ui| {
                                let (r, k) = dialog.show_ui(ui, &self.snapshot, self.busy);
                                req = r;
                                keep = k;
                            });
                        });
                },
            );
            if dialog.open_simulator_requested {
                self.bayesopt_sim = Some(crate::bayesopt_sim::BayesOptSimDialog::new(&self.snapshot));
            }
            if dialog.browse_candidate_requested {
                let root = std::env::var_os("QF_ROOT")
                    .map(PathBuf::from)
                    .unwrap_or_else(|| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(".."));
                let dir = self
                    .saved_path
                    .as_deref()
                    .and_then(|p| std::path::Path::new(p).parent().map(std::path::Path::to_path_buf))
                    .unwrap_or_else(|| {
                        if self.prefs.default_directory.is_empty() {
                            root.join("examples")
                        } else {
                            PathBuf::from(&self.prefs.default_directory)
                        }
                    });
                self.bo_cand_picker = Some((crate::files::FilePicker::new(false, &dir, ""), false));
            }
            if keep { self.bayesopt_launch = Some(dialog); }
            if let Some(r) = req { self.submit(r); }
        }

        // 4c. Bayesian Optimization Platform Report Window
        if let Some(mut win) = self.bayesopt_platform.take() {
            let mut keep = true;
            let mut req = None;
            let title = format!(
                "{} — {} - QingFeng",
                t("Bayesian Optimization", "贝叶斯优化"),
                win.bo["table_name"].as_str().unwrap_or("Data Table")
            );
            let id = egui::ViewportId::from_hash_of("bayesopt_platform_os_win");
            ctx.show_viewport_immediate(
                id,
                egui::ViewportBuilder::default()
                    .with_icon(crate::icons::application_icon())
                    .with_app_id("org.qingfeng.QingFeng")
                    .with_title(title)
                    .with_inner_size([1120.0, 760.0])
                    .with_min_inner_size([760.0, 520.0])
                    .with_resizable(true),
                |child, _class| {
                    if child.input(|i| i.viewport().close_requested()) {
                        keep = false;
                        return;
                    }
                    egui::CentralPanel::default()
                        .frame(egui::Frame::new().fill(Color32::from_gray(247)).inner_margin(10))
                        .show(child, |ui| {
                            req = win.show_ui(child, ui, self.busy);
                        });
                },
            );
            if win.browse_candidate_requested {
                let root = std::env::var_os("QF_ROOT")
                    .map(PathBuf::from)
                    .unwrap_or_else(|| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(".."));
                let dir = self
                    .saved_path
                    .as_deref()
                    .and_then(|p| std::path::Path::new(p).parent().map(std::path::Path::to_path_buf))
                    .unwrap_or_else(|| {
                        if self.prefs.default_directory.is_empty() {
                            root.join("examples")
                        } else {
                            PathBuf::from(&self.prefs.default_directory)
                        }
                    });
                self.bo_cand_picker = Some((crate::files::FilePicker::new(false, &dir, ""), true));
            }
            if win.open_launch_requested {
                self.bayesopt_launch = Some(crate::bayesopt_platform::BayesOptLaunchDialog::new(&self.snapshot));
            }
            if win.open_simulator_requested {
                self.bayesopt_sim = Some(crate::bayesopt_sim::BayesOptSimDialog::new(&self.snapshot));
            }
            if keep { self.bayesopt_platform = Some(win); }
            if let Some(r) = req { self.submit(r); }
        }

        // 5. Sample Size Explorers
        if let Some(mut dialog) = self.sample_size.take() {
            let mut keep = true;
            let mut req = None;
            let id = egui::ViewportId::from_hash_of("sample_size_os_win");
            ctx.show_viewport_immediate(
                id,
                egui::ViewportBuilder::default()
                    .with_icon(crate::icons::application_icon())
                    .with_app_id("org.qingfeng.QingFeng")
                    .with_title(format!("{} - QingFeng", t("Sample Size Explorers", "样本大小分析器")))
                    .with_inner_size([640.0, 560.0])
                    .with_min_inner_size([460.0, 380.0])
                    .with_resizable(true),
                |child, _class| {
                    if child.input(|i| i.viewport().close_requested()) {
                        keep = false;
                        return;
                    }
                    egui::CentralPanel::default()
                        .frame(egui::Frame::new().fill(Color32::from_gray(247)).inner_margin(10))
                        .show(child, |ui| {
                            egui::ScrollArea::vertical().id_salt("sse_os_scroll").show(ui, |ui| {
                                let (r, k) = dialog.show_ui(ui, self.busy);
                                req = r;
                                keep = k;
                            });
                        });
                },
            );
            if keep { self.sample_size = Some(dialog); }
            if let Some(r) = req { self.submit(r); }
        }

        // 6. QingFeng Document editors (Journal, Notebook, Workflow, Project, App, Dashboard, Add-In, DB)
        if let Some(mut dialog) = self.doc_dialog.take() {
            let mut keep = true;
            let mut req = None;
            let id = egui::ViewportId::from_hash_of(("doc_os_win", dialog.kind as u8));
            let title = if dialog.kind == crate::documents::DocKind::Journal {
                format!("{} - QingFeng", dialog.title)
            } else {
                format!("{} - QingFeng", dialog.kind.title())
            };
            ctx.show_viewport_immediate(
                id,
                egui::ViewportBuilder::default()
                    .with_icon(crate::icons::application_icon())
                    .with_app_id("org.qingfeng.QingFeng")
                    .with_title(title)
                    .with_inner_size([740.0, 580.0])
                    .with_min_inner_size([500.0, 380.0])
                    .with_resizable(true),
                |child, _class| {
                    if child.input(|i| i.viewport().close_requested()) {
                        keep = false;
                        return;
                    }
                    egui::CentralPanel::default()
                        .frame(egui::Frame::new().fill(Color32::from_gray(247)).inner_margin(10))
                        .show(child, |ui| {
                            egui::ScrollArea::vertical().id_salt("doc_os_scroll").show(ui, |ui| {
                                let (r, k) = dialog.show_ui(ui, self.busy, &self.snapshot.script);
                                req = r;
                                keep = k;
                            });
                        });
                },
            );
            if keep { self.doc_dialog = Some(dialog); }
            if let Some(r) = req { self.submit(r); }
        }

        // 7. Formula Editor standalone OS window (supports OS maximize/minimize/resize)
        if let Some(mut editor) = self.formula_editor.take() {
            let mut keep = true;
            let mut req = None;
            let id = egui::ViewportId::from_hash_of("formula_editor_os_win");
            let title = editor.window_title();
            let focus_now = editor.take_focus_window();
            ctx.show_viewport_immediate(
                id,
                egui::ViewportBuilder::default()
                    .with_icon(crate::icons::application_icon())
                    .with_app_id("org.qingfeng.QingFeng")
                    .with_title(title.clone())
                    .with_inner_size([1240.0, 760.0])
                    .with_min_inner_size([740.0, 500.0])
                    .with_minimize_button(true)
                    .with_maximize_button(true)
                    .with_resizable(true),
                |child, _class| {
                    if child.input(|i| i.viewport().close_requested()) {
                        child.send_viewport_cmd(egui::ViewportCommand::CancelClose);
                        keep = false;
                        return;
                    }
                    if focus_now {
                        child.send_viewport_cmd(egui::ViewportCommand::Minimized(false));
                        child.send_viewport_cmd(egui::ViewportCommand::Visible(true));
                        child.send_viewport_cmd(egui::ViewportCommand::Focus);
                    }
                    egui::CentralPanel::default()
                        .frame(egui::Frame::new().fill(Color32::from_gray(247)).inner_margin(8))
                        .show(child, |ui| {
                            let (r, k) = editor.show_ui(ui, child, &self.snapshot, self.busy);
                            req = r;
                            keep = k;
                        });
                },
            );
            if focus_now {
                #[cfg(target_os = "linux")]
                if !cfg!(test) && std::env::var_os("WAYLAND_DISPLAY").is_some_and(|v| !v.is_empty()) {
                    activate_window_on_wayland(ctx, id, vec![title]);
                }
            }
            if keep { self.formula_editor = Some(editor); }
            if let Some(r) = req { self.submit(r); }
        }
    }
}

impl eframe::App for Workbench {
    fn clear_color(&self, _visuals: &egui::Visuals) -> [f32; 4] {
        Color32::from_gray(247).to_normalized_gamma_f32()
    }

    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        self.frame_pacer.begin_frame();
        self.receive(ctx);
        if ctx.input(|i| i.viewport().close_requested()) && !self.allow_exit {
            ctx.send_viewport_cmd(egui::ViewportCommand::CancelClose);
            self.tab = Tab::Home;
            self.submit(native!({"op":"app_quit"}));
        }
        if self.allow_exit {
            ctx.send_viewport_cmd(egui::ViewportCommand::Close);
        }
        self.surface(ctx, Tab::Home);
        for view in [
            Tab::Screening,
            Tab::ScreeningFit,
            Tab::Augment,
            Tab::EasyDoe,
            Tab::Design,
            Tab::Data,
            Tab::Report,
            Tab::Script,
        ] {
            if !self.view_open(view) || self.window_hidden.contains(&view) {
                continue;
            }
            let title = self.window_title_for(view);
            ctx.show_viewport_immediate(
                Self::viewport_id_for(view),
                egui::ViewportBuilder::default()
                    .with_icon(crate::icons::application_icon())
                    .with_app_id("org.qingfeng.QingFeng")
                    .with_title(title)
                    .with_inner_size(match view {
                        Tab::EasyDoe => [1360.0, 1080.0],
                        Tab::Design => [830.0, 890.0],
                        _ => [1120.0, 760.0],
                    })
                    .with_min_inner_size([700.0, 450.0]),
                |child, _class| {
                    if child.input(|i| i.viewport().close_requested()) {
                        child.send_viewport_cmd(egui::ViewportCommand::CancelClose);
                        self.tab = view;
                        self.close_view();
                    } else {
                        self.surface(child, view);
                    }
                },
            );
        }
        self.data_filter_window(ctx);
        self.tool_viewports(ctx);
        for action in self
            .scripts
            .show(ctx, self.busy || !self.online(), &self.prefs)
        {
            match action {
                crate::scripts::Action::Run {
                    id,
                    language,
                    source,
                } => self.submit(
                    native!({"op":language.operation(),"source":source,"script_document":id}),
                ),
                crate::scripts::Action::QuitReady => self.submit(native!({"op":"app_quit"})),
                crate::scripts::Action::SetScale(scale) => self.set_scale(ctx, scale),
            }
        }
    }
}

/// On Linux Wayland, compositors ignore cross-window `focus_window()` and
/// `Minimized(false)` from another surface. On KDE Plasma 6 (KWin), a tiny
/// ephemeral KWin script un-minimizes and activates the target window without
/// minimizing the current window.
#[cfg(target_os = "linux")]
fn activate_window_on_wayland(
    ctx: &egui::Context,
    target_id: egui::ViewportId,
    captions: Vec<String>,
) {
    let is_kde = std::env::var("XDG_CURRENT_DESKTOP")
        .unwrap_or_default()
        .to_uppercase()
        .contains("KDE");
    let qdbus = if is_kde {
        ["qdbus6", "qdbus"].into_iter().find(|bin| {
            std::env::var_os("PATH").is_some_and(|paths| {
                std::env::split_paths(&paths).any(|dir| dir.join(bin).is_file())
            })
        })
    } else {
        None
    };
    if let Some(bin) = qdbus {
        let Ok(targets_json) = serde_json::to_string(&captions) else {
            return;
        };
        std::thread::spawn(move || {
            static KWIN_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
            static SEQ: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
            let _guard = KWIN_LOCK.lock().unwrap_or_else(|e| e.into_inner());
            let pid = std::process::id();
            let seq = SEQ.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            let script_path = std::env::temp_dir().join(format!(
                "qingfeng-focus-{pid}-{seq}.js",
            ));
            let js = format!(
                "const targets = {targets_json};\n\
                const pid = {pid};\n\
                let target = null;\n\
                for (const w of workspace.windowList()) {{\n\
                    if (targets.indexOf(w.caption) !== -1) {{\n\
                        if (w.pid === pid) {{ target = w; break; }}\n\
                        if (!target) {{ target = w; }}\n\
                    }}\n\
                }}\n\
                if (target) {{\n\
                    target.minimized = false;\n\
                    workspace.activeWindow = target;\n\
                }}\n"
            );
            if std::fs::write(&script_path, js).is_ok() {
                let name = format!("qf_focus_{pid}_{seq}");
                let _ = std::process::Command::new(bin)
                    .args(["org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting.unloadScript", &name])
                    .output();
                if let Ok(out) = std::process::Command::new(bin)
                    .args([
                        "org.kde.KWin",
                        "/Scripting",
                        "org.kde.kwin.Scripting.loadScript",
                        &script_path.to_string_lossy(),
                        &name,
                    ])
                    .output()
                {
                    if out.status.success() {
                        let _ = std::process::Command::new(bin)
                            .args(["org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting.start"])
                            .output();
                        let _ = std::process::Command::new(bin)
                            .args(["org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting.unloadScript", &name])
                            .output();
                    }
                }
                let _ = std::fs::remove_file(&script_path);
            }
        });
    } else if ctx.viewport_id() != target_id {
        // Non-KDE Wayland fallback: step the covering child window aside.
        ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(true));
    }
}

/// The list Julia keeps in `recent.txt` next to the desktop preferences.
fn stored_recent_files() -> Vec<String> {
    if cfg!(test) {
        return Vec::new();
    }
    Prefs::path()
        .ok()
        .and_then(|path| std::fs::read_to_string(path.with_file_name("recent.txt")).ok())
        .map(|text| text.lines().map(str::trim).filter(|line| !line.is_empty()).map(str::to_owned).collect())
        .unwrap_or_default()
}

fn menu(ui: &mut Ui, label: &str, shortcut: &str) -> bool {
    let clicked = ui
        .add(egui::Button::new(label).shortcut_text(shortcut))
        .clicked();
    if clicked {
        ui.close();
    }
    clicked
}
fn model_icon(_column: &Column) -> &'static str {
    ""
}

// The empty remainder is painted as fixed-width virtual columns. Use its
// actual origin after resized/scrolled data columns to find the clicked slot.
fn entry_column_at(rect: egui::Rect, pos: egui::Pos2, existing: usize) -> usize {
    existing + ((pos.x - rect.left()).max(0.0) / TABLE_COLUMN_WIDTH).floor() as usize + 1
}

fn column_list_name(ui: &mut Ui, selected: bool, name: &str, height: f32) -> (egui::Response, f32) {
    let (rect, response) = ui.allocate_exact_size(
        egui::vec2(ui.available_width(), height),
        egui::Sense::click(),
    );
    response.widget_info(|| {
        egui::WidgetInfo::selected(
            egui::WidgetType::SelectableLabel,
            ui.is_enabled(),
            selected,
            name,
        )
    });
    let font = egui::TextStyle::Body.resolve(ui.style());
    let visuals = ui.style().interact_selectable(&response, selected);
    let galley = ui.painter().layout_no_wrap(name.to_owned(), font, visuals.text_color());
    let text_width = galley.size().x;
    if ui.is_rect_visible(rect) {
        let painter = ui.painter().with_clip_rect(ui.clip_rect().intersect(rect));
        if selected || response.hovered() || response.has_focus() {
            painter.rect_filled(rect, 1.0, visuals.weak_bg_fill);
        }
        painter.galley(
            egui::pos2(rect.left() + 3.0, rect.center().y - galley.size().y * 0.5),
            galley,
            visuals.text_color(),
        );
    }
    (response, text_width)
}

fn table_panel_heading(ui: &mut Ui, title: &str) -> egui::Response {
    let height = ui.text_style_height(&egui::TextStyle::Body).max(16.0) + 7.0;
    let (rect, bg_resp) = ui.allocate_exact_size(
        egui::vec2(ui.available_width(), height),
        egui::Sense::hover(),
    );
    ui.painter().rect_filled(rect, 0.0, Color32::from_gray(224));
    ui.painter().hline(
        rect.x_range(),
        rect.bottom() - 0.5,
        egui::Stroke::new(1.0_f32, Color32::from_gray(174)),
    );
    let c = egui::pos2(rect.left() + 12.0, rect.center().y);
    let response = ui.interact(egui::Rect::from_center_size(c, egui::vec2(18.0,18.0)),
        ui.id().with(("table_panel_menu",title)), egui::Sense::click());
    response.widget_info(|| egui::WidgetInfo::labeled(egui::WidgetType::Button,ui.is_enabled(),format!("{title} {}",t("menu","菜单"))));
    ui.painter().add(egui::Shape::convex_polygon(
        vec![
            c + egui::vec2(-4.0, -2.0),
            c + egui::vec2(4.0, -2.0),
            c + egui::vec2(0.0, 3.0),
        ],
        RED,
        egui::Stroke::NONE,
    ));
    let text_left = (rect.left() + 24.0).min(rect.right());
    let text_right = (rect.right() - 8.0).max(text_left);
    let text_rect = egui::Rect::from_min_max(
        egui::pos2(text_left, rect.top()),
        egui::pos2(text_right, rect.bottom()),
    );
    if text_rect.width() > 2.0 {
        let mut job = egui::text::LayoutJob::simple(
            title.to_owned(),
            egui::TextStyle::Body.resolve(ui.style()),
            Color32::from_gray(45),
            text_rect.width(),
        );
        job.wrap.max_rows = 1;
        job.wrap.break_anywhere = true;
        job.wrap.overflow_character = Some('…');
        let galley = ui.painter().layout_job(job);
        let elided = galley.elided;
        let x = (rect.center().x - galley.size().x * 0.5)
            .clamp(text_left, (text_right - galley.size().x).max(text_left));
        let y = rect.center().y - galley.size().y * 0.5;
        ui.painter()
            .with_clip_rect(ui.clip_rect().intersect(text_rect))
            .galley(egui::pos2(x, y), galley, Color32::from_gray(45));
        if elided {
            bg_resp.on_hover_text(title);
        }
    }
    response.on_hover_cursor(egui::CursorIcon::PointingHand)
}

/// Draw the entire allocated cell, including empty spreadsheet space. Grid lines
/// are visual scaffolding; they do not add rows or columns to the Julia table.
fn paint_grid_cell(ui: &Ui, heading: bool, blank_columns: bool) {
    let rect = ui.max_rect();
    let painter = ui.painter();
    if heading {
        painter.rect_filled(rect, 0.0, Color32::from_gray(245));
    }
    let stroke = egui::Stroke::new(1.0_f32, Color32::from_gray(210));
    // Cells clip at their exact bounds; keep the stroke inside so a line on
    // the lower edge is not entirely clipped by the renderer.
    painter.hline(rect.x_range(), rect.bottom() - 0.5, stroke);
    painter.vline(rect.right() - 0.5, rect.y_range(), stroke);
    if blank_columns {
        // At extreme zoom-out, bound drawing work without changing the scale.
        let count = ((rect.width() / TABLE_COLUMN_WIDTH).ceil() as usize).min(4096);
        for column in 1..count {
            let x = rect.left() + column as f32 * TABLE_COLUMN_WIDTH;
            painter.vline(x, rect.y_range(), stroke);
        }
    }
}

fn disclosure_mark(ui: &mut Ui) {
    let (rect, _) = ui.allocate_exact_size(egui::vec2(12.0, 16.0), egui::Sense::hover());
    let center = rect.center();
    ui.painter().add(egui::Shape::convex_polygon(
        vec![
            center + egui::vec2(-4.0, -2.0),
            center + egui::vec2(4.0, -2.0),
            center + egui::vec2(0.0, 3.0),
        ],
        RED,
        egui::Stroke::NONE,
    ));
}
fn model_marker(ui: &mut Ui, column: &Column) -> egui::Response {
    let (rect, response) = ui.allocate_exact_size(egui::vec2(16.0, 20.0), egui::Sense::click());
    let rect = rect.shrink2(egui::vec2(2.0, 4.0));
    if column.modeling == "Continuous" {
        ui.painter().add(egui::Shape::convex_polygon(
            vec![rect.left_bottom(), rect.right_top(), rect.right_bottom()],
            BLUE,
            egui::Stroke::NONE,
        ));
    } else {
        for (i, h) in [0.6, 1.0, 0.8].iter().enumerate() {
            ui.painter().rect_filled(
                egui::Rect::from_min_max(
                    egui::pos2(
                        rect.left() + i as f32 * 4.0,
                        rect.bottom() - rect.height() * h,
                    ),
                    egui::pos2(rect.left() + i as f32 * 4.0 + 3.0, rect.bottom()),
                ),
                0.0,
                RED,
            );
        }
    }
    response
}
fn model_color(column: &Column) -> Color32 {
    if column.modeling == "Continuous" {
        BLUE
    } else {
        RED
    }
}

#[allow(clippy::too_many_arguments)]
fn render_nodes(
    ui: &mut Ui,
    report_seq: u64,
    nodes: &[ReportNode],
    paths: &[String],
    textures: &mut HashMap<String, Result<egui::TextureHandle, String>>,
    tools: &mut crate::workspace_tools::PlotToolState,
    start: usize,
    end: usize,
    missing_plots: &mut Vec<usize>,
) {
    let mut i = start;
    while i < end {
        let node = &nodes[i];
        if node.kind == "outline" {
            let next = subtree_end(nodes, i, end);
            let default_open = node.meta["default_open"].as_bool().unwrap_or(true);
            egui::CollapsingHeader::new(RichText::new(&node.text).strong())
                .id_salt(("report_node", report_seq, node.id))
                .show_background(true)
                .default_open(default_open)
                .show(ui, |ui| {
                    let (pairs, left_width) = match node.meta["layout"].as_str() {
                        Some("control_capability") if ui.clip_rect().width() >= 1050.0 => (1, 390.0),
                        Some("capability") if ui.clip_rect().width() >= 620.0 => (2, 295.0),
                        _ => (0, 0.0),
                    };
                    let mut child = i + 1;
                    for _ in 0..pairs {
                        if child >= next { break; }
                        let right = subtree_end(nodes, child, next);
                        if right >= next { break; }
                        let after = subtree_end(nodes, right, next);
                        ui.horizontal_top(|ui| {
                            ui.vertical(|ui| {
                                ui.set_width(left_width * tools.zoom.max(1.0));
                                render_nodes(ui, report_seq, nodes, paths, textures, tools, child, right, missing_plots);
                            });
                            ui.vertical(|ui| {
                                render_nodes(ui, report_seq, nodes, paths, textures, tools, right, after, missing_plots);
                            });
                        });
                        child = after;
                    }
                    render_nodes(ui, report_seq, nodes, paths, textures, tools, child, next, missing_plots);
                });
            i = next;
            continue;
        }
        match node.kind.as_str() {
            "title" => {
                ui.heading(&node.text);
            }
            "text" => {
                ui.label(&node.text);
            }
            "table" => {
                let label_bg = if ui.visuals().dark_mode {
                    Color32::from_gray(48)
                } else {
                    Color32::from_gray(236)
                };
                let has_name_col = node.rows.iter().any(|r| {
                    r.first().is_some_and(|c| {
                        let s = c.trim();
                        !s.is_empty() && s.parse::<f64>().is_err()
                    })
                });
                let font = egui::TextStyle::Body.resolve(ui.style());
                let ncols = node.columns.len().max(node.rows.first().map_or(0, Vec::len));
                let mut widths = vec![44.0_f32; ncols];
                for (ci, col) in node.columns.iter().enumerate() {
                    let w = ui.painter().layout_no_wrap(col.clone(), font.clone(), Color32::BLACK).size().x * 1.06;
                    widths[ci] = widths[ci].max(w.ceil());
                }
                for row in &node.rows {
                    for (ci, cell) in row.iter().enumerate().take(ncols) {
                        let w = ui.painter().layout_no_wrap(cell.clone(), font.clone(), Color32::BLACK).size().x;
                        widths[ci] = widths[ci].max(w.ceil());
                    }
                }
                egui::Grid::new(("report_table", node.id))
                    .spacing([0.0, 0.0])
                    .show(ui, |ui| {
                        for (ci, col) in node.columns.iter().enumerate() {
                            let w = widths.get(ci).copied().unwrap_or(56.0);
                            egui::Frame::NONE
                                .fill(label_bg)
                                .inner_margin(egui::Margin::symmetric(6, 3))
                                .show(ui, |ui| {
                                    ui.set_width(w);
                                    ui.vertical_centered(|ui| {
                                        ui.strong(col);
                                    });
                                });
                        }
                        ui.end_row();
                        for row in &node.rows {
                            for (ci, cell) in row.iter().enumerate() {
                                let w = widths.get(ci).copied().unwrap_or(56.0);
                                if ci == 0 && has_name_col {
                                    egui::Frame::NONE
                                        .fill(label_bg)
                                        .inner_margin(egui::Margin::symmetric(6, 2))
                                        .show(ui, |ui| {
                                            ui.set_width(w);
                                            ui.label(cell);
                                        });
                                } else {
                                    egui::Frame::NONE
                                        .inner_margin(egui::Margin::symmetric(6, 2))
                                        .show(ui, |ui| {
                                            ui.set_width(w);
                                            ui.vertical_centered(|ui| {
                                                ui.label(cell);
                                            });
                                        });
                                }
                            }
                            ui.end_row();
                        }
                    });
                ui.add_space(10.0);
            }
            "plot" => {
                let plot_width = node.meta["display_width"].as_f64().unwrap_or(650.0) as f32 * tools.zoom;
                if crate::interactive_plot::show(
                    ui,
                    ui.id().with(("iplot", report_seq, node.id)),
                    &node.meta,
                    plot_width.max(280.0),
                ) {
                    i += 1;
                    continue;
                }
                if let Some(plot_idx) = node.plot {
                    if let Some(path) = paths.get(plot_idx) {
                        if path.is_empty() {
                            missing_plots.push(plot_idx);
                            let (rect, _) = ui.allocate_exact_size(egui::vec2(plot_width.min(300.0), 200.0), egui::Sense::hover());
                            ui.painter().rect_filled(rect, 3.0, ui.visuals().faint_bg_color);
                            ui.painter().rect_stroke(
                                rect,
                                3.0,
                                egui::Stroke::new(0.8_f32, ui.visuals().widgets.noninteractive.bg_stroke.color),
                                egui::StrokeKind::Inside,
                            );
                            ui.painter().text(
                                rect.center(),
                                egui::Align2::CENTER_CENTER,
                                t("Rendering plot...", "正在渲染图形..."),
                                egui::FontId::proportional(12.5),
                                ui.visuals().weak_text_color(),
                            );
                            i += 1;
                            continue;
                        }
                        if !textures.contains_key(path) {
                            let result = std::fs::read(path.strip_prefix("file://").unwrap_or(path))
                                .map_err(|e| e.to_string())
                                .and_then(|bytes| {
                                    image::load_from_memory(&bytes).map_err(|e| e.to_string())
                                })
                                .map(|image| {
                                    let rgba = image.to_rgba8();
                                    ui.ctx().load_texture(
                                        path,
                                        egui::ColorImage::from_rgba_unmultiplied(
                                            [rgba.width() as usize, rgba.height() as usize],
                                            &rgba,
                                        ),
                                        egui::TextureOptions::LINEAR,
                                    )
                                });
                            textures.insert(path.clone(), result);
                        }
                        match &textures[path] {
                            Ok(texture) => {
                                let img = ui.add(
                                    egui::Image::new(texture)
                                        .fit_to_original_size(tools.zoom)
                                        .max_width(plot_width),
                                );
                                tools.interact_plot(ui, img.rect, plot_idx);
                            }
                            Err(error) => {
                                ui.colored_label(RED, format!("Could not load plot: {error}"));
                            }
                        }
                    }
                }
            }
            _ => {}
        }
        i += 1;
    }
}

fn platform_label<'a>(name: &str, fallback: &'a str) -> &'a str {
    match name {
        "Distribution" => t("Distribution", "分布"),
        "FitYbyX" => t("Fit Y by X", "以 X 拟合 Y"),
        "FitModel" => t("Fit Model", "拟合模型"),
        "Correlation" => t("Correlation", "相关性"),
        "Multivariate" => t("Multivariate", "多元分析"),
        "PrincipalComponents" => t("Principal Components", "主成分分析"),
        "FactorAnalysis" => t("Factor Analysis", "因子分析"),
        "Discriminant" => t("Discriminant", "判别分析"),
        "HierarchicalCluster" => t("Hierarchical Cluster", "层次聚类"),
        "KMeansCluster" => t("K Means Cluster", "K 均值聚类"),
        "PartialLeastSquares" => t("Partial Least Squares", "偏最小二乘"),
        "ControlChart" => t("Control Chart", "控制图"),
        "Pareto" => t("Pareto Plot", "帕累托图"),
        "DOE" => t("Design of Experiments", "实验设计"),
        "Partition" => t("Partition", "分割"),
        "Profiler" => t("Prediction Profiler", "预测刻画器"),
        "ContourProfiler" => t("Contour Profiler", "等高线刻画器"),
        "Survival" => t("Survival", "生存分析"),
        "LifeDistribution" => t("Life Distribution", "寿命分布"),
        "FitLifeByX" => t("Fit Life by X", "以 X 拟合寿命"),
        "Recurrence" => t("Recurrence", "重复发生分析"),
        "ReliabilityGrowth" => t("Reliability Growth", "可靠性增长"),
        "Degradation" => t("Degradation", "退化"),
        "ReliabilityForecast" => t("Reliability Forecast", "可靠性预测"),
        _ => fallback,
    }
}

/// Render the actual UI with real engine data when no display server is available.
/// This exercises egui layout and input handling; it does not emulate an OS window manager.
pub fn render_table_check(engine: Engine, directory: &std::path::Path) -> Result<(), String> {
    std::fs::create_dir_all(directory).map_err(|e| e.to_string())?;
    let ctx = egui::Context::default();
    configure(&ctx);
    let mut app = Workbench::new(engine, false);
    let wait = |app: &mut Workbench| -> Result<(), String> {
        let started = std::time::Instant::now();
        while app.loading() || app.busy || !app.pending.is_empty() {
            app.receive(&ctx);
            if !app.error.is_empty() {
                return Err(app.error.clone());
            }
            if started.elapsed() > Duration::from_secs(120) {
                return Err("Timed out waiting for Julia".into());
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        Ok(())
    };
    wait(&mut app)?;
    app.apply_preferences(&ctx, Prefs::default());
    app.new_table();
    wait(&mut app)?;
    if !app.data_open || app.snapshot.page.total != 0 || app.snapshot.columns.len() != 1 {
        return Err("New must open a table window with zero rows and one column".into());
    }
    let mut textures = HashMap::new();
    let mut frame = 0;
    let home = ctx.run(
        egui::RawInput {
            screen_rect: Some(egui::Rect::from_min_size(
                egui::Pos2::ZERO,
                egui::vec2(1360.0, 850.0),
            )),
            ..Default::default()
        },
        |ctx| app.surface(ctx, Tab::Home),
    );
    crate::offscreen::render(
        &ctx,
        home,
        &mut textures,
        &directory.join("home.png"),
        1360,
        850,
    )?;
    for (width, height) in [(700, 450), (1120, 760), (1600, 900)] {
        for _ in 0..3 {
            // Use the data viewport's identity and native default/minimum sizes,
            // not just the root Home viewport used by the general preview.
            let output = ctx.run(table_preview_input(width, height, frame), |ctx| {
                app.surface(ctx, Tab::Data)
            });
            frame += 1;
            let extent = check_grid_extent(&output, width, height);
            crate::offscreen::render(
                &ctx,
                output,
                &mut textures,
                &directory.join(format!("new-table-{width}x{height}.png")),
                width,
                height,
            )?;
            extent?;
        }
    }
    app.apply_preferences(
        &ctx,
        Prefs {
            locale: crate::i18n::Locale::SimplifiedChinese,
            ..Prefs::default()
        },
    );
    app.new_table();
    wait(&mut app)?;
    let mut draw = |app: &mut Workbench,
                    name: &str,
                    events: Vec<egui::Event>|
     -> Result<egui::FullOutput, String> {
        let mut input = table_preview_input(1692, 1030, frame);
        let logical = egui::Rect::from_min_size(
            egui::Pos2::ZERO,
            egui::vec2(1692.0, 1030.0) / ctx.zoom_factor(),
        );
        input.screen_rect = Some(logical);
        input
            .viewports
            .get_mut(&input.viewport_id)
            .unwrap()
            .inner_rect = Some(logical);
        frame += 1;
        input.events = events;
        let output = ctx.run(input, |ctx| app.surface(ctx, Tab::Data));
        crate::offscreen::render(
            &ctx,
            output.clone(),
            &mut textures,
            &directory.join(name),
            1692,
            1030,
        )?;
        Ok(output)
    };
    draw(&mut app, "new-table-reference-zh.png", vec![])?;
    let output = draw(&mut app, "new-table-reference-zh.png", vec![])?;
    let cell_center = output
        .shapes
        .iter()
        .find_map(|s| {
            if let egui::Shape::Rect(shape) = &s.shape {
                if shape.fill == TABLE_TEAL
                    && (shape.rect.width() - (TABLE_ROW_GUTTER - 1.0)).abs() < 1.0
                    && shape.rect.height() > 10.0
                    && shape.rect.height() < 35.0
                {
                    return Some(egui::pos2(
                        shape.rect.right() + TABLE_COLUMN_WIDTH / 2.0,
                        shape.rect.center().y,
                    ));
                }
            }
            None
        })
        .ok_or("Could not locate the first row for the pointer-input check")?;
    app.selected_cell = None;
    app.selected_column.clear();
    for pressed in [true, false] {
        draw(
            &mut app,
            "selected-cell.png",
            vec![
                egui::Event::PointerMoved(cell_center),
                egui::Event::PointerButton {
                    pos: cell_center,
                    button: egui::PointerButton::Primary,
                    pressed,
                    modifiers: egui::Modifiers::NONE,
                },
            ],
        )?;
    }
    wait(&mut app)?;
    if app.snapshot.page.total != 1 || app.selected_cell != Some((1, 0)) {
        return Err("Clicking the first blank cell did not create and select its row".into());
    }
    draw(
        &mut app,
        "editing-cell.png",
        vec![egui::Event::Text("12.5".into())],
    )?;
    if app.edit.as_ref().map(|e| e.value.as_str()) != Some("12.5") {
        return Err("Typing did not enter the blank-cell editor".into());
    }
    draw(
        &mut app,
        "committing-cell.png",
        vec![egui::Event::Key {
            key: egui::Key::Enter,
            physical_key: None,
            pressed: true,
            repeat: false,
            modifiers: egui::Modifiers::NONE,
        }],
    )?;
    wait(&mut app)?;
    if app.snapshot.page.total != 1 || app.snapshot.page.rows[0][0] != "12.5" || !app.dirty {
        return Err("Typed input did not create and populate one data row".into());
    }
    draw(&mut app, "entered-data.png", vec![])?;
    let native = directory.join("entry-roundtrip.qf");
    app.submit(native!({"op":"save","path":native}));
    wait(&mut app)?;
    app.submit(native!({"op":"close"}));
    wait(&mut app)?;
    app.submit(native!({"op":"open","path":native}));
    wait(&mut app)?;
    if app.snapshot.page.total != 1 || app.snapshot.page.rows[0][0] != "12.5" || app.dirty {
        return Err("Saved cell did not survive reopening the table".into());
    }
    draw(&mut app, "reopened-table.png", vec![])?;
    // Clicking the empty grid on the right creates a real column, then text
    // input must target it only after the Julia snapshot contains that column.
    let empty = cell_center + egui::vec2(TABLE_COLUMN_WIDTH, 0.0);
    for pressed in [true, false] {
        draw(
            &mut app,
            "adding-column.png",
            vec![
                egui::Event::PointerMoved(empty),
                egui::Event::PointerButton {
                    pos: empty,
                    button: egui::PointerButton::Primary,
                    pressed,
                    modifiers: egui::Modifiers::NONE,
                },
            ],
        )?;
    }
    wait(&mut app)?;
    if app.snapshot.columns.len() != 2 || app.selected_cell != Some((1, 1)) {
        return Err("Clicking the blank grid did not create and select the next column".into());
    }
    draw(&mut app, "new-column.png", vec![])?;
    draw(
        &mut app,
        "editing-new-column.png",
        vec![egui::Event::Text("42".into())],
    )?;
    draw(
        &mut app,
        "editing-new-column.png",
        vec![egui::Event::Key {
            key: egui::Key::Tab,
            physical_key: None,
            pressed: true,
            repeat: false,
            modifiers: egui::Modifiers::NONE,
        }],
    )?;
    wait(&mut app)?;
    if app.snapshot.page.rows[0] != ["12.5", "42.0"] || app.selected_cell != Some((2, 0)) {
        return Err("Typing into the auto-created column or Tab navigation failed".into());
    }
    draw(&mut app, "auto-added-column.png", vec![])?;
    app.submit(native!({"op":"save","path":native}));
    wait(&mut app)?;

    let mut prefs = app.prefs.clone();
    prefs.ui_scale = 3.0;
    app.apply_preferences(&ctx, prefs);
    draw(&mut app, "table-300-percent.png", vec![])?;
    let zoomed = draw(&mut app, "table-300-percent.png", vec![])?;
    let resize = zoomed
        .shapes
        .iter()
        .find_map(|s| {
            if let egui::Shape::Rect(r) = &s.shape {
                if r.fill == TABLE_TEAL && r.rect.width() > 90.0 && r.rect.height() > 25.0 {
                    return Some(r.rect.right_center());
                }
            }
            None
        })
        .ok_or("Missing column header for the 300% drag check")?;
    for (name, pos, pressed) in [
        ("drag-start-300.png", resize, Some(true)),
        ("dragging-300.png", resize + egui::vec2(24.0, 0.0), None),
        (
            "drag-end-300.png",
            resize + egui::vec2(24.0, 0.0),
            Some(false),
        ),
    ] {
        let mut events = vec![egui::Event::PointerMoved(pos)];
        if let Some(pressed) = pressed {
            events.push(egui::Event::PointerButton {
                pos,
                button: egui::PointerButton::Primary,
                pressed,
                modifiers: egui::Modifiers::NONE,
            });
        }
        draw(&mut app, name, events)?;
        let raster = ::image::open(directory.join(name))
            .map_err(|e| e.to_string())?
            .to_rgba8();
        if raster.pixels().any(|p| p[3] != 255) {
            return Err(format!(
                "Unpainted transparent pixels during resize: {name}"
            ));
        }
    }
    app.apply_preferences(&ctx, Prefs::default());
    draw(&mut app, "table-before-menu-open.png", vec![])?;
    draw(&mut app, "table-before-menu-open.png", vec![])?;
    let previous_generation = app.snapshot.table_generation;
    app.open_table_command(crate::table_menu::Command::Summary);
    draw(&mut app, "table-menu-file-picker.png", vec![])?;
    draw(&mut app, "table-menu-file-picker.png", vec![])?;
    ctx.memory_mut(|m| m.request_focus(egui::Id::new("file_picker_path")));
    let path = std::fs::canonicalize(&native).map_err(|e| e.to_string())?;
    draw(
        &mut app,
        "table-menu-file-picker.png",
        vec![egui::Event::Text(path.to_string_lossy().into_owned())],
    )?;
    let picker_frame = draw(&mut app, "table-menu-file-picker.png", vec![])?;
    let open = picker_frame
        .shapes
        .iter()
        .find_map(|s| match &s.shape {
            egui::Shape::Text(text) if text.galley.text() == "Open" => {
                Some(text.galley.rect.translate(text.pos.to_vec2()).center())
            }
            _ => None,
        })
        .ok_or("No Open button in the table-operation file picker")?;
    for pressed in [true, false] {
        draw(
            &mut app,
            "table-menu-opened.png",
            vec![
                egui::Event::PointerMoved(open),
                egui::Event::PointerButton {
                    pos: open,
                    button: egui::PointerButton::Primary,
                    pressed,
                    modifiers: egui::Modifiers::NONE,
                },
            ],
        )?;
    }
    wait(&mut app)?;
    if app.picker.is_some()
        || app.snapshot.table_generation == previous_generation
        || app.snapshot.page.rows[0] != ["12.5", "42.0"]
    {
        return Err("Tables menu file picker did not reopen the saved data through Julia".into());
    }
    draw(&mut app, "table-menu-opened.png", vec![])?;
    // Reproduce the user's two-column -> eighth-column click with the real
    // engine, then delete a multi-row selection through the row context menu.
    let eighth = cell_center + egui::vec2(7.0 * TABLE_COLUMN_WIDTH, 0.0);
    for pressed in [true, false] {
        draw(
            &mut app,
            "adding-through-eighth.png",
            vec![
                egui::Event::PointerMoved(eighth),
                egui::Event::PointerButton {
                    pos: eighth,
                    button: egui::PointerButton::Primary,
                    pressed,
                    modifiers: egui::Modifiers::NONE,
                },
            ],
        )?;
    }
    wait(&mut app)?;
    if app.snapshot.columns.len() != 8 || app.selected_cell != Some((1, 7)) {
        return Err("One click did not add the six columns through column eight".into());
    }
    draw(&mut app, "eighth-column.png", vec![])?;
    draw(
        &mut app,
        "eighth-column.png",
        vec![egui::Event::Text("88".into())],
    )?;
    draw(
        &mut app,
        "eighth-column.png",
        vec![egui::Event::Key {
            key: egui::Key::Enter,
            physical_key: None,
            pressed: true,
            repeat: false,
            modifiers: egui::Modifiers::NONE,
        }],
    )?;
    wait(&mut app)?;
    app.submit(native!({"op":"add_rows","count":4}));
    wait(&mut app)?;
    app.submit(native!({"op":"set_cell","row":5,"column":app.snapshot.columns[0].name,"value":"55"}));
    wait(&mut app)?;
    let grid_text = |output: &egui::FullOutput, label: &str| -> Result<egui::Pos2, String> {
        output
            .shapes
            .iter()
            .find_map(|s| match &s.shape {
                egui::Shape::Text(text) if text.galley.text() == label => {
                    let rect = text.galley.rect.translate(text.pos.to_vec2());
                    (rect.left() >= 178.0).then_some(rect.center())
                }
                _ => None,
            })
            .ok_or_else(|| format!("Missing grid/menu label: {label}"))
    };
    let mut output = draw(&mut app, "rows-before-delete.png", vec![])?;
    for row in [2, 4] {
        let pos = grid_text(&output, &row.to_string())?;
        for pressed in [true, false] {
            draw(
                &mut app,
                "rows-selected.png",
                vec![
                    egui::Event::PointerMoved(pos),
                    egui::Event::PointerButton {
                        pos,
                        button: egui::PointerButton::Primary,
                        pressed,
                        modifiers: egui::Modifiers::NONE,
                    },
                ],
            )?;
        }
        wait(&mut app)?;
        output = draw(&mut app, "rows-selected.png", vec![])?;
    }
    let pos = grid_text(&output, "2")?;
    for pressed in [true, false] {
        draw(
            &mut app,
            "delete-rows-menu.png",
            vec![
                egui::Event::PointerMoved(pos),
                egui::Event::PointerButton {
                    pos,
                    button: egui::PointerButton::Secondary,
                    pressed,
                    modifiers: egui::Modifiers::NONE,
                },
            ],
        )?;
    }
    output = draw(&mut app, "delete-rows-menu.png", vec![])?;
    let pos = grid_text(&output, "Delete Selected Rows")?;
    for pressed in [true, false] {
        draw(
            &mut app,
            "rows-after-delete.png",
            vec![
                egui::Event::PointerMoved(pos),
                egui::Event::PointerButton {
                    pos,
                    button: egui::PointerButton::Primary,
                    pressed,
                    modifiers: egui::Modifiers::NONE,
                },
            ],
        )?;
    }
    wait(&mut app)?;
    if app.snapshot.page.total != 3
        || app.snapshot.rows_panel.selected != 0
        || app.snapshot.page.rows[0][7] != "88.0"
        || app.snapshot.page.rows[2][0] != "55.0"
    {
        return Err("Deleting selected rows failed to preserve surviving data".into());
    }
    app.submit(native!({"op":"save","path":native}));
    wait(&mut app)?;
    app.submit(native!({"op":"open","path":native}));
    wait(&mut app)?;
    if app.snapshot.page.total != 3
        || app.snapshot.columns.len() != 8
        || app.snapshot.page.rows[0][7] != "88.0"
    {
        return Err("Batch column growth and row deletion did not survive save/reopen".into());
    }
    draw(&mut app, "batch-and-delete-reopened.png", vec![])?;
    println!(
        "PASS: empty table at three sizes, click/type/Enter through egui + Julia, row creation, native save/reopen, click-to-add column and Tab input, opaque 300% resize frames, Tables menu picker, two-to-eight column growth, selected-row deletion and save/reopen through Julia: {}",
        directory.display()
    );
    Ok(())
}

fn table_preview_input(width: u32, height: u32, frame: u32) -> egui::RawInput {
    let viewport_id = egui::ViewportId::from_hash_of("data_window");
    let rect = egui::Rect::from_min_size(egui::Pos2::ZERO, egui::vec2(width as f32, height as f32));
    let mut input = egui::RawInput {
        viewport_id,
        screen_rect: Some(rect),
        time: Some(frame as f64 * 0.1),
        ..Default::default()
    };
    input.viewports.insert(
        viewport_id,
        egui::ViewportInfo {
            parent: Some(egui::ViewportId::ROOT),
            native_pixels_per_point: Some(1.0),
            inner_rect: Some(rect),
            ..Default::default()
        },
    );
    input
}

/// Detect the original defect: a narrow strip of cells with no grid at the
/// right/bottom of the data area. Inspect real painted geometry, not row counts.
fn check_grid_extent(output: &egui::FullOutput, width: u32, height: u32) -> Result<(), String> {
    let right = width as f32 - 140.0;
    let bottom = height as f32 - 50.0;
    let mut horizontal = false;
    let mut vertical = false;
    for shape in &output.shapes {
        if let egui::Shape::LineSegment { points: [a, b], .. } = &shape.shape {
            if a.y == b.y
                && a.y > bottom
                && a.y < height as f32
                && b.x > right
                && a.y < shape.clip_rect.bottom()
            {
                horizontal = true;
            }
            if a.x == b.x
                && a.x > right
                && a.x < width as f32
                && b.y > bottom
                && a.x < shape.clip_rect.right()
            {
                vertical = true;
            }
        }
    }
    if horizontal && vertical {
        Ok(())
    } else {
        Err(format!(
            "Empty grid does not fill the {width}x{height} viewport (horizontal={horizontal}, vertical={vertical})"
        ))
    }
}

pub fn render_check(engine: Engine, directory: &std::path::Path) -> Result<(), String> {
    std::fs::create_dir_all(directory).map_err(|e| e.to_string())?;
    let ctx = egui::Context::default();
    configure(&ctx);
    let mut app = Workbench::new(engine, false);
    let mut textures = HashMap::new();
    let wait = |app: &mut Workbench| -> Result<(), String> {
        let started = std::time::Instant::now();
        while app.loading() || app.busy || !app.pending.is_empty() {
            app.receive(&ctx);
            if !app.error.is_empty() {
                return Err(app.error.clone());
            }
            if started.elapsed() > Duration::from_secs(300) {
                return Err("Timed out waiting for Julia".into());
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        Ok(())
    };
    wait(&mut app)?;
    app.apply_preferences(&ctx, Prefs::default());
    let mut frame_number = 0;
    let mut frame = |app: &mut Workbench,
                     view: Tab,
                     name: &str,
                     events: Vec<egui::Event>|
     -> Result<(), String> {
        frame_number += 1;
        let input = egui::RawInput {
            screen_rect: Some(egui::Rect::from_min_size(
                egui::Pos2::ZERO,
                egui::vec2(1600.0, 900.0),
            )),
            time: Some(frame_number as f64 * 0.5),
            events,
            ..Default::default()
        };
        let output = ctx.run(input, |ctx| {
            if name == "julia-script.png" {
                app.scripts.render_preview(ctx, &app.prefs);
            } else {
                app.surface(ctx, view);
            }
        });
        crate::offscreen::render(
            &ctx,
            output,
            &mut textures,
            &directory.join(name),
            1600,
            900,
        )
    };
    frame(&mut app, Tab::Home, "home.png", vec![])?;
    frame(&mut app, Tab::Home, "home.png", vec![])?;
    for pressed in [true, false] {
        frame(
            &mut app,
            Tab::Home,
            "file-menu.png",
            vec![
                egui::Event::PointerMoved(egui::pos2(30.0, 12.0)),
                egui::Event::PointerButton {
                    pos: egui::pos2(30.0, 12.0),
                    button: egui::PointerButton::Primary,
                    pressed,
                    modifiers: egui::Modifiers::NONE,
                },
            ],
        )?;
    }
    frame(&mut app, Tab::Home, "file-menu.png", vec![])?;
    for _ in 0..3 {
        frame(
            &mut app,
            Tab::Home,
            "new-menu.png",
            vec![egui::Event::PointerMoved(egui::pos2(100.0, 37.0))],
        )?;
    }
    // Dismiss popup using actual egui input before rendering another surface.
    for pressed in [true, false] {
        frame(
            &mut app,
            Tab::Home,
            "home.png",
            vec![
                egui::Event::PointerMoved(egui::pos2(1400.0, 700.0)),
                egui::Event::PointerButton {
                    pos: egui::pos2(1400.0, 700.0),
                    button: egui::PointerButton::Primary,
                    pressed,
                    modifiers: egui::Modifiers::NONE,
                },
            ],
        )?;
    }
    frame(&mut app, Tab::Home, "home.png", vec![])?;
    frame(&mut app, Tab::Home, "home.png", vec![])?;
    app.apply_preferences(
        &ctx,
        Prefs {
            locale: crate::i18n::Locale::SimplifiedChinese,
            ..Prefs::default()
        },
    );
    frame(&mut app, Tab::Home, "home-zh.png", vec![])?;
    frame(&mut app, Tab::Home, "home-zh.png", vec![])?;
    app.apply_preferences(&ctx, Prefs::default());
    app.preferences_open = true;
    app.modal_view = Tab::Home;
    frame(&mut app, Tab::Home, "preferences.png", vec![])?;
    frame(&mut app, Tab::Home, "preferences.png", vec![])?;
    app.preferences_open = false;
    app.prefs_dialog = None;
    let script = app.scripts.new_document(
        ScriptLanguage::Julia,
        "using QingFeng\n\nprintln(\"Hello from Julia\")\nsum(1:10)\n".into(),
    );
    app.submit(native!({"op":"run_julia_script", "script_document": script,
        "source":"using QingFeng\nprintln(\"Hello from Julia\")\nsum(1:10)"}));
    wait(&mut app)?;
    frame(&mut app, Tab::Home, "julia-script.png", vec![])?;
    frame(&mut app, Tab::Home, "julia-script.png", vec![])?;
    app.new_table();
    wait(&mut app)?;
    frame(&mut app, Tab::Data, "new-table.png", vec![])?;
    frame(&mut app, Tab::Data, "new-table.png", vec![])?;
    app.submit(native!({"op":"sample"}));
    wait(&mut app)?;
    frame(&mut app, Tab::Data, "data.png", vec![])?;
    frame(&mut app, Tab::Data, "data.png", vec![])?;
    app.tab = Tab::Data;
    app.launch_dialog("Distribution");
    if let Some(launcher) = &mut app.launcher {
        launcher.roles.insert("y".into(), vec!["Yield".into()]);
        launcher.selected.insert("Yield".into());
    }
    frame(&mut app, Tab::Data, "launcher.png", vec![])?;
    frame(&mut app, Tab::Data, "launcher.png", vec![])?;
    app.launcher = None;
    app.submit(native!({"op":"launch","platform":"Distribution","roles":{"y":["Yield"]}}));
    wait(&mut app)?;
    frame(&mut app, Tab::Report, "report.png", vec![])?;
    frame(&mut app, Tab::Report, "report.png", vec![])?;
    println!(
        "PASS: rendered English/Chinese Home, File/New menus, preferences, Julia script/output, new/data tables, launcher, real Julia report to {}",
        directory.display()
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::engine::Event;

    fn workbench() -> (
        Workbench,
        std::sync::mpsc::Receiver<Value>,
        std::sync::mpsc::Sender<Event>,
    ) {
        let (engine, requests, events) = Engine::mock();
        let mut app = Workbench::new(engine, false);
        assert_eq!(requests.try_recv().unwrap()["op"], "init");
        app.ready = true;
        app.busy = false;
        (app, requests, events)
    }
    fn reply(ok: bool) -> Reply {
        Reply {
            ok,
            message: String::new(),
            error: if ok {
                String::new()
            } else {
                "Invalid numeric value".into()
            },
            snapshot: None,
            data: None,
        }
    }

    #[test]
    fn opening_journal_is_read_only_but_importing_a_table_requires_confirmation() {
        let (mut app, requests, _events) = workbench();
        app.dirty = true;
        app.open_path("/data/课程.JRN".into());
        let load = requests.try_recv().unwrap();
        assert_eq!(load["op"], "doc_journal");
        assert_eq!(load["action"], "load");
        assert!(app.confirm_replace.is_none() && app.doc_dialog.is_some());
        app.busy = false;
        let open = native!({"op":"doc_journal", "action":"open_table", "catalog_id":1, "table":2});
        app.submit(open.clone());
        assert_eq!(app.confirm_replace.as_ref(), Some(&open));
        app.resolve_replace(ReplaceChoice::Cancel);
        assert!(app.dirty && requests.try_recv().is_err());
        app.submit(open.clone());
        app.resolve_replace(ReplaceChoice::Discard);
        assert_eq!(requests.try_recv().unwrap(), open);
    }

    #[test]
    fn commands_issued_while_julia_starts_run_in_order_once_it_answers() {
        let (engine, requests, events) = Engine::mock();
        let mut app = Workbench::new(engine, false);
        let ctx = egui::Context::default();
        assert_eq!(requests.try_recv().unwrap()["op"], "init");
        assert!(app.loading() && app.online() && !app.busy);
        app.new_table();
        app.new_table();
        app.open_path("/tmp/startup.csv".into());
        assert!(requests.try_recv().is_err());
        assert_eq!(app.pending.len(), 2);
        assert!(app.startup_status().contains('2'));
        events.send(Event { op: "init".into(), result: Ok(reply(true)) }).unwrap();
        app.receive(&ctx);
        assert!(app.ready && !app.loading());
        assert_eq!(requests.try_recv().unwrap()["op"], "new");
        assert!(requests.try_recv().is_err());
        events.send(Event { op: "new".into(), result: Ok(reply(true)) }).unwrap();
        app.receive(&ctx);
        let open = requests.try_recv().unwrap();
        assert_eq!(open["op"], "open");
        assert_eq!(open["path"], "/tmp/startup.csv");
    }

    #[test]
    fn leaving_or_a_failed_start_discards_commands_queued_during_startup() {
        let (engine, requests, _events) = Engine::mock();
        let mut app = Workbench::new(engine, false);
        requests.try_recv().unwrap();
        app.new_table();
        app.submit(native!({"op":"app_quit"}));
        assert!(app.allow_exit && app.pending.is_empty());

        let (engine, requests, events) = Engine::mock();
        let mut app = Workbench::new(engine, false);
        requests.try_recv().unwrap();
        app.new_table();
        events.send(Event { op: "init".into(), result: Err("Julia runtime stopped.".into()) }).unwrap();
        app.receive(&egui::Context::default());
        assert!(!app.online() && !app.loading() && app.pending.is_empty());
        assert_eq!(app.error, "Julia runtime stopped.");
        assert!(requests.try_recv().is_err());
    }

    #[test]
    fn custom_design_dialog_restore_preserves_document_state_and_opens_editor() {
        for op in ["run_table_script", "custom_design_restore"] {
            for dirty in [false, true] {
                let (mut app, requests, events) = workbench();
                let ctx = egui::Context::default();
                entry_table(&mut app, &ctx);
                app.tab = Tab::Data;
                app.dirty = dirty;
                app.saved_path = Some("saved-design.qf".into());
                app.snapshot.report.ok = true;
                app.snapshot.report_text = "Existing analysis".into();
                app.output = "Existing log".into();
                app.column_stats = native!({"name":"A", "stats": [1,2]});
                app.selected_cell = Some((2, 0));
                app.custom_design.preview = Some(native!({"preview_id":99}));
                let definition = native!({
                    "factors":[{"name":"Temperature","kind":"continuous","low":"-1","high":"1","units":"°C"}],
                    "responses":[{"name":"Yield","goal":"maximize","lower":"0","upper":"100","importance":"2","units":"%"}],
                    "terms":[[0],[1]],"alias_terms":[[2]],"runs":8,"starts":3,"seed":719,
                    "criterion":"d","coefficient":"2","rmse":"1.5","alpha":"0.1"
                });
                let restored = native!({"dialog":"custom_design","definition":definition,
                    "output":{"run_order":"sort_right_to_left","save_x":true,"include_order":true},
                    "specification":{"parameters":2,"minimum_runs":2,"recommended_runs":4}});
                app.submit(native!({"op":op,"name":"DOE Dialog"}));
                assert_eq!(requests.try_recv().unwrap()["op"], op);
                events.send(Event { op: op.into(), result: Ok(Reply {
                    data: Some(restored), snapshot: Some(app.snapshot.clone()),
                    message: "Restored Custom Design dialog.".into(), ..reply(true)
                }) }).unwrap();
                app.receive(&ctx);
                // Opening an independent viewport schedules focus; surface() sets tab while rendering it.
                assert_eq!(app.focus_view, Some(Tab::Design));
                assert!(app.design_open);
                assert_eq!(app.custom_design.stage, 1);
                assert!(app.custom_design.preview.is_none());
                assert_eq!(app.custom_design.request("custom_design_preview")["runs"], 8);
                assert_eq!(app.dirty, dirty);
                assert_eq!(app.saved_path.as_deref(), Some("saved-design.qf"));
                assert_eq!(app.selected_cell, Some((2, 0)));
                assert_eq!(app.snapshot.report_text, "Existing analysis");
                assert_eq!(app.output, "Existing log");
                assert_eq!(app.column_stats["name"], "A");
                assert!(requests.try_recv().is_err(), "Restoration must not generate a design");
            }
        }
    }

    #[test]
    fn failed_custom_design_dialog_restore_is_read_only_and_other_scripts_still_mutate() {
        let (mut app, requests, events) = workbench();
        let ctx = egui::Context::default();
        entry_table(&mut app, &ctx);
        app.tab = Tab::Data;
        app.dirty = false;
        app.saved_path = Some("saved-design.qf".into());
        app.snapshot.report.ok = true;
        app.column_stats = native!({"name":"A"});
        let definition = app.custom_design.request("custom_design_preview");
        app.submit(native!({"op":"run_table_script","name":"DOE Dialog"}));
        assert_eq!(requests.try_recv().unwrap()["name"], "DOE Dialog");
        events.send(Event { op: "run_table_script".into(), result: Ok(Reply {
            data: Some(native!({"dialog":"custom_design"})), snapshot: Some(app.snapshot.clone()),
            ..reply(false)
        }) }).unwrap();
        app.receive(&ctx);
        assert_eq!(app.tab, Tab::Data);
        assert_eq!(app.focus_view, None);
        assert!(!app.design_open && !app.dirty);
        assert_eq!(app.custom_design.request("custom_design_preview"), definition);
        assert_eq!(app.saved_path.as_deref(), Some("saved-design.qf"));
        assert_eq!(app.column_stats["name"], "A");
        assert!(!app.error.is_empty());

        app.submit(native!({"op":"run_table_script","name":"Model"}));
        assert_eq!(requests.try_recv().unwrap()["name"], "Model");
        events.send(Event { op: "run_table_script".into(), result: Ok(Reply {
            snapshot: Some(app.snapshot.clone()), ..reply(true)
        }) }).unwrap();
        app.receive(&ctx);
        assert!(app.dirty);
        assert_eq!(app.focus_view, Some(Tab::Report));
        assert!(app.report_open);
        assert_eq!(app.column_stats, Value::Null);
    }

    fn entry_table(app: &mut Workbench, ctx: &egui::Context) {
        configure(ctx);
        app.apply_preferences(ctx, Prefs::default());
        app.snapshot = Snapshot {
            loaded: true,
            title: "Untitled".into(),
            columns: ["Value", "Label"]
                .into_iter()
                .map(|name| Column {
                    name: name.into(),
                    data_type: if name == "Value" {
                        "Numeric"
                    } else {
                        "Character"
                    }
                    .into(),
                    modeling: "Continuous".into(),
                    editable: true,
                    ..Default::default()
                })
                .collect(),
            page: Page {
                limit: 100,
                ..Default::default()
            },
            ..Default::default()
        };
        app.select_cell(1, 0);
    }

    fn entry_frame(app: &mut Workbench, ctx: &egui::Context, frame: u32, events: Vec<egui::Event>) {
        let mut input = table_preview_input(1120, 760, frame);
        for event in &events {
            if let egui::Event::Key { modifiers, .. } = event {
                input.modifiers = *modifiers;
            }
        }
        input.events = events;
        let _ = ctx.run(input, |ctx| app.surface(ctx, Tab::Data));
    }

    fn entry_key(key: egui::Key, modifiers: egui::Modifiers) -> egui::Event {
        egui::Event::Key {
            key,
            physical_key: None,
            pressed: true,
            repeat: false,
            modifiers,
        }
    }

    #[test]
    fn home_and_data_viewports_do_not_clip_toolbar_icons() {
        let (mut app, _, _) = workbench();
        let ctx = egui::Context::default();
        entry_table(&mut app, &ctx);
        for frame in 0..4 {
            let mut home = table_preview_input(1120, 760, frame * 2);
            home.viewport_id = egui::ViewportId::ROOT;
            let _ = ctx.run(home, |ctx| app.surface(ctx, Tab::Home));
            let output = ctx.run(table_preview_input(1120, 760, frame * 2 + 1), |ctx| {
                app.surface(ctx, Tab::Data)
            });
            if frame > 0 {
                let dots: Vec<_> = output.shapes.iter().filter(|s| {
                    matches!(&s.shape, egui::Shape::Circle(c) if c.fill == Color32::from_rgb(149, 88, 178))
                }).collect();
                assert!(!dots.is_empty(), "Julia toolbar icon is missing");
                for dot in dots {
                    assert!(
                        dot.clip_rect
                            .contains_rect(dot.shape.visual_bounding_rect()),
                        "Toolbar icon is clipped: {:?}",
                        dot
                    );
                }
            }
        }
    }

    #[test]
    fn typed_blank_cells_commit_then_move_with_enter_tab_and_shift_tab() {
        for (key, modifiers, start, expected) in [
            (egui::Key::Enter, egui::Modifiers::NONE, (1, 0), (2, 0)),
            (egui::Key::Tab, egui::Modifiers::NONE, (1, 0), (1, 1)),
            (egui::Key::Tab, egui::Modifiers::NONE, (1, 1), (2, 0)),
            (egui::Key::Tab, egui::Modifiers::SHIFT, (1, 1), (1, 0)),
        ] {
            let (mut app, requests, events) = workbench();
            let ctx = egui::Context::default();
            entry_table(&mut app, &ctx);
            app.select_cell(start.0, start.1);
            entry_frame(&mut app, &ctx, 0, vec![]);
            entry_frame(&mut app, &ctx, 1, vec![egui::Event::Text("12.5".into())]);
            assert_eq!(app.edit.as_ref().unwrap().value, "12.5");
            assert!(requests.try_recv().is_err());
            entry_frame(&mut app, &ctx, 2, vec![entry_key(key, modifiers)]);
            let request = requests.try_recv().unwrap();
            assert_eq!(request["op"], "set_cell");
            assert_eq!(request["grow"], true);
            assert_eq!(request["value"], "12.5");
            assert_eq!(app.selected_cell, Some(start));
            complete(&mut app, &events, "set_cell", true);
            assert_eq!(app.selected_cell, Some(expected));
            assert!(app.after_edit.is_none());
            assert!(app.edit.is_none());
            entry_frame(&mut app, &ctx, 3, vec![]);
            entry_frame(&mut app, &ctx, 4, vec![egui::Event::Text("7".into())]);
            assert!(
                app.edit.is_some(),
                "Cannot continue typing after {key:?} {modifiers:?}; focused={:?}, filter={}",
                ctx.memory(|m| m.focused()),
                app.column_filter
            );
            assert_eq!(app.edit.as_ref().unwrap().value, "7");
        }
    }

    #[test]
    fn adding_a_column_waits_for_validation_and_selects_it_after_the_snapshot() {
        let (mut app, requests, events) = workbench();
        let ctx = egui::Context::default();
        entry_table(&mut app, &ctx);
        app.start_cell_edit(1, 0, Some("bad".into()));
        app.append_entry_column(1, 8, false);
        assert_eq!(requests.try_recv().unwrap()["op"], "set_cell");
        complete(&mut app, &events, "set_cell", false);
        assert_eq!(app.edit.as_ref().unwrap().value, "bad");
        assert!(requests.try_recv().is_err());
        app.edit = None;
        app.append_entry_column(3, 8, false);
        let request = requests.try_recv().unwrap();
        assert_eq!(request["op"], "ensure_columns");
        let mut snapshot = app.snapshot.clone();
        assert_eq!(request["count"], 8);
        for i in 3..=8 {
            snapshot.columns.push(Column {
                name: format!("Column {i}"),
                editable: true,
                ..Default::default()
            });
        }
        let mut response = reply(true);
        response.snapshot = Some(snapshot);
        events
            .send(Event {
                op: "ensure_columns".into(),
                result: Ok(response),
            })
            .unwrap();
        app.receive(&ctx);
        assert_eq!(app.selected_cell, Some((3, 7)));
        assert_eq!(app.selected_column, "Column 8");
        assert_eq!(app.snapshot.page.total, 0);
        assert!(app.dirty);
        entry_frame(&mut app, &ctx, 0, vec![]);
        entry_frame(&mut app, &ctx, 1, vec![egui::Event::Text("5".into())]);
        assert_eq!(app.edit.as_ref().unwrap().column, "Column 8");
    }

    #[test]
    fn escape_cancels_blank_input_and_invalid_entry_restores_focus_without_advancing() {
        let (mut app, requests, events) = workbench();
        let ctx = egui::Context::default();
        entry_table(&mut app, &ctx);
        entry_frame(&mut app, &ctx, 0, vec![]);
        entry_frame(&mut app, &ctx, 1, vec![egui::Event::Text("bad".into())]);
        entry_frame(
            &mut app,
            &ctx,
            2,
            vec![entry_key(egui::Key::Escape, egui::Modifiers::NONE)],
        );
        assert!(app.edit.is_none());
        assert!(!app.dirty);
        assert_eq!(app.snapshot.page.total, 0);
        assert!(requests.try_recv().is_err());
        entry_frame(&mut app, &ctx, 3, vec![]);
        entry_frame(&mut app, &ctx, 4, vec![egui::Event::Paste("bad".into())]);
        entry_frame(
            &mut app,
            &ctx,
            5,
            vec![entry_key(egui::Key::Enter, egui::Modifiers::NONE)],
        );
        assert_eq!(requests.try_recv().unwrap()["value"], "bad");
        complete(&mut app, &events, "set_cell", false);
        assert_eq!(app.selected_cell, Some((1, 0)));
        assert!(app.after_edit.is_none());
        assert_eq!(app.edit.as_ref().unwrap().value, "bad");
        assert!(app.edit.as_ref().unwrap().focus);
        assert_eq!(app.snapshot.page.total, 0);
        assert!(!app.dirty);
        assert!(requests.try_recv().is_err());
    }

    #[test]
    fn f2_opens_existing_value_and_formula_cells_stay_read_only() {
        let (mut app, requests, _) = workbench();
        let ctx = egui::Context::default();
        entry_table(&mut app, &ctx);
        app.snapshot.page.rows = vec![vec!["42.0".into(), "".into()]];
        app.snapshot.page.total = 1;
        entry_frame(&mut app, &ctx, 0, vec![]);
        entry_frame(
            &mut app,
            &ctx,
            1,
            vec![entry_key(egui::Key::F2, egui::Modifiers::NONE)],
        );
        assert_eq!(app.edit.as_ref().unwrap().value, "42.0");
        entry_frame(
            &mut app,
            &ctx,
            2,
            vec![entry_key(egui::Key::Escape, egui::Modifiers::NONE)],
        );
        app.snapshot.columns[0].editable = false;
        entry_frame(&mut app, &ctx, 3, vec![]);
        entry_frame(&mut app, &ctx, 4, vec![egui::Event::Text("3".into())]);
        assert!(app.edit.is_none());
        assert!(requests.try_recv().is_err());
    }

    #[test]
    fn keyboard_navigation_loads_the_next_page_without_adding_rows() {
        let (mut app, requests, _) = workbench();
        let ctx = egui::Context::default();
        entry_table(&mut app, &ctx);
        app.snapshot.page.rows = vec![vec!["".into(), "".into()]; 100];
        app.snapshot.page.total = 200;
        app.select_cell(100, 0);
        entry_frame(&mut app, &ctx, 0, vec![]);
        entry_frame(
            &mut app,
            &ctx,
            1,
            vec![entry_key(egui::Key::ArrowDown, egui::Modifiers::NONE)],
        );
        assert_eq!(app.selected_cell, Some((101, 0)));
        assert_eq!(
            requests.try_recv().unwrap(),
            native!({"op":"page","offset":100})
        );
        assert_eq!(app.grid_scroll_to, Some(101));
        assert!(!app.dirty);
        assert!(requests.try_recv().is_err());
    }
    #[test]
    fn sorting_commits_the_current_edit_before_reordering_rows() {
        let (mut app, requests, events) = workbench();
        app.edit = Some(EditCell {
            row: 1,
            column: "Yield".into(),
            value: "91.5".into(),
            focus: false,
        });
        app.submit(native!({"op":"sort_rows","column":"Yield"}));
        let edit = requests.try_recv().unwrap();
        assert_eq!(edit["op"], "set_cell");
        assert_eq!(edit["value"], "91.5");
        assert!(requests.try_recv().is_err());
        events
            .send(Event {
                op: "set_cell".into(),
                result: Ok(reply(true)),
            })
            .unwrap();
        app.receive(&egui::Context::default());
        assert_eq!(requests.try_recv().unwrap()["op"], "sort_rows");
        assert!(app.submitted_edit.is_none());
    }
    #[test]
    fn rejected_edit_restores_input_and_cancels_dependent_actions() {
        let (mut app, requests, events) = workbench();
        app.edit = Some(EditCell {
            row: 3,
            column: "Yield".into(),
            value: "bad".into(),
            focus: false,
        });
        app.submit(native!({"op":"page","offset":100}));
        assert_eq!(requests.try_recv().unwrap()["op"], "set_cell");
        events
            .send(Event {
                op: "set_cell".into(),
                result: Ok(reply(false)),
            })
            .unwrap();
        app.receive(&egui::Context::default());
        assert_eq!(app.edit.as_ref().unwrap().value, "bad");
        assert!(app.edit.as_ref().unwrap().focus);
        assert!(requests.try_recv().is_err());
        assert!(app.pending.is_empty());
    }
    #[test]
    fn busy_dialog_actions_are_queued_instead_of_discarded() {
        let (mut app, requests, events) = workbench();
        app.submit(native!({"op":"refresh"}));
        app.submit(native!({"op":"new_column","name":"B"}));
        app.submit(native!({"op":"add_rows","count":2}));
        assert_eq!(requests.try_recv().unwrap()["op"], "refresh");
        for expected in ["new_column", "add_rows"] {
            events
                .send(Event {
                    op: "refresh".into(),
                    result: Ok(reply(true)),
                })
                .unwrap();
            app.receive(&egui::Context::default());
            assert_eq!(requests.try_recv().unwrap()["op"], expected);
        }
    }

    fn complete(app: &mut Workbench, events: &std::sync::mpsc::Sender<Event>, op: &str, ok: bool) {
        events
            .send(Event {
                op: op.into(),
                result: Ok(reply(ok)),
            })
            .unwrap();
        app.receive(&egui::Context::default());
    }

    #[test]
    fn closing_waits_for_pending_mutations_and_then_asks_to_save() {
        let (mut app, requests, events) = workbench();
        app.submit(native!({"op":"new_column","name":"B"}));
        assert_eq!(requests.try_recv().unwrap()["op"], "new_column");
        app.submit(native!({"op":"close"}));
        assert!(requests.try_recv().is_err());
        complete(&mut app, &events, "new_column", true);
        assert!(app.dirty);
        assert_eq!(app.confirm_replace.as_ref().unwrap()["op"], "close");
        assert!(requests.try_recv().is_err());
        app.resolve_replace(ReplaceChoice::Discard);
        assert_eq!(requests.try_recv().unwrap()["op"], "close");
    }

    #[test]
    fn saving_before_opening_waits_for_both_edit_and_save_replies() {
        let (mut app, requests, events) = workbench();
        app.saved_path = Some("/tmp/current.qf".into());
        app.edit = Some(EditCell {
            row: 1,
            column: "Yield".into(),
            value: "91.5".into(),
            focus: false,
        });
        app.submit(native!({"op":"open","path":"/tmp/next.qf"}));
        assert!(requests.try_recv().is_err());
        app.resolve_replace(ReplaceChoice::Save);
        assert_eq!(requests.try_recv().unwrap()["op"], "set_cell");
        complete(&mut app, &events, "set_cell", true);
        let save = requests.try_recv().unwrap();
        assert_eq!(save["op"], "save");
        assert_eq!(save["path"], "/tmp/current.qf");
        assert!(requests.try_recv().is_err());
        complete(&mut app, &events, "save", true);
        let open = requests.try_recv().unwrap();
        assert_eq!(open["op"], "open");
        assert_eq!(open["path"], "/tmp/next.qf");
        assert!(app.after_save.is_none());
    }

    #[test]
    fn a_failed_save_cancels_quit_and_preserves_dirty_state() {
        let (mut app, requests, events) = workbench();
        app.dirty = true;
        app.saved_path = Some("/tmp/current.qf".into());
        app.submit(native!({"op":"app_quit"}));
        app.resolve_replace(ReplaceChoice::Save);
        assert_eq!(requests.try_recv().unwrap()["op"], "save");
        complete(&mut app, &events, "save", false);
        assert!(!app.allow_exit);
        assert!(app.dirty);
        assert!(app.after_save.is_none());
        // A later unrelated save must not execute the old quit request.
        app.save_current();
        assert_eq!(requests.try_recv().unwrap()["op"], "save");
        complete(&mut app, &events, "save", true);
        assert!(!app.allow_exit);
    }

    #[test]
    fn cancelling_quit_keeps_the_uncommitted_input() {
        let (mut app, requests, _) = workbench();
        app.edit = Some(EditCell {
            row: 1,
            column: "Yield".into(),
            value: "unfinished".into(),
            focus: false,
        });
        app.submit(native!({"op":"app_quit"}));
        app.resolve_replace(ReplaceChoice::Cancel);
        assert!(!app.allow_exit);
        assert_eq!(app.edit.as_ref().unwrap().value, "unfinished");
        assert!(requests.try_recv().is_err());
        app.submit(native!({"op":"app_quit"}));
        app.resolve_replace(ReplaceChoice::Discard);
        assert!(app.allow_exit);
        assert!(requests.try_recv().is_err());
    }

    #[test]
    fn save_reuses_the_destination_after_successful_save_as() {
        let (mut app, requests, events) = workbench();
        app.submit(native!({"op":"save","path":"/tmp/my-table"}));
        assert_eq!(requests.try_recv().unwrap()["op"], "save");
        complete(&mut app, &events, "save", true);
        app.save_current();
        assert_eq!(requests.try_recv().unwrap()["path"], "/tmp/my-table.qf");
        assert!(app.picker.is_none());
    }

    #[test]
    fn quitting_remains_possible_after_startup_failure() {
        let (mut app, requests, _) = workbench();
        app.ready = false;
        app.submit(native!({"op":"app_quit"}));
        assert!(app.allow_exit);
        assert!(requests.try_recv().is_err());
    }

    #[test]
    fn a_script_error_still_requires_saving_possible_partial_changes() {
        let (mut app, requests, events) = workbench();
        app.snapshot.loaded = true;
        app.submit(native!({"op":"run_script","source":":Yield[1] = 1; Unknown Function();"}));
        assert_eq!(requests.try_recv().unwrap()["op"], "run_script");
        complete(&mut app, &events, "run_script", false);
        app.submit(native!({"op":"close"}));
        assert!(app.dirty);
        assert!(app.confirm_replace.is_some());
        assert!(requests.try_recv().is_err());
    }

    #[test]
    fn new_table_draws_grid_to_the_data_window_edges_without_adding_records() {
        let (mut app, requests, events) = workbench();
        let ctx = egui::Context::default();
        configure(&ctx);
        app.apply_preferences(&ctx, Prefs::default());
        app.new_table();
        assert_eq!(requests.try_recv().unwrap()["op"], "new");
        let mut response = reply(true);
        response.snapshot = Some(Snapshot {
            loaded: true,
            title: "Untitled".into(),
            table_generation: 1,
            columns: vec![Column {
                name: "Column 1".into(),
                modeling: "Continuous".into(),
                kind: "empty".into(),
                data_type: "Numeric".into(),
                editable: true,
            }],
            ..Default::default()
        });
        events
            .send(Event {
                op: "new".into(),
                result: Ok(response),
            })
            .unwrap();
        app.receive(&ctx);
        assert!(app.data_open);
        let _ = ctx.run(egui::RawInput::default(), |ctx| app.surface(ctx, Tab::Home));
        for (frame, (width, height)) in [(700, 450), (1120, 760), (1600, 900)]
            .into_iter()
            .enumerate()
        {
            let output = ctx.run(table_preview_input(width, height, frame as u32), |ctx| {
                app.surface(ctx, Tab::Data)
            });
            check_grid_extent(&output, width, height).unwrap();
            let mut headings: Vec<_> = output
                .shapes
                .iter()
                .filter_map(|shape| {
                    if let egui::Shape::Rect(rect) = &shape.shape {
                        if rect.fill == Color32::from_gray(224) && rect.rect.width() > 140.0 {
                            return Some(rect.rect.top());
                        }
                    }
                    None
                })
                .collect();
            headings.sort_by(f32::total_cmp);
            assert_eq!(headings.len(), 3);
            let fraction = (headings[1] - headings[0]) / (headings[2] - headings[0]);
            assert!(
                (0.48..0.56).contains(&fraction),
                "Scripts/Columns split collapsed: {fraction}"
            );
            assert!(app.snapshot.page.rows.is_empty());
            assert_eq!(app.snapshot.page.total, 0);
            assert_eq!(app.snapshot.columns.len(), 1);
            assert!(requests.try_recv().is_err());
        }
    }

    #[test]
    fn database_reply_cannot_attach_old_tables_to_a_changed_connection() {
        let (mut app, requests, events) = workbench();
        app.database = Some(DatabaseDialog::default());
        app.database.as_mut().unwrap().path = "/tmp/first.sqlite".into();
        app.submit(native!({"op":"database_tables", "path":"/tmp/first.sqlite"}));
        assert_eq!(requests.try_recv().unwrap()["op"], "database_tables");
        app.database.as_mut().unwrap().path = "/tmp/second.sqlite".into();
        let mut response = reply(true);
        response.data = Some(native!({"tables":["Old Table"]}));
        events
            .send(Event {
                op: "database_tables".into(),
                result: Ok(response),
            })
            .unwrap();
        app.receive(&egui::Context::default());
        let db = app.database.unwrap();
        assert!(db.tables.is_empty());
        assert!(db.selected.is_empty());
    }

    #[test]
    fn export_does_not_change_native_save_target_or_unsaved_edits() {
        let (mut app, requests, events) = workbench();
        app.saved_path = Some("/tmp/original.qf".into());
        app.snapshot.loaded = true;
        app.dirty = true;
        app.submit(native!({"op":"export", "path":"/tmp/export.csv"}));
        assert_eq!(requests.try_recv().unwrap()["op"], "export");
        complete(&mut app, &events, "export", true);
        assert!(app.dirty);
        app.save_current();
        assert_eq!(requests.try_recv().unwrap()["path"], "/tmp/original.qf");
    }

    #[test]
    fn scripts_creating_or_replacing_tables_clear_save_target_even_on_failure() {
        for initially_loaded in [false, true] {
            for ok in [false, true] {
                let (mut app, requests, events) = workbench();
                app.snapshot.loaded = initially_loaded;
                app.snapshot.table_generation = 8;
                app.saved_path = initially_loaded.then(|| "/tmp/old.qf".into());
                app.selected_column = "Old column".into();
                app.submit(native!({"op":"run_julia_script", "source":"using QingFeng"}));
                assert_eq!(requests.try_recv().unwrap()["op"], "run_julia_script");
                let mut response = reply(ok);
                response.snapshot = Some(Snapshot {
                    loaded: true,
                    table_generation: 9,
                    ..Snapshot::default()
                });
                events
                    .send(Event {
                        op: "run_julia_script".into(),
                        result: Ok(response),
                    })
                    .unwrap();
                app.receive(&egui::Context::default());
                assert!(app.dirty);
                assert!(app.saved_path.is_none());
                assert!(app.selected_column.is_empty());
                app.submit(native!({"op":"close"}));
                assert!(app.confirm_replace.is_some());
                assert!(requests.try_recv().is_err());
            }
        }
    }
}

#[cfg(test)]
#[path = "ui_checks.rs"]
mod ui_checks;
