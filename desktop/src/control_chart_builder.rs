use super::{BLUE, Column, LauncherOptions, RED, Reply, Snapshot, Tab, Workbench, disclosure_mark, paint_model_marker};
use crate::{i18n::t, model::ReportNode, native, payload::{FromValue, Value}};
use crate::interactive_plot::{data_bounds_iter, format_tick, nice_ticks, read_f64_vec};
use eframe::egui::containers::menu::{MenuButton, MenuConfig};
use eframe::egui::{self, Align2, Color32, FontId, Rect, RichText, Sense, Stroke, Ui, pos2, vec2};
use std::{collections::BTreeMap, time::Instant};

#[path = "control_chart_interaction.rs"]
mod interaction;
use interaction::GraphTools;

const PREVIEW: &str = "control_chart_preview";

fn caption() -> &'static str {
    t("Control Chart Builder", "控制图生成器")
}

pub(super) fn title(snapshot: &Snapshot) -> String {
    format!("{} - {}", snapshot.title, caption())
}

#[derive(Clone, Default, PartialEq)]
pub(super) struct Setup {
    responses: Vec<String>,
    horizontal: String,
    time: bool,
    by: Vec<String>,
    options: LauncherOptions,
    display: [Display; 2],
}

#[derive(Clone, Default, PartialEq)]
struct Display {
    hide_line: bool,
    hide_points: bool,
    hide_center: bool,
    hide_lower: bool,
    hide_upper: bool,
    zones: bool,
    shade_zones: bool,
    hide_grid: bool,
    hide_hover: bool,
    show_values: bool,
    legend: bool,
    point_size: Option<f32>,
    extra_limit: Option<f64>,
}

impl Display {
    fn request(&self) -> Value {
        native!({"show_points": !self.hide_points, "connect_line": !self.hide_line,
            "show_center": !self.hide_center, "show_lower": !self.hide_lower, "show_upper": !self.hide_upper,
            "zones": self.zones, "shade_zones": self.shade_zones, "show_grid": !self.hide_grid,
            "extra_limit": self.extra_limit})
    }
}

impl Setup {
    fn same_analysis(&self, other: &Self) -> bool {
        self.responses == other.responses && self.horizontal == other.horizontal
            && self.time == other.time && self.by == other.by && self.options == other.options
    }

    fn roles(&self) -> BTreeMap<String, Vec<String>> {
        let horizontal = if self.horizontal.is_empty() { vec![] } else { vec![self.horizontal.clone()] };
        BTreeMap::from([("y".into(), self.responses.clone()), ("x".into(), horizontal), ("by".into(), self.by.clone())])
    }

    fn display_request(&self) -> Value {
        let mut display = self.display[0].request();
        display["secondary"] = self.display[1].request();
        display
    }

    fn request(&self, operation: &str, generation: u64) -> Value {
        let mut options = self.options.control_options();
        if self.time && self.options.cc_chart == "auto" {
            options["chart"] = native!("imr");
        }
        native!({"op": operation, "platform": "ControlChart", "table_generation": generation,
            "roles": self.roles(), "options": options, "display": self.display_request()})
    }
}

enum Preview {
    Dirty,
    Waiting,
    Ready { chart: String, panels: Vec<Panel> },
    Failed(String),
}

pub(super) struct Builder {
    setup: Setup,
    undo: Vec<Setup>,
    selected: String,
    search: String,
    warning: String,
    show_properties: bool,
    preview: Preview,
    preview_id: u64,
    finished: bool,
    full_report: bool,
    tools: GraphTools,
    options_draft: Option<LauncherOptions>,
    focus: bool,
    pub(super) hidden: bool,
    pub(super) minimized: bool,
    pub(super) minimize: Option<bool>,
    pub(super) opened: Instant,
}

impl Builder {
    fn new(setup: Setup) -> Self {
        Self {
            selected: setup.responses.first().cloned().unwrap_or_default(), setup,
            undo: vec![], search: String::new(), warning: String::new(), show_properties: true,
            preview: Preview::Dirty, preview_id: 0, finished: false, full_report: false, tools: GraphTools::default(), options_draft: None,
            focus: false, hidden: false, minimized: false, minimize: None, opened: Instant::now(),
        }
    }

    pub(super) fn report_toolbar(&mut self, ui: &mut Ui) {
        ui.heading(caption());
        ui.toggle_value(&mut self.full_report, t("Full Report", "完整报告"));
        if !self.full_report {
            self.tools.toolbar(ui);
            ui.toggle_value(&mut self.show_properties, t("Show Properties", "显示属性"));
        }
    }

    pub(super) fn display_request(&self) -> Value { self.setup.display_request() }

    fn record_change(&mut self, before: Setup, undo: bool) {
        if !undo {
            if self.undo.len() == 100 { self.undo.remove(0); }
            self.undo.push(before);
        }
    }
}

impl Workbench {
    pub(super) fn recall_control_builder(&mut self) {
        let already_open = self.control_builder.is_some();
        self.open_control_builder(BTreeMap::new());
        if !already_open && let (Some(builder), Some(setup)) = (&mut self.control_builder, &self.last_control_setup) {
            builder.setup = setup.clone();
            builder.selected = setup.responses.first().cloned().unwrap_or_default();
        }
    }

    pub(super) fn open_control_builder(&mut self, mut roles: BTreeMap<String, Vec<String>>) {
        if !self.snapshot.loaded { return; }
        if let Some(builder) = &mut self.control_builder {
            builder.hidden = false;
            builder.minimize = Some(false);
            builder.focus = true;
            return;
        }
        let responses = roles.remove("y").unwrap_or_default();
        self.control_builder = Some(Builder::new(Setup {
            responses,
            horizontal: roles.remove("x").and_then(|mut names| names.pop()).unwrap_or_default(),
            by: roles.remove("by").unwrap_or_default(),
            ..Default::default()
        }));
    }

    fn publish_control(&mut self, builder: Builder) {
        let mut request = builder.setup.request("launch", self.snapshot.table_generation);
        request["preview_id"] = native!(builder.preview_id);
        self.pending_control = Some(builder);
        self.submit(request);
    }

    pub(super) fn restore_pending_control(&mut self) {
        if let Some(mut builder) = self.pending_control.take() && self.control_builder.is_none() {
            builder.invalidate();
            builder.finished = false;
            builder.show_properties = true;
            builder.focus = true;
            self.control_builder = Some(builder);
        }
    }

    pub(super) fn finished_control(&mut self, data: &Value) -> Option<Builder> {
        let mut builder = self.pending_control.take().or_else(|| self.last_control_setup.clone().map(Builder::new))?;
        if data["reuse_preview"] != true {
            builder.load_panels(data, self.snapshot.table_generation);
        }
        if !matches!(builder.preview, Preview::Ready { .. }) { return None; }
        if !builder.finished { builder.show_properties = false; }
        builder.finished = true;
        builder.preview_id = 0;
        self.last_platform = Some("ControlChart".into());
        self.last_roles = builder.setup.roles();
        self.last_control_setup = Some(builder.setup.clone());
        let mut redo = builder.setup.request("launch", self.snapshot.table_generation);
        redo["preview_id"] = native!(0);
        self.last_launch_request = Some(redo);
        Some(builder)
    }

    pub(super) fn show_control_report(&mut self, ui: &mut Ui) -> bool {
        if self.control_report.as_ref().is_none_or(|builder| builder.full_report) { return false; }
        let mut builder = self.control_report.take().unwrap();
        let before = builder.setup.clone();
        let idle = !self.busy && self.pending.is_empty() && self.pending_control.is_none();
        if builder.show_properties {
            egui::SidePanel::left("report_control_properties").default_width(250.0).show_inside(ui, |ui| {
                ui.add_enabled_ui(idle, |ui| builder.properties(ui, &self.snapshot));
            });
        }
        ui.add_enabled_ui(idle, |ui| builder.canvas(ui, &self.snapshot));
        if let Some(selection) = builder.tools.selection.take() {
            self.submit(selection);
            self.activate_view(ui.ctx(), Tab::Data);
        }
        let undo = builder.take_undo();
        if before != builder.setup {
            if builder.setup.responses.is_empty() {
                builder.setup = before;
                self.report_open = false;
            } else if before.same_analysis(&builder.setup) {
                if before.display_request() != builder.display_request() {
                    self.snapshot.plot_paths.fill(String::new());
                    self.requested_plot_renders.clear();
                    self.last_control_setup = Some(builder.setup.clone());
                    if let Some(request) = &mut self.last_launch_request && !request["preview_id"].is_null() {
                        request["display"] = builder.display_request();
                    }
                }
                builder.record_change(before, undo);
            } else {
                let mut next = Builder::new(std::mem::replace(&mut builder.setup, before));
                next.finished = true;
                next.show_properties = builder.show_properties;
                next.tools.size = builder.tools.size;
                next.undo.clone_from(&builder.undo);
                next.record_change(builder.setup.clone(), undo);
                self.publish_control(next);
            }
            ui.ctx().request_repaint();
        }
        self.control_report = Some(builder);
        true
    }

    pub(super) fn control_builder_window(&mut self, ctx: &egui::Context) {
        if self.control_builder.as_ref().is_none_or(|builder| builder.hidden) { return; }
        ctx.show_viewport_immediate(
            egui::ViewportId::from_hash_of("control_chart_builder"),
            egui::ViewportBuilder::default()
                .with_icon(crate::icons::application_icon())
                .with_app_id("org.qingfeng.QingFeng")
                .with_title(title(&self.snapshot))
                .with_inner_size([1440.0, 800.0])
                .with_min_inner_size([740.0, 480.0]),
            |child, _class| self.control_builder_surface(child),
        );
    }

    pub(super) fn control_builder_surface(&mut self, ctx: &egui::Context) {
        let Some(mut builder) = self.control_builder.take() else { return; };
        if !self.snapshot.loaded || ctx.input(|input| input.viewport().close_requested()) { return; }
        if let Some(minimized) = builder.minimize.take() {
            ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(minimized));
        }
        builder.minimized = ctx.input(|input| input.viewport().minimized).unwrap_or(false);
        if std::mem::take(&mut builder.focus) { ctx.send_viewport_cmd(egui::ViewportCommand::Focus); }
        let idle = self.ready && !self.busy && self.pending.is_empty()
            && self.confirm_replace.is_none() && self.after_save.is_none();
        let before = builder.setup.clone();
        let mut undo = false;
        let mut done = false;
        egui::TopBottomPanel::top("control_builder_tools").show(ctx, |ui| {
            ui.allocate_ui_with_layout(vec2(ui.available_width(), 25.0), egui::Layout::right_to_left(egui::Align::Center), |ui| {
                let config = MenuConfig::new().close_behavior(egui::PopupCloseBehavior::CloseOnClickOutside);
                let (_, popup) = MenuButton::new(t("Chart Options", "控制图选项")).config(config).ui(ui, |ui| {
                    ui.set_width(410.0);
                    let draft = builder.options_draft.get_or_insert_with(|| builder.setup.options.clone());
                    draft.control_fields(ui, &self.snapshot, &builder.setup.responses);
                    if ui.button(t("Apply", "应用")).clicked() {
                        builder.setup.options.clone_from(draft);
                        ui.close();
                    }
                });
                if popup.is_none() { builder.options_draft = None; }
                ui.toggle_value(&mut builder.show_properties, t("Show Properties", "显示属性"));
                ui.menu_button(t("Column Switcher", "列切换器"), |ui| {
                    egui::ScrollArea::vertical().max_height(330.0).show(ui, |ui| {
                        for column in self.snapshot.columns.iter().filter(|column| column.kind == "continuous") {
                            if ui.selectable_label(builder.setup.responses.contains(&column.name), &column.name).clicked() {
                                builder.selected = column.name.clone();
                                builder.assign(Role::Process, &column.name, &self.snapshot);
                                ui.close();
                            }
                        }
                    });
                });
                if ui.button(t("Data Filter", "数据过滤器")).clicked() { self.open_data_filter(); }
                if ui.button(t("Show Data Table", "显示数据表")).clicked() { self.activate_view(ctx, Tab::Data); }
                if ui.available_width() < 245.0 {
                    ui.menu_button(t("Graph Tools", "图形工具"), |ui| builder.tools.toolbar(ui));
                } else {
                    builder.tools.toolbar(ui);
                }
            });
            ui.separator();
            ui.horizontal(|ui| {
                disclosure_mark(ui);
                ui.heading(caption());
                if !self.online() { ui.colored_label(RED, &self.error); }
                else if !builder.warning.is_empty() { ui.colored_label(RED, &builder.warning); }
            });
        });
        egui::SidePanel::left("control_builder_columns").default_width(248.0).width_range(222.0..=360.0).show(ctx, |ui| {
            ui.horizontal(|ui| {
                ui.spacing_mut().item_spacing.x = 3.0;
                ui.spacing_mut().button_padding.x = 4.0;
                undo = ui.add_enabled(!builder.undo.is_empty(), egui::Button::new(t("Undo", "撤销"))).clicked();
                if ui.button(t("Start Over", "重新开始")).clicked() {
                    builder.setup = Setup::default();
                    builder.selected.clear();
                    builder.search.clear();
                    builder.warning.clear();
                }
                let ready = idle && matches!(builder.preview, Preview::Ready { .. });
                done = ui.add_enabled(ready, egui::Button::new(RichText::new(t("Done", "完成")).color(Color32::WHITE)).fill(BLUE)).clicked();
                let by = builder.setup.by.join(", ");
                let width = ui.available_width().max(if by.is_empty() { 32.0 } else { 62.0 });
                builder.role(ui, Role::By, &by, width, &self.snapshot);
            });
            builder.sidebar(ui, &self.snapshot);
        });
        egui::CentralPanel::default().show(ctx, |ui| builder.canvas(ui, &self.snapshot));
        builder.tools.undo |= undo;
        undo = builder.take_undo();
        if before != builder.setup {
            if !before.same_analysis(&builder.setup) {
                builder.invalidate();
            }
            builder.record_change(before, undo);
            ctx.request_repaint();
        }
        let generation = self.snapshot.table_generation;
        if done && matches!(builder.preview, Preview::Ready { .. }) {
            self.publish_control(builder);
            return;
        }
        let preview = (idle && !builder.setup.responses.is_empty() && matches!(builder.preview, Preview::Dirty))
            .then(|| builder.setup.request(PREVIEW, generation));
        if preview.is_some() { builder.preview = Preview::Waiting; }
        self.control_builder = Some(builder);
        if let Some(request) = preview { self.submit(request); }
    }
}

#[derive(Clone, Copy)]
enum Role { Process, Add, Phase, Subgroup, Time, By }

impl Role {
    fn label(self) -> &'static str {
        match self {
            Self::Process => t("Y, Process", "Y，过程"),
            Self::Add => t("New Y Chart", "新建 Y 图"),
            Self::Phase => t("Phase", "阶段"),
            Self::Subgroup => t("Subgroup", "子组"),
            Self::Time => t("Time", "时间"),
            Self::By => t("By", "分组"),
        }
    }
}

struct DragColumn(String);

impl Builder {
    fn take_undo(&mut self) -> bool {
        if !std::mem::take(&mut self.tools.undo) { return false; }
        let Some(previous) = self.undo.pop() else { return false; };
        self.selected = previous.responses.first().cloned().unwrap_or_default();
        self.setup = previous;
        self.warning.clear();
        true
    }

    pub(super) fn invalidate(&mut self) {
        self.preview = Preview::Dirty;
        self.preview_id = 0;
        self.tools.reset_axes();
    }

    pub(super) fn receive(&mut self, reply: Result<Reply, String>, generation: u64) {
        if !matches!(self.preview, Preview::Waiting) { return; }
        match reply {
            Err(error) => self.preview = Preview::Failed(error),
            Ok(reply) if !reply.ok => self.preview = Preview::Failed(reply.error),
            Ok(reply) => self.load_panels(&reply.data.unwrap_or_default(), generation),
        }
    }

    fn load_panels(&mut self, data: &Value, generation: u64) {
        let panels = data["panels"].as_array().map(Vec::as_slice).unwrap_or_default();
        self.preview_id = data["preview_id"].as_u64().unwrap_or_default();
        self.preview = if data["table_generation"].as_u64() != Some(generation) || panels.is_empty() {
            Preview::Failed(t("No current chart data.", "没有可用的控制图数据。").into())
        } else {
            match panels.iter().map(Panel::new).collect::<Result<Vec<_>, _>>() {
                Ok(panels) => Preview::Ready { chart: data["chart"].as_str().unwrap_or_default().into(), panels },
                Err(error) => Preview::Failed(error),
            }
        };
    }

    fn assign(&mut self, role: Role, name: &str, snapshot: &Snapshot) {
        let Some(column) = snapshot.columns.iter().find(|column| column.name == name) else { return; };
        self.warning.clear();
        match role {
            Role::Process | Role::Add => {
                if column.kind != "continuous" {
                    self.warning = t("Y requires a continuous column.", "Y 需要连续列。").into();
                    return;
                }
                if matches!(role, Role::Process) { self.setup.responses.clear(); }
                if !self.setup.responses.contains(&column.name) { self.setup.responses.push(name.into()); }
            }
            Role::Time | Role::Subgroup => {
                self.setup.horizontal = name.into();
                self.setup.time = matches!(role, Role::Time);
            }
            Role::Phase => self.setup.options.cc_phase = name.into(),
            Role::By => {
                if !self.setup.by.contains(&column.name) { self.setup.by.push(name.into()); }
            }
        }
    }

    fn drop_zone(&mut self, ui: &Ui, response: &egui::Response, role: Role, snapshot: &Snapshot) {
        if let Some(column) = response.dnd_hover_payload::<DragColumn>() {
            let rect = response.rect.shrink2(response.rect.size() * 0.06);
            let radius = if matches!(role, Role::Process) { 36 } else { 5 };
            let painter = ui.painter();
            painter.rect_filled(rect, radius, Color32::from_rgba_unmultiplied(65, 155, 255, 45));
            painter.rect_stroke(rect, radius, (2.0, Color32::from_rgb(62, 151, 238)), egui::StrokeKind::Inside);
            if matches!(role, Role::Process) {
                painter.text(rect.center(), egui::Align2::CENTER_CENTER, format!("Y: {}", column.0), egui::FontId::proportional(18.0), BLUE);
            }
        }
        if let Some(column) = response.dnd_release_payload::<DragColumn>() {
            self.assign(role, &column.0, snapshot);
        } else if response.clicked() && (!matches!(role, Role::Process) || self.setup.responses.is_empty()) {
            self.assign(role, &self.selected.clone(), snapshot);
        }
    }

    fn role(&mut self, ui: &mut Ui, role: Role, value: &str, width: f32, snapshot: &Snapshot) {
        let mut label = role.label().to_owned();
        if !value.is_empty() { label.push_str(&format!(": {value}")); }
        let button_width = if value.is_empty() { width } else { width - 34.0 };
        let zone = matches!(role, Role::Phase | Role::Time | Role::Subgroup);
        let height = if zone { 38.0 } else { 21.0 };
        let mut button = egui::Button::new(&label).truncate();
        if zone && value.is_empty() {
            button = button.fill(ui.visuals().faint_bg_color).stroke(ui.visuals().widgets.noninteractive.bg_stroke).corner_radius(0);
        }
        let response = ui.add_sized([button_width.max(20.0), height], button).on_hover_text(&label);
        self.drop_zone(ui, &response, role, snapshot);
        if !value.is_empty() && ui.small_button("×").on_hover_text(t("Remove", "移除")).clicked() {
            match role {
                Role::Time | Role::Subgroup => { self.setup.horizontal.clear(); self.setup.time = false; }
                Role::Phase => self.setup.options.cc_phase.clear(),
                Role::By => self.setup.by.clear(),
                _ => {}
            }
        }
    }

    fn source_column(&mut self, ui: &mut Ui, column: &Column, snapshot: &Snapshot) {
        let font = egui::TextStyle::Body.resolve(ui.style());
        let size = vec2(ui.available_width(), (font.size + 7.0).max(22.0));
        let (rect, response) = ui.allocate_exact_size(size, Sense::click_and_drag());
        if response.clicked() || response.drag_started() { self.selected = column.name.clone(); }
        if response.double_clicked() { self.assign(Role::Add, &column.name, snapshot); }
        if response.drag_started() { response.dnd_set_drag_payload(DragColumn(column.name.clone())); }
        if ui.is_rect_visible(rect) {
            let painter = ui.painter_at(rect);
            if self.selected == column.name {
                painter.rect_filled(rect, 1, ui.visuals().selection.bg_fill);
            } else if response.hovered() {
                painter.rect_filled(rect, 1, ui.visuals().widgets.hovered.weak_bg_fill);
            }
            let icon = Rect::from_center_size(rect.left_center() + vec2(10.0, 0.0), vec2(16.0, 20.0));
            paint_model_marker(ui, icon, column);
            painter.text(rect.left_center() + vec2(21.0, 0.0), Align2::LEFT_CENTER, &column.name, font, ui.visuals().text_color());
        }
        response.on_hover_cursor(egui::CursorIcon::Grab).on_hover_text(&column.name);
    }

    fn sidebar(&mut self, ui: &mut Ui, snapshot: &Snapshot) {
        ui.horizontal(|ui| {
            disclosure_mark(ui);
            ui.heading(format!("{} {}", snapshot.columns.len(), t("Columns", "列")));
        });
        ui.add(egui::TextEdit::singleline(&mut self.search).desired_width(f32::INFINITY)
            .hint_text(t("Enter column name", "输入列名")));
        let search = self.search.to_lowercase();
        let height = if self.show_properties { (ui.available_height() * 0.35).clamp(105.0, 250.0) }
            else { (ui.available_height() - 42.0).max(105.0) };
        egui::Frame::group(ui.style()).inner_margin(3).show(ui, |ui| {
            egui::ScrollArea::vertical().id_salt("source_columns").max_height(height).auto_shrink([false, false]).show(ui, |ui| {
                ui.spacing_mut().item_spacing = vec2(3.0, 1.0);
                let attributes = &snapshot.column_options["attributes"];
                let mut groups = BTreeMap::<&str, Vec<&Column>>::new();
                let mut entries = Vec::new();
                for column in &snapshot.columns {
                    let group = attributes[&column.name]["group"].as_str().unwrap_or_default();
                    if !search.is_empty() && !column.name.to_lowercase().contains(&search)
                        && !group.to_lowercase().contains(&search) { continue; }
                    if group.is_empty() || !groups.contains_key(group) { entries.push((group, column)); }
                    if !group.is_empty() { groups.entry(group).or_default().push(column); }
                }
                for (group, column) in entries {
                    if group.is_empty() {
                        self.source_column(ui, column, snapshot);
                    } else {
                        let members = &groups[group];
                        let selected = members.iter().filter(|member| self.selected == member.name).count();
                        egui::CollapsingHeader::new(format!("{group} ({}/{selected})", members.len()))
                            .id_salt((snapshot.table_generation, group, search.is_empty()))
                            .default_open(!search.is_empty() || selected > 0 || members.len() <= 8)
                            .show(ui, |ui| {
                                for member in members { self.source_column(ui, member, snapshot); }
                            });
                    }
                }
            });
        });
        ui.horizontal(|ui| {
            let width = ui.available_width();
            self.setup.options.chart_selector(ui, width - 106.0, true);
            self.role(ui, Role::Add, "", 96.0, snapshot);
        });
        if self.show_properties { self.properties(ui, snapshot); }
    }

    fn properties(&mut self, ui: &mut Ui, snapshot: &Snapshot) {
        egui::ScrollArea::vertical().id_salt("point_controls").show(ui, |ui| {
            ui.spacing_mut().item_spacing.y = 1.0;
            ui.spacing_mut().interact_size.y = 17.0;
            ui.visuals_mut().collapsing_header_frame = true;
            let chart = match &self.preview {
                Preview::Ready { chart, .. } => chart.clone(),
                _ => self.setup.options.cc_chart.clone(),
            };
            for index in 0..panel_count(&chart) {
                ui.push_id(index, |ui| self.setup.panel_controls(ui, &chart, index, snapshot));
            }
            if chart != "cusum" { ui.checkbox(&mut self.setup.options.cc_tests, t("Tests 1–8", "检验 1–8")); }
        });
    }
}

fn panel_count(chart: &str) -> usize {
    if matches!(chart, "imr" | "xbar_r" | "xbar_s" | "presummarize") { 2 } else { 1 }
}

impl Setup {
    fn panel_controls(&mut self, ui: &mut Ui, chart: &str, index: usize, snapshot: &Snapshot) {
        let settings = &mut self.display[index];
        let options = &mut self.options;
        let number = index + 1;
        let statistic = match (chart, index) {
            ("imr" | "im" | "presummarize", 0) => t("Individual", "单值"),
            ("imr" | "presummarize", 1) | ("mr", _) => t("Moving Range", "移动极差"),
            ("xbar_r" | "xbar_s" | "xbar", 0) => t("Mean", "均值"),
            ("xbar_r", 1) | ("r", _) => t("Range", "极差"),
            ("xbar_s", 1) | ("s", _) => t("Std Dev", "标准差"),
            ("auto", _) => t("Auto", "自动"),
            _ => chart,
        };
        let points = format!("{}[{number}]", t("Points", "点"));
        egui::CollapsingHeader::new(RichText::new(points).size(16.0).strong()).default_open(true).show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.label(t("Statistic", "统计量"));
                if index == 0 && matches!(chart, "auto" | "imr" | "im" | "xbar_r" | "xbar_s" | "xbar") {
                    egui::ComboBox::from_id_salt("statistic").selected_text(statistic).show_ui(ui, |ui| {
                        for (preset, label) in [("auto", t("Auto", "自动")), ("imr", t("Individual", "单值")),
                            ("xbar_r", t("Mean and Range", "均值与极差")), ("xbar_s", t("Mean and Std Dev", "均值与标准差"))] {
                            ui.selectable_value(&mut options.cc_chart, preset.into(), label);
                        }
                    });
                } else { ui.label(statistic); }
            });
            settings.points(ui);
        });
        if chart == "cusum" { return; }
        let limits = format!("{}[{number}]", t("Limits", "控制限"));
        egui::CollapsingHeader::new(RichText::new(limits).size(16.0).strong()).default_open(true).show(ui, |ui| {
            if matches!(chart, "imr" | "im" | "mr") {
                ui.horizontal(|ui| {
                    ui.label("Sigma");
                    egui::ComboBox::from_id_salt("sigma").selected_text(options.sigma_method())
                        .show_ui(ui, |ui| options.sigma_choices(ui));
                });
            }
            if chart != "run" {
                ui.checkbox(&mut settings.zones, t("Zones", "分区"));
                ui.checkbox(&mut settings.shade_zones, t("Shade Zones", "分区着色"));
                if index == 0 && matches!(chart, "imr" | "im" | "auto") && options.cc_phase.is_empty() && options.cc_capability {
                    options.spec_lines_checkbox(ui, snapshot, &self.responses, t("Spec Limits", "规格限"));
                }
                let config = MenuConfig::new().close_behavior(egui::PopupCloseBehavior::CloseOnClickOutside);
                let _ = MenuButton::new(t("Set Control Limits", "设置控制限")).config(config).ui(ui, |ui| options.limit_editor(ui, chart));
            }
            settings.lines(ui);
        });
    }
}

impl Builder {
    fn canvas(&mut self, ui: &mut Ui, snapshot: &Snapshot) {
        self.tools.clipboard(ui);
        let height = ui.available_height();
        let (rows, stride, summary) = match &self.preview {
            Preview::Ready { panels, chart } => {
                let stride = panel_count(chart);
                (panels.len().div_ceil(stride), stride, panels.iter().any(|panel| !panel.summary.is_empty()))
            }
            _ => return self.chart(ui, snapshot, 0, (height - 130.0).max(140.0)),
        };
        let available = (ui.available_width() - 18.0).max(260.0);
        let wide = summary && available >= 990.0;
        let ratio = if self.finished { 0.45 } else { 0.40 };
        let width = if wide { (available * ratio).min(available - 605.0) } else { available };
        let minimum = if stride == 2 { 330.0 } else { 210.0 };
        let fitted = if rows > 1 || (summary && !wide) { minimum }
            else { (height - if self.finished { 64.0 } else { 135.0 }).max(minimum) };
        let size = self.tools.size.unwrap_or(vec2(width, fitted));
        let report_width = if wide { (available - size.x - 8.0).max(600.0) } else { available.max(600.0) };
        egui::ScrollArea::both().id_salt("control_with_capability").auto_shrink([false, false])
            .scroll_source(egui::scroll_area::ScrollSource { drag: false, ..Default::default() }).show(ui, |ui| {
            for row in 0..rows {
                let first = row * stride;
                ui.push_id(row, |ui| {
                    let layout = if wide { egui::Layout::left_to_right(egui::Align::TOP) } else { egui::Layout::top_down(egui::Align::LEFT) };
                    ui.with_layout(layout, |ui| {
                        ui.vertical(|ui| {
                            ui.set_width(size.x);
                            self.chart(ui, snapshot, first, size.y);
                        });
                        if let Preview::Ready { panels, .. } = &self.preview {
                            let nodes = &panels[first].summary;
                            if nodes.is_empty() { return; }
                            ui.vertical(|ui| {
                                ui.set_width(report_width);
                                if wide { ui.add_space(29.0); }
                                ui.spacing_mut().item_spacing = vec2(5.0, 2.0);
                                ui.spacing_mut().indent = 13.0;
                                ui.visuals_mut().collapsing_header_frame = true;
                                super::render_nodes(ui, snapshot.table_generation, nodes, &[], &mut Default::default(),
                                    &mut Default::default(), 0, nodes.len(), &mut Vec::new());
                            });
                        }
                    });
                });
                if row + 1 < rows { ui.separator(); }
            }
        });
    }

    fn chart(&mut self, ui: &mut Ui, snapshot: &Snapshot, first: usize, height: f32) {
        let heading = match &self.preview {
            Preview::Ready { chart, .. } => match chart.as_str() {
                "imr" => t("Individual & Moving Range chart of", "单值与移动极差图："),
                "xbar_r" => t("XBar & Range chart of", "均值与极差图："),
                "xbar_s" => t("XBar & Std Dev chart of", "均值与标准差图："),
                _ => t("Control Chart of", "控制图："),
            },
            _ => Role::Process.label(),
        };
        let response_index = match &self.preview {
            Preview::Ready { chart, .. } => (first / panel_count(chart)) % self.setup.responses.len().max(1),
            _ => 0,
        };
        ui.horizontal(|ui| {
            let response = self.setup.responses.get(response_index).cloned().unwrap_or_default();
            let title = format!("{heading} {response}");
            ui.add_sized([ui.available_width() - 36.0, 28.0], egui::Label::new(RichText::new(&title).heading().strong()).truncate()).on_hover_text(title);
            if !self.finished && !response.is_empty() && ui.small_button("×").on_hover_text(t("Remove Y", "移除 Y")).clicked() {
                self.setup.responses.remove(response_index);
            }
        });
        if !self.finished { ui.horizontal(|ui| {
            ui.add_space(76.0);
            let phase = self.setup.options.cc_phase.clone();
            let width = ui.available_width();
            self.role(ui, Role::Phase, &phase, width, snapshot);
        }); }
        let response = match &self.preview {
            Preview::Ready { panels, chart } => {
                let (area, response) = ui.allocate_exact_size(vec2(ui.available_width(), height), Sense::hover());
                if ui.is_rect_visible(area) {
                    let end = (first + panel_count(chart)).min(panels.len());
                    self.tools.draw(ui, area, first, &panels[first..end], chart, &mut self.setup,
                        response_index, snapshot, &mut self.show_properties, !self.undo.is_empty(), self.finished);
                }
                response
            }
            state => {
                let (rect, response) = ui.allocate_exact_size(vec2(ui.available_width(), height), Sense::click());
                let painter = ui.painter();
                painter.rect_filled(rect, 3, Color32::WHITE);
                painter.rect_stroke(rect, 3, (1.0, Color32::LIGHT_GRAY), egui::StrokeKind::Inside);
                let (message, color) = match state {
                    Preview::Failed(error) => (error.as_str(), RED),
                    _ if self.setup.responses.is_empty() => (t("Drop a continuous column here", "将连续列拖到此处"), BLUE),
                    _ => (t("Computing control chart…", "正在计算控制图…"), Color32::GRAY),
                };
                let text = painter.layout(message.into(), FontId::proportional(17.0), color, rect.width() * 0.82);
                painter.galley(rect.center() - text.size() * 0.5, text, color);
                response
            }
        };
        if self.finished {
            let label = if self.setup.horizontal.is_empty() { Role::Subgroup.label() } else { &self.setup.horizontal };
            ui.add_sized([ui.available_width(), 18.0], egui::Label::new(label));
            return;
        }
        self.drop_zone(ui, &response, Role::Process, snapshot);
        ui.horizontal(|ui| {
            let name = self.setup.horizontal.clone();
            let time = self.setup.time;
            self.role(ui, Role::Time, if time { &name } else { "" }, 110.0, snapshot);
            let width = ui.available_width();
            self.role(ui, Role::Subgroup, if time { "" } else { &name }, width, snapshot);
        });
    }
}

const GREEN: Color32 = Color32::from_rgb(40, 158, 84);
const LIMIT: Color32 = Color32::from_rgb(219, 56, 85);

struct Panel {
    summary: Vec<ReportNode>,
    group: String,
    ylabel: String,
    labels: Vec<String>,
    sequential: bool,
    phases: Vec<String>,
    series: Vec<Vec<f64>>,
    references: Vec<(Vec<f64>, Color32)>,
    sigma: Vec<f64>,
    marked: Vec<bool>,
    bounds: (f64, f64),
}

impl Panel {
    fn compact_limits(values: Vec<f64>) -> Vec<f64> {
        if let Some(&first) = values.first() && first.is_finite() && values.iter().all(|value| *value == first) {
            return vec![first];
        }
        values
    }

    fn limit_at(values: &[f64], index: usize) -> Option<f64> {
        values.get(if values.len() == 1 { 0 } else { index }).copied()
    }

    fn new(panel: &Value) -> Result<Self, String> {
        let data = &panel["data"];
        let options = &panel["options"];
        let mut series = Vec::new();
        let mut references = Vec::new();
        if let Some(threshold) = data["h"].as_f64() {
            series.push(read_f64_vec(&data["high"]));
            references.push((vec![threshold], LIMIT));
            if options["two_sided"] == true {
                series.push(read_f64_vec(&data["low"]).into_iter().map(|value| -value).collect());
                references.push((vec![-threshold], LIMIT));
            }
        } else {
            series.push(read_f64_vec(&data["statistic"]));
            for (key, color) in [("center", GREEN), ("lcl", LIMIT), ("ucl", LIMIT)] {
                references.push((Self::compact_limits(read_f64_vec(&data[key])), color));
            }
            for key in ["lsl", "usl", "target"] {
                if let Some(limit) = options[key].as_f64() {
                    references.push((vec![limit], Color32::from_rgb(210, 130, 30)));
                }
            }
        }
        let bounds = data_bounds_iter(series.iter().flatten()
            .chain(references.iter().flat_map(|(values, _)| values)).copied());
        let count = series[0].len();
        let mut marked: Vec<bool> = (0..count).map(|index| {
            data["row_markers"][index] == 3 || data["row_colors"][index] == 2
        }).collect();
        for violation in data["violations"].as_array().into_iter().flatten() {
            if let Some(index) = violation.as_u64().and_then(|number| number.checked_sub(1)) {
                if let Some(point) = marked.get_mut(index as usize) { *point = true; }
            }
        }
        let strings = |key: &str| (0..count).map(|index| data[key][index].as_str().unwrap_or_default().to_owned()).collect::<Vec<_>>();
        let labels = strings("labels");
        let sequential = count > 12 && labels.iter().enumerate().all(|(index, label)| label.parse::<usize>() == Ok(index + 1));
        let phases = if data["phase"].as_array().is_some_and(|items| items.iter().any(|item| item.as_str().is_some_and(|name| !name.is_empty()))) {
            strings("phase")
        } else { Vec::new() };
        Ok(Self {
            summary: Option::<Vec<ReportNode>>::from_value(panel["summary"].clone())?.unwrap_or_default(),
            sigma: Self::compact_limits(read_f64_vec(&data["sigma"])),
            group: panel["group"].as_str().unwrap_or_default().into(),
            ylabel: options["ylabel"].as_str().unwrap_or_default().into(),
            labels, sequential, phases, series, references, marked, bounds,
        })
    }

    fn plot_rect(&self, rect: Rect, ticks: bool) -> Rect {
        let gap = if self.phases.first().is_none_or(String::is_empty) { 1.0 } else { 20.0 };
        Rect::from_min_max(rect.min + vec2(79.0, gap), rect.max - vec2(14.0, if ticks { 24.0 } else { 2.0 }))
    }

    fn paint(&self, ui: &Ui, response: &egui::Response, setup: &Display, ticks: bool, view: interaction::PanelView) {
        let rect = response.rect;
        let count = self.labels.len();
        if count == 0 || rect.width() < 130.0 || rect.height() < 60.0 { return; }
        let painter = ui.painter().with_clip_rect(rect);
        let plot = self.plot_rect(rect, ticks);
        let ink = Color32::from_gray(44);
        painter.rect_filled(plot, 0, Color32::WHITE);
        painter.rect_stroke(plot, 0, (1.0, Color32::LIGHT_GRAY), egui::StrokeKind::Inside);
        let mut bounds = self.bounds;
        if let Some(limit) = setup.extra_limit {
            let padding = (bounds.1 - bounds.0) * 0.04;
            bounds = (bounds.0.min(limit - padding), bounds.1.max(limit + padding));
        }
        let (minimum, maximum) = view.vertical.bounds(bounds);
        let (start, end) = view.horizontal.bounds((0.0, count as f64));
        let scale = plot.width() / (end - start) as f32;
        let sample_x = |index: usize| plot.left() + scale * (index as f64 + 0.5 - start) as f32;
        let visible = (start.floor() as usize).min(count)..(end.ceil() as usize).min(count);
        let trace_range = visible.start.saturating_sub(1)..(visible.end + 1).min(count);
        let value_y = |value: f64| plot.bottom() - plot.height() * ((value - minimum) / (maximum - minimum)) as f32;
        let font = FontId::proportional(12.0);
        let label = painter.layout(self.ylabel.clone(), FontId::proportional(14.0), ink, plot.height());
        let origin = pos2(rect.left() + 16.0, plot.center().y) - label.size() * 0.5;
        painter.add(egui::epaint::TextShape::new(origin, label, ink)
            .with_angle_and_anchor(-std::f32::consts::FRAC_PI_2, Align2::CENTER_CENTER));
        for value in nice_ticks(minimum, maximum, (plot.height() / 44.0) as usize) {
            let level = value_y(value);
            if !setup.hide_grid { painter.hline(plot.x_range(), level, (0.5_f32, Color32::from_gray(233))); }
            painter.text(pos2(plot.left() - 5.0, level), Align2::RIGHT_CENTER, format_tick(value), font.clone(), ink);
        }
        if ticks && self.sequential && visible.len() > 12 {
            let target = ((plot.width() / 76.0) as usize).min(count);
            for tick in nice_ticks(start.max(0.0), end.min(count as f64), target) {
                if tick.fract() != 0.0 { continue; }
                let position = plot.left() + scale * ((tick - 0.5).max(0.0) - start) as f32;
                if !plot.x_range().contains(position) { continue; }
                painter.text(pos2(position, plot.bottom() + 4.0), Align2::CENTER_TOP, format_tick(tick), font.clone(), ink);
            }
        } else if ticks {
            let stride = visible.len().div_ceil((plot.width() / 66.0).max(1.0) as usize).max(1);
            for index in visible.clone().step_by(stride) {
                if !plot.x_range().contains(sample_x(index)) { continue; }
                let name = &self.labels[index];
                let short = if name.chars().count() > 9 { format!("{}…", name.chars().take(8).collect::<String>()) } else { name.clone() };
                painter.text(pos2(sample_x(index), plot.bottom() + 4.0), Align2::CENTER_TOP, short, font.clone(), ink);
            }
        }
        for index in visible.clone() {
            let Some(phase) = self.phases.get(index) else { break; };
            if phase.is_empty() || index > visible.start && self.phases[index - 1] == *phase { continue; }
            let boundary = (sample_x(index) - scale * 0.5).max(plot.left());
            painter.vline(boundary, plot.y_range(), (1.0, Color32::GRAY));
            painter.text(pos2(boundary + 3.0, rect.top()), Align2::LEFT_TOP, phase, font.clone(), BLUE);
        }
        let lines = painter.with_clip_rect(plot);
        let trace = |values: &[f64], stroke: Stroke| {
            let mut path = Vec::with_capacity(values.len().min(trace_range.len()));
            for index in trace_range.clone() {
                let Some(&value) = values.get(index) else { break; };
                if !value.is_finite() || !self.phases.is_empty() && index > 0 && self.phases[index] != self.phases[index - 1] {
                    if path.len() > 1 { lines.add(egui::Shape::line(std::mem::take(&mut path), stroke)); }
                    path.clear();
                }
                if value.is_finite() { path.push(pos2(sample_x(index), value_y(value))); }
            }
            if path.len() > 1 { lines.add(egui::Shape::line(path, stroke)); }
        };
        if (setup.zones || setup.shade_zones) && self.references.len() >= 3 {
            let bands = [GREEN, Color32::GOLD, LIMIT];
            let uniform = self.references[0].0.len() == 1 && self.sigma.len() == 1;
            let ranges = if uniform { 0..1 } else { visible.clone() };
            for index in ranges {
                let (Some(center), Some(sigma)) = (Self::limit_at(&self.references[0].0, index), Self::limit_at(&self.sigma, index)) else { break; };
                if !center.is_finite() || !sigma.is_finite() || sigma <= 0.0 { continue; }
                let left = if uniform { plot.left() } else { sample_x(index) - scale * 0.5 };
                let right = if uniform { plot.right() } else { left + scale };
                for sign in [-1.0, 1.0] {
                    for (zone, color) in bands.iter().enumerate() {
                        let inner = value_y(center + sign * sigma * zone as f64);
                        let outer = value_y(center + sign * sigma * (zone + 1) as f64);
                        if setup.shade_zones {
                            lines.rect_filled(Rect::from_two_pos(pos2(left, inner), pos2(right, outer)), 0, color.gamma_multiply(0.09));
                        }
                        if setup.zones && zone < 2 { lines.hline(left..=right, outer, (0.7_f32, Color32::GRAY)); }
                    }
                }
            }
        }
        for (index, (values, color)) in self.references.iter().enumerate() {
            if self.references.len() >= 3 && [setup.hide_center, setup.hide_lower, setup.hide_upper].get(index) == Some(&true) { continue; }
            let stroke = Stroke::new(1.6_f32, *color);
            if values.len() == 1 && values[0].is_finite() {
                lines.hline(plot.x_range(), value_y(values[0]), stroke);
            } else {
                trace(values, stroke);
            }
        }
        if let Some(limit) = setup.extra_limit {
            lines.hline(plot.x_range(), value_y(limit), (1.5_f32, BLUE));
            lines.text(pos2(plot.right() - 3.0, value_y(limit)), Align2::RIGHT_BOTTOM, format_tick(limit), font.clone(), BLUE);
        }
        if let Some(index) = view.selected.filter(|index| visible.contains(index)) {
            lines.vline(sample_x(index), plot.y_range(), (1.4_f32, BLUE));
            lines.text(pos2(sample_x(index), plot.top() + 2.0), Align2::CENTER_TOP, &self.labels[index], font.clone(), BLUE);
        }
        let radius = setup.point_size.unwrap_or(3.0);
        for (number, values) in self.series.iter().enumerate() {
            let color = if number == 0 { GREEN } else { BLUE };
            if !setup.hide_line { trace(values, Stroke::new(1.1_f32, if number == 0 { Color32::GRAY } else { BLUE })); }
            if setup.hide_points { continue; }
            for index in visible.clone() {
                let Some(&value) = values.get(index) else { break; };
                if !value.is_finite() { continue; }
                let point = pos2(sample_x(index), value_y(value));
                if !plot.contains(point) { continue; }
                if setup.show_values || view.selected == Some(index) {
                    lines.text(point - vec2(0.0, radius + 1.0), Align2::CENTER_BOTTOM, format_tick(value), font.clone(), BLUE);
                }
                if self.marked.get(index) == Some(&true) {
                    lines.add(egui::Shape::convex_polygon(vec![point + vec2(0.0, -radius - 1.0), point + vec2(-radius - 1.0, radius),
                        point + vec2(radius + 1.0, radius)], Color32::WHITE, (1.2_f32, LIMIT)));
                } else {
                    lines.circle(point, radius, Color32::WHITE, (1.1_f32, color));
                }
            }
        }
        if setup.legend {
            let legend = t("○ Observation    △ Marked / warning", "○ 观测值    △ 标记 / 警告");
            let galley = painter.layout_no_wrap(legend.into(), font, ink);
            let origin = plot.right_top() + vec2(-galley.size().x - 6.0, 5.0);
            lines.rect_filled(Rect::from_min_size(origin, galley.size()).expand(3.0), 2, Color32::WHITE);
            lines.galley(origin, galley, ink);
        }
        if !setup.hide_hover && !response.dragged() && !response.context_menu_opened()
            && let Some(pointer) = response.hover_pos().filter(|point| plot.contains(*point))
            && let Some(index) = view.horizontal.index((pointer.x - plot.left()) / plot.width(), count) {
            lines.vline(sample_x(index), plot.y_range(), (1.0, Color32::from_gray(170)));
            let values = self.series.iter().filter_map(|series| series.get(index)).map(|value| format_tick(*value)).collect::<Vec<_>>();
            let mut text = format!("{} · {}: {}", self.labels[index], self.ylabel, values.join(" / "));
            if self.references.len() >= 3 {
                for (label, (series, _)) in ["Avg", "LCL", "UCL"].iter().zip(&self.references) {
                    if let Some(value) = Self::limit_at(series, index).filter(|value| value.is_finite()) {
                        text.push_str(&format!("\n{label}: {}", format_tick(value)));
                    }
                }
            }
            response.clone().on_hover_text_at_pointer(text);
        }
    }
}

impl LauncherOptions {
    fn chart_selector(&mut self, ui: &mut Ui, width: f32, compact: bool) {
        let chart_label = |chart: &str| match chart {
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
        let label = if compact && self.cc_chart == "auto" { t("Shewhart Variables", "休哈特计量图") } else { chart_label(&self.cc_chart) };
        egui::ComboBox::from_id_salt("cc_chart_preset").width(width).truncate()
            .selected_text(label)
            .show_ui(ui, |ui| {
                for id in [
                    "auto", "imr", "xbar_r", "xbar_s", "xbar", "r", "s", "im", "mr",
                    "run", "p", "np", "c", "u", "levey_jennings", "presummarize",
                    "uwma", "ewma", "cusum",
                ] {
                    if ui.selectable_label(self.cc_chart == id, chart_label(id)).clicked() {
                        self.cc_chart = id.into();
                    }
                }
            });
    }

    fn spec_lines_checkbox(&mut self, ui: &mut Ui, snapshot: &Snapshot, responses: &[String], label: &str) {
        let attributes = &snapshot.column_options["attributes"];
        let enabled = responses.iter().filter(|name| attributes[name.as_str()]["show_spec_lines"] == true).count();
        let mixed = self.cc_show_specs.is_none() && enabled > 0 && enabled < responses.len();
        let mut visible = self.cc_show_specs.unwrap_or(enabled > 0 && enabled == responses.len());
        let response = ui.add(egui::Checkbox::new(&mut visible, label).indeterminate(mixed));
        if response.changed() { self.cc_show_specs = Some(visible); }
        response.context_menu(|ui| {
            if ui.button(t("Use column settings", "使用列设置")).clicked() {
                self.cc_show_specs = None;
                ui.close();
            }
        });
    }

    pub(super) fn control_fields(&mut self, ui: &mut Ui, snapshot: &Snapshot, responses: &[String]) {
        egui::Grid::new("cc_launcher_opts").num_columns(2).spacing([8.0, 4.0]).show(ui, |ui| {
            ui.label(t("Chart Type:", "图型:"));
            self.chart_selector(ui, 210.0, false);
            ui.end_row();

            ui.label(t("K Sigma:", "K Sigma:"));
            ui.add(egui::TextEdit::singleline(&mut self.cc_k).desired_width(90.0));
            ui.end_row();

            let needs_size = matches!(self.cc_chart.as_str(), "p" | "np" | "u");
            ui.label(if needs_size {
                t("Sample Size (n or col):", "样本大小（常数或列名）:")
            } else {
                t("Sample Size (optional):", "样本大小（可选）:")
            });
            ui.add(
                egui::TextEdit::singleline(&mut self.cc_sample_size)
                    .hint_text(if needs_size { t("required: e.g. 50", "必需，如 50 或列名") } else { t("optional: n or col", "可选：常数或列名") })
                    .desired_width(140.0),
            );
            ui.end_row();

            ui.label(t("Phase (optional):", "阶段列（可选）:"));
            egui::ComboBox::from_id_salt("cc_phase_col").width(150.0)
                .selected_text(if self.cc_phase.is_empty() { t("None", "无") } else { self.cc_phase.as_str() })
                .show_ui(ui, |ui| {
                    if ui.selectable_label(self.cc_phase.is_empty(), t("None", "无")).clicked() {
                        self.cc_phase.clear();
                    }
                    for column in &snapshot.columns {
                        if ui.selectable_label(self.cc_phase == column.name, &column.name).clicked() {
                            self.cc_phase = column.name.clone();
                        }
                    }
                });
            ui.end_row();

            match self.cc_chart.as_str() {
                "ewma" => {
                    ui.label(t("Weight (λ):", "权重 (λ):"));
                    ui.add(egui::TextEdit::singleline(&mut self.cc_weight).desired_width(90.0));
                    ui.end_row();
                }
                "uwma" => {
                    ui.label(t("Moving Avg Span:", "移动平均跨度:"));
                    ui.add(egui::TextEdit::singleline(&mut self.cc_span).desired_width(90.0));
                    ui.end_row();
                }
                "cusum" => {
                    ui.label(t("H / Shift / Head Start:", "H / 偏移 / 初始值:"));
                    ui.horizontal(|ui| {
                        ui.add(egui::TextEdit::singleline(&mut self.cc_h).desired_width(48.0));
                        ui.add(egui::TextEdit::singleline(&mut self.cc_shift).desired_width(48.0));
                        ui.add(egui::TextEdit::singleline(&mut self.cc_head_start).desired_width(48.0));
                    });
                    ui.end_row();
                }
                "presummarize" => {
                    ui.label(t("Summarize On:", "汇总指标:"));
                    ui.horizontal(|ui| {
                        ui.selectable_value(&mut self.cc_on, "means".into(), t("Group Means", "组均值"));
                        ui.selectable_value(&mut self.cc_on, "std_devs".into(), t("Group Std Devs", "组标准差"));
                    });
                    ui.end_row();
                }
                "imr" | "im" | "mr" => {
                    ui.label(t("Range Span:", "极差跨度:"));
                    ui.horizontal(|ui| {
                        ui.add(egui::TextEdit::singleline(&mut self.cc_range_span).desired_width(50.0));
                        egui::ComboBox::from_id_salt("cc_sigma_source").selected_text(self.sigma_method())
                            .show_ui(ui, |ui| self.sigma_choices(ui));
                    });
                    ui.end_row();
                }
                _ => {}
            }
        });
        ui.horizontal(|ui| {
            if self.cc_chart == "cusum" {
                ui.checkbox(&mut self.cc_two_sided, t("Two Sided", "双侧"));
                ui.checkbox(&mut self.cc_data_units, t("Data Units", "数据单位"));
            } else {
                ui.checkbox(&mut self.cc_tests, t("Tests 1–8", "检验 1–8"));
                if matches!(self.cc_chart.as_str(), "auto" | "xbar_r" | "xbar_s" | "xbar" | "p" | "np" | "c" | "u") {
                    ui.checkbox(&mut self.cc_oc_curve, t("OC Curve", "OC 曲线"));
                }
            }
        });
        if matches!(self.cc_chart.as_str(), "auto" | "imr" | "im") && self.cc_phase.is_empty() {
            ui.checkbox(&mut self.cc_capability, t("Process capability for individual charts", "单值图附带过程能力分析"));
            if self.cc_capability {
                ui.weak(t("Blank limits use each column's Spec Limits. Without LSL or USL, only charts are shown.",
                    "留空时读取各列的规格限。没有下限或上限时只显示控制图。"));
                ui.horizontal_wrapped(|ui| {
                    for (label, value) in [("LSL", &mut self.pc_lsl), (t("Target", "目标"), &mut self.pc_target), ("USL", &mut self.pc_usl)] {
                        ui.label(label);
                        ui.add(egui::TextEdit::singleline(value).hint_text(".").desired_width(65.0));
                    }
                });
                ui.horizontal_wrapped(|ui| {
                    self.spec_lines_checkbox(ui, snapshot, responses, t("Show spec limits", "显示规格线"));
                    ui.checkbox(&mut self.cc_probability, t("Normal probability plot", "正态概率图"));
                });
            }
        }
    }

    pub(super) fn control_options(&self) -> Value {
        let mut map = native!({"chart": self.cc_chart, "k": self.cc_k});
        if !self.cc_sample_size.trim().is_empty() { map["sample_size"] = native!(self.cc_sample_size); }
        if !self.cc_phase.is_empty() { map["phase"] = native!(self.cc_phase); }
        if !self.cc_sigma.trim().is_empty() { map["sigma"] = native!(self.cc_sigma); }
        if self.cc_overall_sigma && self.cc_sigma.trim().is_empty() && matches!(self.cc_chart.as_str(), "imr" | "im" | "mr" | "auto") {
            map["levey_jennings_sigma"] = native!(true);
        }
        match self.cc_chart.as_str() {
            "ewma" => { map["weight"] = native!(self.cc_weight); }
            "uwma" => { map["span"] = native!(self.cc_span); }
            "cusum" => {
                map["h"] = native!(self.cc_h);
                map["shift"] = native!(self.cc_shift);
                map["head_start"] = native!(self.cc_head_start);
                map["two_sided"] = native!(self.cc_two_sided);
                map["data_units"] = native!(self.cc_data_units);
            }
            "presummarize" => { map["on"] = native!(self.cc_on); }
            "imr" | "im" | "mr" => {
                map["range_span"] = native!(self.cc_range_span);
                map["median_moving_range"] = native!(self.cc_median_mr);
            }
            "auto" if self.cc_median_mr => { map["median_moving_range"] = native!(true); }
            _ => {}
        }
        if self.cc_tests && self.cc_chart != "cusum" { map["tests"] = native!(true); }
        if matches!(self.cc_chart.as_str(), "auto" | "imr" | "im") && self.cc_phase.is_empty() {
            map["auto_capability"] = native!(self.cc_capability);
            if self.cc_capability {
                if let Some(visible) = self.cc_show_specs { map["show_spec_limits"] = native!(visible); }
                map["normal_quantile_plot"] = native!(self.cc_probability);
                for (key, value) in [("lsl", &self.pc_lsl), ("target", &self.pc_target), ("usl", &self.pc_usl)] {
                    if !matches!(value.trim(), "" | ".") { map[key] = native!(value.clone()); }
                }
            }
        }
        if self.cc_oc_curve && matches!(self.cc_chart.as_str(), "auto" | "xbar_r" | "xbar_s" | "xbar" | "p" | "np" | "c" | "u") {
            map["oc_curve"] = native!(true);
        }
        map
    }
}
