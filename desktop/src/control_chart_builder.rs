use super::{BLUE, Column, LauncherOptions, RED, Reply, Snapshot, Tab, Workbench, disclosure_mark, paint_model_marker};
use crate::{i18n::t, native, payload::Value};
use crate::interactive_plot::{data_bounds, format_tick, nice_ticks, read_f64_vec};
use eframe::egui::{self, Align2, Color32, FontId, Rect, RichText, Sense, Stroke, Ui, pos2, vec2};
use std::{collections::BTreeMap, time::Instant};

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
    hide_line: bool,
    hide_points: bool,
}

impl Setup {
    fn roles(&self) -> BTreeMap<String, Vec<String>> {
        let horizontal = if self.horizontal.is_empty() { vec![] } else { vec![self.horizontal.clone()] };
        BTreeMap::from([("y".into(), self.responses.clone()), ("x".into(), horizontal), ("by".into(), self.by.clone())])
    }

    fn request(&self, operation: &str, generation: u64) -> Value {
        let mut options = self.options.control_options();
        if self.time && self.options.cc_chart == "auto" {
            options["chart"] = native!("imr");
        }
        native!({"op": operation, "platform": "ControlChart", "table_generation": generation,
            "roles": self.roles(), "options": options,
            "display": {"show_points": !self.hide_points, "connect_line": !self.hide_line}})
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
    preview: Preview,
    focus: bool,
    pub(super) hidden: bool,
    pub(super) minimized: bool,
    pub(super) minimize: Option<bool>,
    pub(super) opened: Instant,
}

impl Workbench {
    pub(super) fn recall_control_builder(&mut self) {
        let already_open = self.control_builder.is_some();
        self.open_control_builder(BTreeMap::new());
        if !already_open && let (Some(builder), Some(setup)) = (&mut self.control_builder, &self.last_control_setup) {
            builder.setup = setup.clone();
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
        self.control_builder = Some(Builder {
            setup: Setup {
                responses: roles.remove("y").unwrap_or_default(),
                horizontal: roles.remove("x").and_then(|mut names| names.pop()).unwrap_or_default(),
                by: roles.remove("by").unwrap_or_default(),
                ..Default::default()
            },
            undo: vec![], selected: String::new(), search: String::new(), warning: String::new(),
            preview: Preview::Dirty, focus: false, hidden: false, minimized: false, minimize: None,
            opened: Instant::now(),
        });
    }

    pub(super) fn control_builder_window(&mut self, ctx: &egui::Context) {
        if self.control_builder.as_ref().is_none_or(|builder| builder.hidden) { return; }
        ctx.show_viewport_immediate(
            egui::ViewportId::from_hash_of("control_chart_builder"),
            egui::ViewportBuilder::default()
                .with_icon(crate::icons::application_icon())
                .with_app_id("org.qingfeng.QingFeng")
                .with_title(title(&self.snapshot))
                .with_inner_size([1000.0, 710.0])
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
            ui.horizontal_wrapped(|ui| {
                disclosure_mark(ui);
                ui.heading(caption());
                ui.separator();
                if ui.button(t("Show Data Table", "显示数据表")).clicked() { self.activate_view(ctx, Tab::Data); }
                if ui.button(t("Data Filter", "数据过滤器")).clicked() { self.open_data_filter(); }
                ui.menu_button(t("Chart Options", "控制图选项"), |ui| {
                    ui.set_width(410.0);
                    builder.setup.options.control_fields(ui, &self.snapshot.columns);
                });
            });
            ui.separator();
            ui.horizontal(|ui| {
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
                builder.role(ui, Role::By, &by, 165.0, &self.snapshot);
                if !self.online() { ui.colored_label(RED, &self.error); }
                else if !builder.warning.is_empty() { ui.colored_label(RED, &builder.warning); }
            });
        });
        egui::SidePanel::left("control_builder_columns").default_width(258.0).width_range(210.0..=360.0)
            .show(ctx, |ui| builder.sidebar(ui, &self.snapshot));
        egui::CentralPanel::default().show(ctx, |ui| builder.canvas(ui, &self.snapshot));
        if undo {
            if let Some(previous) = builder.undo.pop() { builder.setup = previous; }
            builder.warning.clear();
        }
        if before != builder.setup {
            if before.responses != builder.setup.responses || before.horizontal != builder.setup.horizontal
                || before.time != builder.setup.time || before.by != builder.setup.by || before.options != builder.setup.options {
                builder.invalidate();
            }
            if !undo {
                if builder.undo.len() == 100 { builder.undo.remove(0); }
                builder.undo.push(before);
            }
            ctx.request_repaint();
        }
        let generation = self.snapshot.table_generation;
        if done && matches!(builder.preview, Preview::Ready { .. }) {
            let request = builder.setup.request("launch", generation);
            self.last_platform = Some("ControlChart".into());
            self.last_roles = builder.setup.roles();
            self.last_control_setup = Some(builder.setup);
            self.last_launch_request = Some(request.clone());
            self.submit(request);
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
    pub(super) fn invalidate(&mut self) {
        self.preview = Preview::Dirty;
    }

    pub(super) fn receive(&mut self, reply: Result<Reply, String>, generation: u64) {
        if !matches!(self.preview, Preview::Waiting) { return; }
        self.preview = match reply {
            Err(error) => Preview::Failed(error),
            Ok(reply) if !reply.ok => Preview::Failed(reply.error),
            Ok(reply) => {
                let data = reply.data.unwrap_or_default();
                let panels = data["panels"].as_array().map(Vec::as_slice).unwrap_or_default();
                if data["table_generation"].as_u64() != Some(generation) || panels.is_empty() {
                    Preview::Failed(t("No current chart data.", "没有可用的控制图数据。").into())
                } else {
                    Preview::Ready {
                        chart: data["chart"].as_str().unwrap_or_default().into(),
                        panels: panels.iter().map(Panel::new).collect(),
                    }
                }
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
        let response = ui.add_sized([button_width, 27.0], egui::Button::new(&label).truncate()).on_hover_text(&label);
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
        let height = (ui.available_height() * 0.53).max(105.0);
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
                        egui::CollapsingHeader::new(format!("{group} ({})", members.len()))
                            .id_salt((snapshot.table_generation, group, search.is_empty()))
                            .default_open(!search.is_empty() || members.len() <= 20)
                            .show(ui, |ui| {
                                for member in members { self.source_column(ui, member, snapshot); }
                            });
                    }
                }
            });
        });
        ui.horizontal(|ui| {
            let width = ui.available_width();
            self.setup.options.chart_selector(ui, width - 106.0);
            self.role(ui, Role::Add, "", 96.0, snapshot);
        });
        egui::ScrollArea::vertical().id_salt("point_controls").show(ui, |ui| {
            egui::CollapsingHeader::new(RichText::new(t("Points[1]", "点[1]")).strong()).default_open(true).show(ui, |ui| {
                let statistic = match &self.preview {
                    Preview::Ready { chart, .. } => match chart.as_str() {
                        "imr" | "im" => t("Individual", "单值"),
                        "xbar_r" | "xbar_s" | "xbar" => t("Mean", "均值"),
                        other => other,
                    },
                    _ => t("Auto", "自动"),
                };
                ui.label(format!("{}: {statistic}", t("Statistic", "统计量")));
                let mut line = !self.setup.hide_line;
                let mut points = !self.setup.hide_points;
                if ui.checkbox(&mut line, t("Show Connect Line", "显示连接线")).changed() && !line { points = true; }
                if ui.checkbox(&mut points, t("Show Points", "显示点")).changed() && !points { line = true; }
                self.setup.hide_line = !line;
                self.setup.hide_points = !points;
            });
            egui::CollapsingHeader::new(RichText::new(t("Limits[1]", "控制限[1]")).strong()).show(ui, |ui| {
                ui.horizontal(|ui| {
                    ui.label("K Sigma");
                    ui.add(egui::TextEdit::singleline(&mut self.setup.options.cc_k).desired_width(64.0));
                });
                ui.checkbox(&mut self.setup.options.cc_tests, t("Tests 1–8", "检验 1–8"));
            });
        });
    }
}

impl Builder {
    fn canvas(&mut self, ui: &mut Ui, snapshot: &Snapshot) {
        let heading = match &self.preview {
            Preview::Ready { chart, .. } => match chart.as_str() {
                "imr" => t("Individual & Moving Range chart of", "单值与移动极差图："),
                "xbar_r" => t("XBar & Range chart of", "均值与极差图："),
                "xbar_s" => t("XBar & Std Dev chart of", "均值与标准差图："),
                _ => t("Control Chart of", "控制图："),
            },
            _ => Role::Process.label(),
        };
        ui.horizontal(|ui| {
            let title = format!("{heading} {}", self.setup.responses.join(", "));
            ui.add_sized([ui.available_width() - 36.0, 28.0], egui::Label::new(RichText::new(&title).heading().strong()).truncate()).on_hover_text(title);
            if !self.setup.responses.is_empty() && ui.small_button("×").on_hover_text(t("Remove last Y", "移除最后一个 Y")).clicked() {
                self.setup.responses.pop();
            }
        });
        ui.horizontal(|ui| {
            ui.add_space(76.0);
            let phase = self.setup.options.cc_phase.clone();
            let width = ui.available_width();
            self.role(ui, Role::Phase, &phase, width, snapshot);
        });
        let height = (ui.available_height() - 39.0).max(140.0);
        let mut dropped = None;
        match &self.preview {
            Preview::Ready { panels, chart } => {
                let pair = matches!(chart.as_str(), "imr" | "xbar_r" | "xbar_s" | "presummarize");
                let row_height = height.max(if pair { 330.0 } else { 180.0 });
                let per_row = if pair { 2 } else { 1 };
                egui::ScrollArea::vertical().id_salt("control_panels").max_height(height).auto_shrink([false, false])
                    .show_rows(ui, row_height, panels.len().div_ceil(per_row), |ui, rows| {
                        for row in rows {
                            let (rect, response) = ui.allocate_exact_size(vec2(ui.available_width(), row_height), Sense::hover());
                            let first = row * per_row;
                            let group = &panels[first].group;
                            let mut area = rect;
                            if !group.is_empty() {
                                ui.painter().text(area.left_top(), Align2::LEFT_TOP, group, FontId::proportional(14.0), BLUE);
                                area.min.y += 21.0;
                            }
                            let split = area.top() + area.height() * 0.57;
                            if pair && first + 1 < panels.len() {
                                panels[first].paint(ui, area.with_max_y(split), &response, &self.setup, false);
                                panels[first + 1].paint(ui, area.with_min_y(split), &response, &self.setup, true);
                            } else {
                                panels[first].paint(ui, area, &response, &self.setup, true);
                            }
                            if response.dnd_hover_payload::<DragColumn>().is_some() { dropped = Some(response); }
                        }
                    });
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
                dropped = Some(response);
            }
        }
        if let Some(response) = dropped { self.drop_zone(ui, &response, Role::Process, snapshot); }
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
    group: String,
    ylabel: String,
    labels: Vec<String>,
    phases: Vec<String>,
    series: Vec<Vec<f64>>,
    references: Vec<(Vec<f64>, Color32)>,
    marked: Vec<bool>,
    bounds: (f64, f64),
}

impl Panel {
    fn new(panel: &Value) -> Self {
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
                references.push((read_f64_vec(&data[key]), color));
            }
            for key in ["lsl", "usl", "target"] {
                if let Some(limit) = options[key].as_f64() {
                    references.push((vec![limit], Color32::from_rgb(210, 130, 30)));
                }
            }
        }
        let extra: Vec<f64> = references.iter().flat_map(|(values, _)| values.iter())
            .chain(series.iter().skip(1).flatten()).copied().collect();
        let bounds = data_bounds(&series[0], &extra);
        let count = series[0].len();
        let mut marked: Vec<bool> = (0..count).map(|index| {
            data["row_markers"][index] == 3 || data["row_colors"][index] == 2
        }).collect();
        for violation in data["violations"].as_array().into_iter().flatten() {
            if let Some(index) = violation.as_u64().and_then(|number| number.checked_sub(1)) {
                if let Some(point) = marked.get_mut(index as usize) { *point = true; }
            }
        }
        let strings = |key: &str| (0..count).map(|index| data[key][index].as_str().unwrap_or_default().to_owned()).collect();
        Self {
            group: panel["group"].as_str().unwrap_or_default().into(),
            ylabel: options["ylabel"].as_str().unwrap_or_default().into(),
            labels: strings("labels"), phases: strings("phase"), series, references, marked, bounds,
        }
    }

    fn paint(&self, ui: &Ui, rect: Rect, response: &egui::Response, setup: &Setup, ticks: bool) {
        let count = self.labels.len();
        if count == 0 || rect.width() < 130.0 || rect.height() < 60.0 { return; }
        let painter = ui.painter().with_clip_rect(rect);
        let gap = if self.phases[0].is_empty() { 4.0 } else { 20.0 };
        let plot = Rect::from_min_max(rect.min + vec2(79.0, gap), rect.max - vec2(14.0, if ticks { 24.0 } else { 2.0 }));
        let ink = Color32::from_gray(44);
        painter.rect_filled(plot, 0, Color32::WHITE);
        painter.rect_stroke(plot, 0, (1.0, Color32::LIGHT_GRAY), egui::StrokeKind::Inside);
        let (minimum, maximum) = self.bounds;
        let scale = plot.width() / count as f32;
        let sample_x = |index: usize| plot.left() + scale * (index as f32 + 0.5);
        let value_y = |value: f64| plot.bottom() - plot.height() * ((value - minimum) / (maximum - minimum)) as f32;
        let font = FontId::proportional(12.0);
        let label = painter.layout(self.ylabel.clone(), FontId::proportional(14.0), ink, plot.height());
        let origin = pos2(rect.left() + 16.0, plot.center().y) - label.size() * 0.5;
        painter.add(egui::epaint::TextShape::new(origin, label, ink)
            .with_angle_and_anchor(-std::f32::consts::FRAC_PI_2, Align2::CENTER_CENTER));
        for value in nice_ticks(minimum, maximum, (plot.height() / 44.0) as usize) {
            let level = value_y(value);
            painter.hline(plot.x_range(), level, (0.5, Color32::from_gray(233)));
            painter.text(pos2(plot.left() - 5.0, level), Align2::RIGHT_CENTER, format_tick(value), font.clone(), ink);
        }
        if ticks {
            let stride = count.div_ceil((plot.width() / 66.0).max(1.0) as usize);
            for index in (0..count).step_by(stride) {
                let name = &self.labels[index];
                let short = if name.chars().count() > 9 { format!("{}…", name.chars().take(8).collect::<String>()) } else { name.clone() };
                painter.text(pos2(sample_x(index), plot.bottom() + 4.0), Align2::CENTER_TOP, short, font.clone(), ink);
            }
        }
        for (index, phase) in self.phases.iter().enumerate() {
            if phase.is_empty() || index > 0 && self.phases[index - 1] == *phase { continue; }
            let boundary = sample_x(index) - scale * 0.5;
            painter.vline(boundary, plot.y_range(), (1.0, Color32::GRAY));
            painter.text(pos2(boundary + 3.0, rect.top()), Align2::LEFT_TOP, phase, font.clone(), BLUE);
        }
        let lines = painter.with_clip_rect(plot);
        let trace = |values: &[f64], stroke: Stroke| {
            let mut path = Vec::with_capacity(values.len());
            for (index, &value) in values.iter().enumerate() {
                if !value.is_finite() || index > 0 && self.phases.get(index) != self.phases.get(index - 1) {
                    if path.len() > 1 { lines.add(egui::Shape::line(std::mem::take(&mut path), stroke)); }
                    path.clear();
                }
                if value.is_finite() { path.push(pos2(sample_x(index), value_y(value))); }
            }
            if path.len() > 1 { lines.add(egui::Shape::line(path, stroke)); }
        };
        for (values, color) in &self.references {
            let stroke = Stroke::new(1.6_f32, *color);
            if values.len() == 1 && values[0].is_finite() {
                lines.hline(plot.x_range(), value_y(values[0]), stroke);
            } else {
                trace(values, stroke);
            }
        }
        for (number, values) in self.series.iter().enumerate() {
            let color = if number == 0 { GREEN } else { BLUE };
            if !setup.hide_line { trace(values, Stroke::new(1.1_f32, if number == 0 { Color32::GRAY } else { BLUE })); }
            if setup.hide_points { continue; }
            for (index, &value) in values.iter().enumerate() {
                if !value.is_finite() { continue; }
                let point = pos2(sample_x(index), value_y(value));
                if self.marked.get(index) == Some(&true) {
                    lines.add(egui::Shape::convex_polygon(vec![point + vec2(0.0, -4.0), point + vec2(-4.0, 3.0),
                        point + vec2(4.0, 3.0)], Color32::WHITE, (1.2, LIMIT)));
                } else {
                    lines.circle(point, 3.0, Color32::WHITE, (1.1, color));
                }
            }
        }
        if let Some(pointer) = response.hover_pos().filter(|point| plot.contains(*point)) {
            let index = (((pointer.x - plot.left()) / scale) as usize).min(count - 1);
            lines.vline(sample_x(index), plot.y_range(), (1.0, Color32::from_gray(170)));
            let values = self.series.iter().filter_map(|series| series.get(index)).map(|value| format_tick(*value)).collect::<Vec<_>>();
            response.clone().on_hover_text_at_pointer(format!("{} · {}: {}", self.labels[index], self.ylabel, values.join(" / ")));
        }
    }
}

impl LauncherOptions {
    fn chart_selector(&mut self, ui: &mut Ui, width: f32) {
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
        egui::ComboBox::from_id_salt("cc_chart_preset").width(width).truncate()
            .selected_text(chart_label(&self.cc_chart))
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

    pub(super) fn control_fields(&mut self, ui: &mut Ui, columns: &[Column]) {
        egui::Grid::new("cc_launcher_opts").num_columns(2).spacing([8.0, 4.0]).show(ui, |ui| {
            ui.label(t("Chart Type:", "图型:"));
            self.chart_selector(ui, 210.0);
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
                    for column in columns {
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
                        ui.checkbox(&mut self.cc_median_mr, t("Median MR", "中位数极差"));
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
                    ui.checkbox(&mut self.cc_show_specs, t("Show spec limits", "显示规格线"));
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
            _ => {}
        }
        if self.cc_tests && self.cc_chart != "cusum" { map["tests"] = native!(true); }
        if matches!(self.cc_chart.as_str(), "auto" | "imr" | "im") && self.cc_phase.is_empty() {
            map["auto_capability"] = native!(self.cc_capability);
            if self.cc_capability {
                map["show_spec_limits"] = native!(self.cc_show_specs);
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
