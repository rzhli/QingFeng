//! Home window list, including live script documents and native focus order.
use crate::{
    i18n::t,
    icons::{self, Icon},
};
use eframe::egui::{self, Color32, Ui};
use serde::{Deserialize, Serialize};
use std::time::Instant;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub stacked: bool,
    /// Share of the Home window given to Recent Files.
    pub split: f32,
}

impl Default for Settings {
    fn default() -> Self {
        Self { stacked: false, split: 0.5 }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Target {
    Data,
    DataFilter,
    ControlBuilder,
    Report,
    Design,
    EasyDoe,
    Augment,
    Screening,
    ScreeningFit,
    Log,
    Script(u64),
}

pub struct Entry {
    pub target: Target,
    pub title: String,
    pub icon: Icon,
    #[allow(dead_code)]
    pub used: Option<Instant>,
    /// When the window was created; `None` sorts as oldest.
    pub opened: Option<Instant>,
    /// The window this one belongs to (a report under its data table).
    pub parent: Option<Target>,
    pub hidden: bool,
    pub minimized: bool,
}

/// The Log leads; the other windows follow newest first, each followed by the
/// windows that belong to it. The Recent Files sort setting does not apply here.
pub fn sort(entries: &mut Vec<Entry>) {
    entries.sort_by(|a, b| {
        (a.target != Target::Log)
            .cmp(&(b.target != Target::Log))
            .then_with(|| b.opened.cmp(&a.opened))
            .then_with(|| a.title.to_lowercase().cmp(&b.title.to_lowercase()))
    });
    let present: Vec<Target> = entries.iter().map(|e| e.target).collect();
    for entry in entries.iter_mut() {
        if entry.parent.is_some_and(|p| !present.contains(&p)) {
            entry.parent = None;
        }
    }
    let (children, mut ordered): (Vec<Entry>, Vec<Entry>) =
        std::mem::take(entries).into_iter().partition(|e| e.parent.is_some());
    for child in children.into_iter().rev() {
        let at = ordered.iter().position(|e| Some(e.target) == child.parent).unwrap();
        ordered.insert(at + 1, child);
    }
    *entries = ordered;
}

pub const DATA: u32 = 1;
pub const REPORT: u32 = 2;
pub const SCRIPT: u32 = 4;
pub const DOE: u32 = 8;
pub const ALL: u32 = DATA | REPORT | SCRIPT | DOE;

impl Target {
    pub fn kind(self) -> u32 {
        match self {
            Target::Data => DATA,
            Target::DataFilter | Target::ControlBuilder | Target::Report | Target::ScreeningFit => REPORT,
            Target::Log | Target::Script(_) => SCRIPT,
            Target::Design | Target::EasyDoe | Target::Augment | Target::Screening => DOE,
        }
    }
}

pub enum Action {
    View(Vec<Target>),
    Close(Vec<Target>),
    Minimize(Vec<Target>),
    Restore(Vec<Target>),
    Hide(Vec<Target>),
    Unhide(Vec<Target>),
}

/// Selection and window-kind filter of the Home window list. A click selects,
/// a double-click brings the window forward.
pub struct Pane {
    pub(crate) selected: Vec<Target>,
    anchor: Option<Target>,
    pub(crate) kinds: u32,
    /// Where the filter tool was last drawn.
    pub(crate) filter_tool: egui::Rect,
}

impl Default for Pane {
    fn default() -> Self {
        Self { selected: Vec::new(), anchor: None, kinds: ALL, filter_tool: egui::Rect::NOTHING }
    }
}

fn menu_item(ui: &mut Ui, label: &str) -> bool {
    let clicked = ui.button(label).clicked();
    if clicked {
        ui.close();
    }
    clicked
}

impl Pane {
    fn click(&mut self, target: Target, order: &[Target], modifiers: egui::Modifiers) {
        if modifiers.shift {
            let at = |t: Target| order.iter().position(|&q| q == t);
            if let (Some(a), Some(b)) = (self.anchor.and_then(at), at(target)) {
                self.selected = order[a.min(b)..=a.max(b)].to_vec();
                return;
            }
        }
        if modifiers.command {
            match self.selected.iter().position(|&t| t == target) {
                Some(at) => {
                    self.selected.remove(at);
                }
                None => self.selected.push(target),
            }
        } else {
            self.selected = vec![target];
        }
        self.anchor = Some(target);
    }

    fn filter_menu(&mut self, ui: &mut Ui) {
        let mut entry = |ui: &mut Ui, mask: u32, label: &str| {
            let mut on = if self.kinds == ALL { mask == ALL } else { self.kinds & mask == mask };
            if ui.checkbox(&mut on, label).clicked() {
                self.kinds = crate::recent_files::toggle_mask(ALL, self.kinds, mask);
                ui.close();
            }
        };
        entry(ui, ALL, t("All Windows", "所有窗口(A)"));
        ui.separator();
        entry(ui, DATA, t("Data Tables", "数据表(D)"));
        entry(ui, REPORT, t("Reports", "报表(R)"));
        entry(ui, SCRIPT, t("Scripts", "脚本(C)"));
        entry(ui, DOE, t("Designed Experiments", "设计的实验(E)"));
    }

    fn row_menu(
        &mut self,
        ui: &mut Ui,
        shown: &[&Entry],
        clicked: Option<Target>,
        actions: &mut Vec<Action>,
    ) {
        ui.set_min_width(180.0);
        let order: Vec<Target> = shown.iter().map(|e| e.target).collect();
        let chosen: Vec<&&Entry> = shown.iter().filter(|e| self.selected.contains(&e.target)).collect();
        let pick = |test: &dyn Fn(&Entry) -> bool| -> Vec<Target> {
            chosen.iter().filter(|e| test(e)).map(|e| e.target).collect()
        };
        if !chosen.is_empty() {
            if menu_item(ui, t("View", "查看(V)")) {
                actions.push(Action::View(self.selected.clone()));
            }
            if menu_item(ui, t("Close", "关闭(C)")) {
                actions.push(Action::Close(self.selected.clone()));
            }
            if chosen.len() == 1
                && order.len() > 1
                && menu_item(ui, t("Close All But This", "关闭其他所有(B)"))
            {
                let keep = chosen[0].target;
                actions.push(Action::Close(order.iter().copied().filter(|&t| t != keep).collect()));
            }
            let open = pick(&|e| !e.hidden && !e.minimized);
            if !open.is_empty() && menu_item(ui, t("Minimize", "最小化(N)")) {
                actions.push(Action::Minimize(open));
            }
            let minimized = pick(&|e| !e.hidden && e.minimized);
            if !minimized.is_empty() && menu_item(ui, t("Restore", "恢复(E)")) {
                actions.push(Action::Restore(minimized));
            }
            let visible = pick(&|e| !e.hidden);
            if !visible.is_empty() && menu_item(ui, t("Hide", "隐藏(H)")) {
                actions.push(Action::Hide(visible));
            }
            let hidden = pick(&|e| e.hidden);
            if !hidden.is_empty() && menu_item(ui, t("Unhide", "撤销隐藏(U)")) {
                actions.push(Action::Unhide(hidden));
            }
        }
        // Group commands apply to a row that has, or belongs to, other windows.
        if let Some(entry) = clicked.and_then(|c| shown.iter().find(|e| e.target == c)) {
            let head = entry.parent.unwrap_or(entry.target);
            let members: Vec<Target> =
                shown.iter().filter(|e| e.parent == Some(head)).map(|e| e.target).collect();
            if !members.is_empty() {
                ui.separator();
                if menu_item(ui, t("Select Group", "选择组(G)")) {
                    self.selected = std::iter::once(head).chain(members.iter().copied()).collect();
                }
                let label = if entry.parent.is_some() {
                    t("Select Siblings", "选择平级项(B)")
                } else {
                    t("Select Children", "选择子级项(D)")
                };
                if menu_item(ui, label) {
                    self.selected = members;
                }
            }
        }
        ui.separator();
        if menu_item(ui, t("Select All", "全选(S)")) {
            self.selected = order;
        }
        if !self.selected.is_empty() && menu_item(ui, t("Clear Selections", "清除选择项(R)")) {
            self.selected.clear();
        }
    }

    pub fn ui(&mut self, ui: &mut Ui, entries: &[Entry]) -> Vec<Action> {
        let mut actions = Vec::new();
        let height = ui.available_height();
        ui.horizontal(|ui| {
            ui.set_min_height(22.0);
            ui.add_space(10.0);
            ui.label(egui::RichText::new(t("Window List", "窗口列表")).size(16.0));
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                ui.add_space(18.0);
                let tip = if self.kinds == ALL {
                    t("Filter (inactive)", "过滤器（未启用）")
                } else {
                    t("Filter (active)", "过滤器（已启用）")
                };
                let tool = icons::button(ui, Icon::Filter, "", true).on_hover_text(tip);
                self.filter_tool = tool.rect;
                if self.kinds != ALL {
                    ui.painter().circle_filled(
                        tool.rect.right_top() + egui::vec2(-3.0, 3.0),
                        2.5,
                        ui.visuals().selection.stroke.color,
                    );
                }
                egui::Popup::menu(&tool).show(|ui| self.filter_menu(ui));
            });
        });
        let shown: Vec<&Entry> = entries.iter().filter(|e| e.target.kind() & self.kinds != 0).collect();
        let order: Vec<Target> = shown.iter().map(|e| e.target).collect();
        self.selected.retain(|t| order.contains(t));
        let size = egui::vec2((ui.available_width() - 18.0).max(0.0), (height - 47.0).max(40.0));
        egui::Frame::new()
            .stroke(egui::Stroke::new(1.0_f32, Color32::from_gray(231)))
            .corner_radius(4)
            .fill(Color32::from_gray(253))
            .inner_margin(8)
            .show(ui, |ui| {
                ui.set_min_size(size);
                ui.set_max_size(size);
                let background = egui::ScrollArea::vertical()
                    .id_salt("window_list")
                    .auto_shrink([false, false])
                    .min_scrolled_height(0.0)
                    .show(ui, |ui| {
                        for entry in &shown {
                            let target = entry.target;
                            let response = row(ui, entry, self.selected.contains(&target));
                            if response.secondary_clicked() && !self.selected.contains(&target) {
                                self.click(target, &order, egui::Modifiers::NONE);
                            }
                            if response.double_clicked() {
                                actions.push(Action::View(vec![target]));
                            } else if response.clicked() {
                                self.click(target, &order, ui.input(|i| i.modifiers));
                            }
                            response.context_menu(|ui| self.row_menu(ui, &shown, Some(target), &mut actions));
                        }
                        ui.allocate_response(ui.available_size(), egui::Sense::click())
                    })
                    .inner;
                if background.clicked() {
                    self.selected.clear();
                }
                background.context_menu(|ui| self.row_menu(ui, &shown, None, &mut actions));
            });
        actions
    }
}

/// Window rows keep 16-point icons; only the Recent Files list has a large view.
pub fn row(ui: &mut Ui, entry: &Entry, selected: bool) -> egui::Response {
    let icon_size = 16.0;
    let font = egui::TextStyle::Body.resolve(ui.style());
    let height = (icon_size + 8.0_f32).max(ui.text_style_height(&egui::TextStyle::Body) + 8.0);
    let (rect, response) = ui.allocate_exact_size(
        egui::vec2(ui.available_width(), height),
        egui::Sense::click(),
    );
    response.widget_info(|| {
        egui::WidgetInfo::labeled(egui::WidgetType::Button, ui.is_enabled(), &entry.title)
    });
    if ui.is_rect_visible(rect) {
        if selected {
            ui.painter().rect_filled(rect, 4.0, ui.visuals().selection.bg_fill);
        } else if response.hovered() || response.has_focus() {
            ui.painter().rect_filled(rect, 4.0, ui.visuals().widgets.hovered.weak_bg_fill);
        }
        let mut painter = ui.painter().with_clip_rect(ui.clip_rect().intersect(rect));
        if entry.hidden {
            painter.set_opacity(0.5);
        }
        let rect = rect.with_min_x(rect.left() + if entry.parent.is_some() { 20.0 } else { 0.0 });
        icons::paint(
            &painter,
            egui::Rect::from_min_size(
                egui::pos2(rect.left() + 4.0, rect.center().y - icon_size / 2.0),
                egui::vec2(icon_size, icon_size),
            ),
            entry.icon,
        );
        painter.text(
            egui::pos2(rect.left() + icon_size + 12.0, rect.center().y),
            egui::Align2::LEFT_CENTER,
            &entry.title,
            font,
            Color32::from_gray(45),
        );
    }
    response.on_hover_text(&entry.title)
}
