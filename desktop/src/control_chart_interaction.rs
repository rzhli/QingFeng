use super::{BLUE, Display, LauncherOptions, Panel, Setup, Snapshot, t};
use crate::{native, payload::Value};
use eframe::egui::{self, Align2, Color32, FontId, Pos2, Rect, Response, Sense, Ui, Vec2, vec2};
use std::collections::BTreeMap;

#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) struct Axis {
    start: f64,
    span: f64,
}

impl Default for Axis {
    fn default() -> Self { Self { start: 0.0, span: 1.0 } }
}

impl Axis {
    pub(super) fn bounds(self, (low, high): (f64, f64)) -> (f64, f64) {
        let left = low + self.start * (high - low);
        (left, left + self.span * (high - low))
    }

    pub(super) fn index(self, fraction: f32, count: usize) -> Option<usize> {
        let sample = (self.start + fraction as f64 * self.span) * count as f64;
        (sample >= 0.0 && sample < count as f64).then_some(sample as usize)
    }

    fn set(&mut self, start: f64, span: f64) {
        self.span = span.clamp(0.0001, 4.0);
        let overlap = self.span.min(1.0) * 0.1;
        self.start = start.clamp(overlap - self.span, 1.0 - overlap);
    }

    fn zoom(&mut self, anchor: f32, factor: f32) {
        let span = (self.span / factor as f64).clamp(0.0001, 4.0);
        self.set(self.start + anchor as f64 * (self.span - span), span);
    }

    fn pan(&mut self, fraction: f32) {
        self.set(self.start + fraction as f64 * self.span, self.span);
    }

    fn crop(&mut self, left: f32, size: f32) {
        self.set(self.start + left as f64 * self.span, size as f64 * self.span);
    }
}

#[derive(Clone, Copy)]
pub(super) struct PanelView {
    pub(super) horizontal: Axis,
    pub(super) vertical: Axis,
    pub(super) selected: Option<usize>,
}

#[derive(Default, Clone, Copy)]
struct PairView {
    horizontal: Axis,
    vertical: [Axis; 2],
    selected: Option<usize>,
    box_start: Option<(usize, Pos2)>,
}

impl PairView {
    fn zoom(&mut self, factor: f32) {
        self.horizontal.zoom(0.5, factor);
        for axis in &mut self.vertical { axis.zoom(0.5, factor); }
    }

    fn interact(&mut self, ui: &Ui, response: &Response, plot: Rect, index: usize, count: usize, zoom_box: bool) -> Option<Rect> {
        if !plot.is_positive() || count == 0 { return None; }
        if response.double_clicked() {
            *self = Self::default();
            return None;
        }
        let fraction = |point: Pos2| vec2((point.x - plot.left()) / plot.width(), (plot.bottom() - point.y) / plot.height());
        if let Some(pointer) = response.hover_pos() && !response.context_menu_opened() {
            let position = fraction(pointer);
            let factor = ui.input_mut(|input| {
                let wheel = std::mem::take(&mut input.smooth_scroll_delta.y);
                (input.zoom_delta() * (wheel * 0.006).exp()).clamp(0.5, 2.0)
            });
            if factor != 1.0 {
                if pointer.x >= plot.left() { self.horizontal.zoom(position.x.clamp(0.0, 1.0), factor); }
                if pointer.y <= plot.bottom() { self.vertical[index].zoom(position.y.clamp(0.0, 1.0), factor); }
            }
            if response.clicked() && plot.contains(pointer) {
                let selected = self.horizontal.index(position.x, count);
                self.selected = if selected == self.selected { None } else { selected };
            }
        }
        if response.drag_started() {
            self.box_start = ui.input(|input| input.pointer.press_origin()
                .filter(|point| plot.contains(*point) && (zoom_box || input.modifiers.shift))
                .map(|point| (index, point)));
        }
        if let Some((owner, origin)) = self.box_start && owner == index {
            let area = response.interact_pointer_pos().map(|point| Rect::from_two_pos(origin, point).intersect(plot));
            if response.drag_stopped() || !ui.input(|input| input.pointer.primary_down()) {
                self.box_start = None;
                if let Some(area) = area && area.width() >= 6.0 && area.height() >= 6.0 {
                    let corner = fraction(area.left_bottom());
                    self.horizontal.crop(corner.x, area.width() / plot.width());
                    self.vertical[index].crop(corner.y, area.height() / plot.height());
                }
            } else { return area; }
        } else if response.dragged_by(egui::PointerButton::Primary) {
            let delta = response.drag_delta();
            let origin = ui.input(|input| input.pointer.press_origin()).unwrap_or(plot.center());
            let position = fraction(origin);
            if origin.x < plot.left() {
                let anchor = if position.y > 0.5 { 0.0 } else { 1.0 };
                self.vertical[index].zoom(anchor, ((2.0 * anchor - 1.0) * delta.y / plot.height()).exp());
            } else if origin.y > plot.bottom() {
                let anchor = if position.x > 0.5 { 0.0 } else { 1.0 };
                self.horizontal.zoom(anchor, ((1.0 - 2.0 * anchor) * delta.x / plot.width()).exp());
            } else {
                self.horizontal.pan(-delta.x / plot.width());
                self.vertical[index].pan(delta.y / plot.height());
            }
        }
        None
    }
}

struct Capture(Rect, f32);

#[derive(Default)]
pub(super) struct GraphTools {
    views: BTreeMap<usize, PairView>,
    zoom_box: bool,
    search: String,
    subgroup: String,
    reference: String,
    capture: Option<Rect>,
    pub(super) size: Option<Vec2>,
    pub(super) undo: bool,
    pub(super) selection: Option<Value>,
}

impl GraphTools {
    pub(super) fn reset_axes(&mut self) { self.views.clear(); }

    pub(super) fn toolbar(&mut self, ui: &mut Ui) {
        ui.toggle_value(&mut self.zoom_box, t("Box Zoom", "框选缩放"))
            .on_hover_text(t("Drag to zoom. Shift+drag also works in pan mode.", "拖动框选放大；平移模式也可按住 Shift 拖动。"));
        for (label, factor) in [("−", 0.8_f32), ("+", 1.25_f32)] {
            if ui.small_button(label).clicked() {
                for view in self.views.values_mut() { view.zoom(factor); }
            }
        }
        if ui.button(t("Fit Graph", "适合窗口")).clicked() {
            self.reset_axes();
            self.size = None;
        }
    }

    pub(super) fn clipboard(&mut self, ui: &Ui) {
        if let Some(rect) = self.capture.take() {
            let info = egui::UserData::new(Capture(rect, ui.ctx().pixels_per_point()));
            ui.ctx().send_viewport_cmd(egui::ViewportCommand::Screenshot(info));
        }
        let image = ui.input(|input| input.events.iter().find_map(|event| {
            let egui::Event::Screenshot { user_data, image, .. } = event else { return None; };
            let Capture(rect, scale) = user_data.data.as_ref()?.downcast_ref::<Capture>()?;
            let pixels = Rect::from_min_max(rect.min * *scale, rect.max * *scale);
            let region = pixels.intersect(Rect::from_min_size(Pos2::ZERO, vec2(image.width() as f32, image.height() as f32)));
            (region.width() >= 1.0 && region.height() >= 1.0).then(|| image.region(&region, None))
        }));
        if let Some(image) = image { ui.ctx().copy_image(image); }
    }

    pub(super) fn draw(&mut self, ui: &mut Ui, area: Rect, first: usize, panels: &[Panel], chart: &str,
        setup: &mut Setup, response_index: usize, snapshot: &Snapshot, properties: &mut bool, can_undo: bool, finished: bool) {
        let mut charts = area;
        if !panels[0].group.is_empty() {
            ui.painter().text(area.left_top(), Align2::LEFT_TOP, &panels[0].group, FontId::proportional(14.0), BLUE);
            charts.min.y += 21.0;
        }
        let split = charts.top() + charts.height() * 0.64;
        let mut view = self.views.get(&first).copied().unwrap_or_default();
        let mut responses = Vec::with_capacity(panels.len());
        let mut selection = None;
        for (index, panel) in panels.iter().enumerate() {
            let ticks = index + 1 == panels.len();
            let rect = if !ticks { charts.with_max_y(split) } else if index > 0 { charts.with_min_y(split) } else { charts };
            let plot = panel.plot_rect(rect, ticks);
            let response = ui.interact(rect, ui.id().with(("control_panel", first, index)), Sense::click_and_drag());
            let cursor = if response.hover_pos().is_some_and(|point| point.x < plot.left()) { egui::CursorIcon::ResizeVertical }
                else if response.hover_pos().is_some_and(|point| point.y > plot.bottom()) { egui::CursorIcon::ResizeHorizontal }
                else if self.zoom_box || ui.input(|input| input.modifiers.shift) { egui::CursorIcon::Crosshair }
                else if response.dragged() { egui::CursorIcon::Grabbing } else { egui::CursorIcon::Grab };
            let response = response.on_hover_and_drag_cursor(cursor);
            if let Some(rect) = view.interact(ui, &response, plot, index, panel.labels.len(), self.zoom_box) {
                selection = Some(rect);
            }
            if response.secondary_clicked() {
                if let Some(point) = response.interact_pointer_pos().filter(|point| plot.contains(*point)) {
                    view.selected = view.horizontal.index((point.x - plot.left()) / plot.width(), panel.labels.len());
                }
                self.search.clear();
                self.subgroup.clone_from(&setup.options.cc_sample_size);
                self.reference = setup.display[index].extra_limit.map(|limit| limit.to_string()).unwrap_or_default();
            }
            if response.secondary_clicked() || response.context_menu_opened() {
                let capture = area.intersect(ui.clip_rect());
                let behavior = egui::PopupCloseBehavior::CloseOnClickOutside;
                let config = egui::containers::menu::MenuConfig::new().close_behavior(behavior);
                let _ = egui::Popup::context_menu(&response).close_behavior(behavior)
                    .info(egui::UiStackInfo::new(egui::UiKind::Menu)
                        .with_tag_value(egui::containers::menu::MenuConfig::MENU_CONFIG_TAG, config))
                    .show(|ui| self.menu(ui, panel, chart, index, setup, response_index, snapshot,
                        properties, can_undo, &mut view, capture, finished));
            }
            responses.push(response);
        }
        self.views.insert(first, view);
        for (index, (panel, response)) in panels.iter().zip(&responses).enumerate() {
            panel.paint(ui, response, &setup.display[index], index + 1 == panels.len(), PanelView {
                horizontal: view.horizontal, vertical: view.vertical[index], selected: view.selected,
            });
        }
        if let Some(rect) = selection {
            ui.painter().rect_filled(rect, 0, BLUE.gamma_multiply(0.12));
            ui.painter().rect_stroke(rect, 0, (1.0_f32, BLUE), egui::StrokeKind::Inside);
        }
        let handle = Rect::from_min_max(area.max - Vec2::splat(15.0), area.max);
        let resize = ui.interact(handle, ui.id().with("control_resize"), Sense::drag())
            .on_hover_and_drag_cursor(egui::CursorIcon::ResizeNwSe);
        if resize.dragged() {
            self.size = Some((area.size() + resize.drag_delta()).clamp(vec2(260.0, 210.0), vec2(3600.0, 2400.0)));
            ui.ctx().request_repaint();
        }
        for step in [4.0_f32, 8.0, 12.0] {
            ui.painter().line_segment([area.max - vec2(step, 1.0), area.max - vec2(1.0, step)], (1.0_f32, Color32::GRAY));
        }
    }

    fn menu(&mut self, ui: &mut Ui, panel: &Panel, chart: &str, index: usize, setup: &mut Setup,
        response_index: usize, snapshot: &Snapshot, properties: &mut bool, can_undo: bool, view: &mut PairView, area: Rect, finished: bool) {
        ui.set_min_width(188.0);
        ui.add(egui::TextEdit::singleline(&mut self.search).hint_text(t("Search", "搜索")).desired_width(185.0));
        let query = self.search.trim().to_lowercase();
        let matches = |labels: &str| query.is_empty() || labels.to_lowercase().contains(&query);
        let options = &mut setup.options;
        let display = &mut setup.display[index];
        let individual = matches!(chart, "imr" | "im" | "mr");
        if matches("Points Show Connect Line Show Points 点 连接线 显示点") {
            ui.menu_button(t("Points", "点"), |ui| {
                display.points(ui);
                ui.checkbox(&mut display.show_values, t("Label Values", "标注数值"));
            });
        }
        if chart != "cusum" && matches("Limits Sigma Moving Range Median Levey Jennings Zones Shade Zones Spec Limits Set Control Limits Add Limits Show Upper Lower Center Line 控制限 规格限 移动极差 中位数 分区 着色 上限 下限 中心线") {
            ui.menu_button(t("Limits", "控制限"), |ui| {
                if individual { ui.menu_button("Sigma", |ui| options.sigma_choices(ui)); }
                if chart != "run" {
                    ui.checkbox(&mut display.zones, t("Zones", "分区"));
                    ui.checkbox(&mut display.shade_zones, t("Shade Zones", "分区着色"));
                    if index == 0 && matches!(chart, "imr" | "im") && options.cc_phase.is_empty() && options.cc_capability {
                        options.spec_lines_checkbox(ui, snapshot, &setup.responses, t("Spec Limits", "规格限"));
                    }
                    ui.menu_button(t("Set Control Limits", "设置控制限"), |ui| options.limit_editor(ui, chart));
                    ui.menu_button(t("Add Limits", "添加控制限"), |ui| {
                        ui.label(t("Additional reference line", "附加参考线"));
                        ui.add(egui::TextEdit::singleline(&mut self.reference).desired_width(120.0));
                        let limit = self.reference.trim().parse::<f64>().ok().filter(|value| value.is_finite());
                        if ui.add_enabled(limit.is_some(), egui::Button::new(t("Apply", "应用"))).clicked() {
                            display.extra_limit = limit;
                            ui.close();
                        }
                        if display.extra_limit.is_some() && ui.button(t("Remove Line", "移除参考线")).clicked() {
                            display.extra_limit = None;
                            ui.close();
                        }
                    });
                }
                display.lines(ui);
            });
        }
        if matches("Add Dispersion Chart 添加离散图 极差 标准差") && matches!(chart, "im" | "imr" | "xbar" | "xbar_r" | "xbar_s") {
            ui.menu_button(t("Add Dispersion Chart", "添加离散图"), |ui| {
                let moving = [("imr", t("Moving Range", "移动极差"))];
                let grouped = [("xbar_r", t("Range", "极差")), ("xbar_s", t("Std Dev", "标准差"))];
                let choices: &[(&str, &str)] = if individual { &moving } else { &grouped };
                for &(kind, label) in choices {
                    if ui.selectable_label(chart == kind, label).clicked() {
                        if chart != kind { options.cc_chart = kind.to_owned(); }
                        ui.close();
                    }
                }
            });
        }
        if matches("Set Subgroup Size 设置子组大小 样本大小") && !matches!(chart, "c" | "presummarize") {
            ui.menu_button(t("Set Subgroup Size", "设置子组大小"), |ui| {
                let attribute = matches!(chart, "p" | "np" | "u");
                if !attribute && !setup.horizontal.is_empty() {
                    ui.label(format!("{}: {}", t("Subgroup column", "子组列"), setup.horizontal));
                    ui.weak(t("Applying a fixed size replaces this column.", "应用固定大小会替换子组列。"));
                }
                ui.add(egui::TextEdit::singleline(&mut self.subgroup).desired_width(105.0).hint_text("1"));
                let size = self.subgroup.trim().parse::<u32>().ok().filter(|size| *size > 0);
                if ui.add_enabled(size.is_some(), egui::Button::new(t("Apply", "应用"))).clicked() && let Some(size) = size {
                    options.cc_sample_size = size.to_string();
                    if !attribute {
                        setup.horizontal.clear();
                        setup.time = false;
                        if individual || matches!(chart, "xbar" | "xbar_r" | "xbar_s" | "r" | "s") {
                            options.cc_chart = match (size, chart) {
                                (1, "r" | "s" | "mr") => "mr", (1, "im" | "xbar") => "im", (1, _) => "imr",
                                (_, "im" | "xbar") => "xbar", (_, "mr" | "r") => "r", (_, "s" | "xbar_s") => chart,
                                _ => "xbar_r",
                            }.to_owned();
                        }
                    }
                    ui.close();
                }
            });
        }
        if !matches!(chart, "cusum" | "run") && matches("Warnings Tests 警告 检验") {
            ui.menu_button(t("Warnings", "警告"), |ui| {
                ui.checkbox(&mut options.cc_tests, t("Tests 1–8", "检验 1–8"));
            });
        }
        if matches("Remove Graph 移除图形") && ui.button(t("Remove Graph", "移除图形")).clicked() {
            if response_index < setup.responses.len() { setup.responses.remove(response_index); }
            ui.close();
        }
        if matches!(chart, "imr" | "xbar_r" | "xbar_s") && matches("Remove Location Chart Remove Dispersion Chart 移除位置图 移除离散图") {
            let label = if index == 0 { t("Remove Location Chart", "移除位置图") } else { t("Remove Dispersion Chart", "移除离散图") };
            if ui.button(label).clicked() {
                options.cc_chart = match (chart, index) {
                    ("imr", 0) => "mr", ("imr", _) => "im", ("xbar_s", 0) => "s", (_, 0) => "r", _ => "xbar",
                }.to_owned();
                if index == 0 { setup.display.swap(0, 1); }
                ui.close();
            }
        }
        let display = &mut setup.display[index];
        if query.is_empty() { ui.separator(); }
        if matches("Row Legend 行图例") { ui.checkbox(&mut display.legend, t("Row Legend...", "行图例…")); }
        if matches("Rows Select Marked Clear Copy 行 选择 标记 复制") {
            ui.menu_button(t("Rows", "行"), |ui| {
                let count = panel.labels.len();
                let start = view.selected.map_or(0, |selected| selected + 1);
                let next = (start..count).chain(0..start.min(count)).find(|&sample| panel.marked[sample]);
                if ui.add_enabled(next.is_some(), egui::Button::new(t("Next Marked Point", "下一个标记点"))).clicked() {
                    view.selected = next;
                    view.horizontal = Axis::default();
                    view.vertical = [Axis::default(); 2];
                    ui.close();
                }
                if let Some(sample) = view.selected.filter(|sample| *sample < count) {
                    if finished && index == 0 && matches!(chart, "im" | "imr") && setup.by.is_empty() && options.cc_phase.is_empty()
                        && let Some(name) = setup.responses.get(response_index)
                        && ui.button(t("Select in Data Table", "在数据表中选择")).clicked() {
                        self.selection = Some(native!({"op":"select_row_range", "table_generation":snapshot.table_generation,
                            "control_response":name, "control_sample":sample + 1, "mode":"replace"}));
                        ui.close();
                    }
                    if ui.button(t("Copy Selected Sample", "复制选中的样本")).clicked() {
                        ui.ctx().copy_text(panel.sample_text(sample));
                        ui.close();
                    }
                    if ui.button(t("Clear Selection", "取消选择")).clicked() { view.selected = None; ui.close(); }
                }
            });
        }
        if matches("Graph Zoom Fit Pan Reset Grid 图形 缩放 重置 平移 网格") {
            ui.menu_button(t("Graph", "图形"), |ui| {
                ui.checkbox(&mut self.zoom_box, t("Box Zoom", "框选缩放"));
                for (label, factor) in [(t("Zoom In", "放大"), 1.25_f32), (t("Zoom Out", "缩小"), 0.8_f32)] {
                    if ui.button(label).clicked() { view.zoom(factor); ui.close(); }
                }
                if ui.button(t("Reset Axes", "重置坐标轴")).clicked() { *view = PairView::default(); ui.close(); }
                if ui.button(t("Fit Graph", "适合窗口")).clicked() { self.size = None; *view = PairView::default(); ui.close(); }
                visible_checkbox(ui, &mut display.hide_grid, t("Grid Lines", "网格线"));
            });
        }
        if matches("Hover Label 悬停 标签") {
            ui.menu_button(t("Hover Label", "悬停标签"), |ui| {
                visible_checkbox(ui, &mut display.hide_hover, t("Show Hover Label", "显示悬停标签"));
                ui.checkbox(&mut display.show_values, t("Label Values", "标注数值"));
            });
        }
        if matches("Customize Marker Size 自定义 大小") {
            ui.menu_button(t("Customize...", "自定义…"), |ui| {
                let mut size = display.point_size.unwrap_or(3.0);
                if ui.add(egui::Slider::new(&mut size, 1.0..=8.0).text(t("Point Size", "点大小"))).changed() {
                    display.point_size = Some(size);
                }
                if ui.button(t("Reset Appearance", "恢复外观")).clicked() { *display = Display::default(); ui.close(); }
            });
        }
        if matches("Show Properties 显示属性") { ui.checkbox(properties, t("Show Properties", "显示属性")); }
        if matches("Edit Undo Copy Data 编辑 撤销 复制数据") {
            ui.menu_button(t("Edit", "编辑"), |ui| {
                if ui.add_enabled(can_undo, egui::Button::new(t("Undo", "撤销"))).clicked() { self.undo = true; ui.close(); }
                if ui.button(t("Copy Plotted Values", "复制绘图值")).clicked() {
                    let rows = (0..panel.labels.len()).map(|sample| panel.sample_text(sample)).collect::<Vec<_>>();
                    ui.ctx().copy_text(rows.join("\n"));
                    ui.close();
                }
            });
        }
        if query.is_empty() { ui.separator(); }
        if matches("Copy Graph 复制图形") && ui.button(t("Copy Graph", "复制图形")).clicked() {
            self.capture = Some(area);
            ui.close();
            ui.ctx().request_repaint();
        }
    }
}

impl Panel {
    fn sample_text(&self, sample: usize) -> String {
        let mut row = self.labels[sample].clone();
        for series in &self.series {
            row.push('\t');
            if let Some(value) = series.get(sample).filter(|value| value.is_finite()) { row.push_str(&value.to_string()); }
        }
        row
    }
}

fn visible_checkbox(ui: &mut Ui, hidden: &mut bool, label: &str) {
    let mut visible = !*hidden;
    if ui.checkbox(&mut visible, label).changed() { *hidden = !visible; }
}

impl Display {
    pub(super) fn points(&mut self, ui: &mut Ui) {
        visible_checkbox(ui, &mut self.hide_line, t("Show Connect Line", "显示连接线"));
        if self.hide_line { self.hide_points = false; }
        visible_checkbox(ui, &mut self.hide_points, t("Show Points", "显示点"));
        if self.hide_points { self.hide_line = false; }
    }

    pub(super) fn lines(&mut self, ui: &mut Ui) {
        visible_checkbox(ui, &mut self.hide_upper, t("Show Upper Limit", "显示控制上限"));
        visible_checkbox(ui, &mut self.hide_lower, t("Show Lower Limit", "显示控制下限"));
        visible_checkbox(ui, &mut self.hide_center, t("Show Center Line", "显示中心线"));
    }
}

impl LauncherOptions {
    pub(super) fn limit_editor(&mut self, ui: &mut Ui, chart: &str) {
        let id = ui.id().with(("control_limits", chart, &self.cc_k, &self.cc_sigma));
        let (mut multiplier, mut sigma) = ui.data_mut(|data| data.remove_temp::<(String, String)>(id))
            .unwrap_or_else(|| (self.cc_k.clone(), self.cc_sigma.clone()));
        let allow_sigma = matches!(chart, "imr" | "im" | "mr" | "auto" | "xbar" | "xbar_s" | "xbar_r" | "r" | "s" | "uwma" | "ewma");
        ui.horizontal(|ui| {
            ui.label("K Sigma");
            ui.add(egui::TextEdit::singleline(&mut multiplier).desired_width(76.0));
        });
        if allow_sigma {
            ui.horizontal(|ui| {
                ui.label("Sigma");
                ui.add(egui::TextEdit::singleline(&mut sigma).desired_width(76.0).hint_text(t("Estimate", "估计")));
            });
        }
        let positive = |text: &str| text.trim().parse::<f64>().is_ok_and(|value| value.is_finite() && value > 0.0);
        let valid = positive(&multiplier) && (!allow_sigma || sigma.trim().is_empty() || positive(&sigma));
        if ui.add_enabled(valid, egui::Button::new(t("Apply", "应用"))).clicked() {
            self.cc_k = multiplier.trim().to_owned();
            if allow_sigma { self.cc_sigma = sigma.trim().to_owned(); }
            ui.close();
        } else if ui.button(t("Cancel", "取消")).clicked() {
            ui.close();
        } else {
            ui.data_mut(|data| data.insert_temp(id, (multiplier, sigma)));
        }
    }

    pub(super) fn sigma_method(&self) -> &'static str {
        if !self.cc_sigma.trim().is_empty() { t("Specified", "指定值") }
        else if self.cc_overall_sigma { "Levey Jennings" }
        else if self.cc_median_mr { t("Median Moving Range", "移动极差中位数") }
        else { t("Moving Range", "移动极差") }
    }

    pub(super) fn sigma_choices(&mut self, ui: &mut Ui) {
        for (method, label) in [t("Moving Range", "移动极差"), t("Median Moving Range", "移动极差中位数"), "Levey Jennings"].into_iter().enumerate() {
            if ui.selectable_label(self.sigma_method() == label, label).clicked() {
                self.cc_sigma.clear();
                self.cc_median_mr = method == 1;
                self.cc_overall_sigma = method == 2;
                ui.close();
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn constant_limits_apply_to_every_sample_without_flattening_phase_changes() {
        let constant = Panel::compact_limits(vec![4.0; 90]);
        assert_eq!(constant.len(), 1);
        assert_eq!(Panel::limit_at(&constant, 89), Some(4.0));
        let phased = Panel::compact_limits(vec![4.0, 4.0, 5.0, 5.0]);
        assert_eq!(Panel::limit_at(&phased, 1), Some(4.0));
        assert_eq!(Panel::limit_at(&phased, 2), Some(5.0));
        assert_eq!(Panel::limit_at(&[], 0), None);
    }

    #[test]
    fn axis_preserves_pointer_anchor_and_clips_selection_after_panning() {
        let mut axis = Axis::default();
        axis.zoom(0.25, 2.0);
        assert_eq!(axis.bounds((0.0, 80.0)), (10.0, 50.0));
        assert_eq!(axis.index(0.25, 80), Some(20));
        axis.pan(-0.5);
        assert_eq!(axis.index(0.0, 80), None);
        axis.crop(0.25, 0.5);
        assert_eq!(axis.bounds((0.0, 80.0)), (0.0, 20.0));
        axis.pan(100.0);
        assert_eq!(axis.index(1.0, 80), None);
        assert!(axis.index(0.0, 80).is_some());
    }
}
