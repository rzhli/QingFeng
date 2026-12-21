//! Interactive Multi-Response Prediction Profiler, Desirability Optimizer, and
//! Contour Profiler (with draggable/zoomable X & Y axes, shaded infeasible regions /
//! white feasible Design Space, and mouse-rotatable 3D Response Surface Plots).
use crate::{i18n::t, native, payload::Value};
use eframe::egui::{self, Color32, Pos2, Rect, Stroke, Ui, pos2, vec2};
use std::collections::BTreeMap;

const PALETTE: [Color32; 8] = [
    Color32::from_rgb(214, 58, 72),   // red
    Color32::from_rgb(40, 118, 210),  // blue
    Color32::from_rgb(42, 158, 86),   // green
    Color32::from_rgb(198, 124, 24),  // orange
    Color32::from_rgb(142, 68, 173),  // purple
    Color32::from_rgb(22, 152, 166),  // teal
    Color32::from_rgb(184, 82, 136),  // magenta
    Color32::from_rgb(104, 112, 54),  // olive
];

#[derive(Clone)]
pub struct ProfilerFactor {
    pub name: String,
    pub continuous: bool,
    pub low: f64,
    pub high: f64,
    pub view_low: f64,
    pub view_high: f64,
    pub bound_low: f64,
    pub bound_high: f64,
    pub current: f64,
    pub current_level: String,
    pub levels: Vec<String>,
    pub locked: bool,
    pub show: bool,
}

#[derive(Clone)]
pub struct ProfilerResponse {
    pub name: String,
    pub units: String,
    pub current_y: f64,
    pub se: f64,
    pub ci_low: f64,
    pub ci_high: f64,
    pub goal: String,
    pub lower: f64,
    pub middle: f64,
    pub upper: f64,
    pub low_d: f64,
    pub mid_d: f64,
    pub high_d: f64,
    pub importance: f64,
    pub desirability: f64,
    pub show: bool,
    pub y_view: Option<(f64, f64)>,
    // Contour Profiler settings
    pub contour_level: String,
    pub lo_limit: String,
    pub hi_limit: String,
    pub show_contour: bool,
    // Per-response independent 3D surface camera angles
    pub surface_yaw: f32,
    pub surface_pitch: f32,
}

#[derive(Clone)]
pub struct ProfileCurve {
    pub xs: Vec<f64>,
    pub ys: Vec<f64>,
    pub ci_low: Vec<f64>,
    pub ci_high: Vec<f64>,
}

#[derive(Clone, Default)]
pub struct ContourData {
    pub available: bool,
    pub x_factor: String,
    pub y_factor: String,
    pub nx: usize,
    pub ny: usize,
    pub xs: Vec<f64>,
    pub ys: Vec<f64>,
    pub grids: Vec<Vec<f64>>,
    pub x_view: Option<(f64, f64)>,
    pub y_view: Option<(f64, f64)>,
}

#[derive(Clone)]
pub struct LinearConstraint {
    pub coeffs: BTreeMap<String, String>,
    pub rhs: String,
    pub sense: String, // "le" (<=) or "eq" (=)
}

#[derive(Clone)]
pub struct EqualGroup {
    pub members: Vec<String>,
    pub enabled: bool,
}

#[derive(Clone)]
pub struct OptCompFactor {
    pub name: String,
    pub unconstrained_num: f64,
    pub constrained_num: f64,
    pub unconstrained_str: String,
    pub constrained_str: String,
}

#[derive(Clone)]
pub struct OptCompResponse {
    pub name: String,
    pub unconstrained: f64,
    pub constrained: f64,
    pub delta: f64,
    pub unconstrained_d: f64,
    pub constrained_d: f64,
}

#[derive(Clone, Default)]
pub struct OptComparison {
    pub equal_groups: Vec<Vec<String>>,
    pub unconstrained_overall: f64,
    pub constrained_overall: f64,
    pub gain_overall: f64,
    pub factors: Vec<OptCompFactor>,
    pub responses: Vec<OptCompResponse>,
}

#[derive(Clone)]
pub struct ValidationEntry {
    pub label: String,
    pub group: String,
    pub actual: Option<f64>,
    pub predicted: Option<f64>,
    pub residual: Option<f64>,
    pub ci_low: Option<f64>,
    pub ci_high: Option<f64>,
    pub pi_low: Option<f64>,
    pub pi_high: Option<f64>,
    pub in_ci: bool,
    pub in_pi: bool,
}

#[derive(Clone)]
pub struct ValidationResponse {
    pub name: String,
    pub units: String,
    pub n: u64,
    pub rmsep: Option<f64>,
    pub mae: Option<f64>,
    pub bias: Option<f64>,
    pub ci_coverage: Option<f64>,
    pub pi_coverage: Option<f64>,
    pub entries: Vec<ValidationEntry>,
}

#[derive(Clone)]
pub struct ValidationNominalCol {
    pub name: String,
    pub levels: Vec<String>,
}

#[derive(Clone)]
pub struct ValidationGroupDiff {
    pub name: String,
    pub obs_pd_mean: Option<f64>,
    pub obs_static_mean: Option<f64>,
    pub obs_delta: Option<f64>,
    pub pred_delta: Option<f64>,
    pub pi_half: Option<f64>,
    pub in_pi: bool,
}

#[derive(Clone, Default)]
pub struct ValidationReport {
    pub level: f64,
    pub n_rows: usize,
    pub responses: Vec<ValidationResponse>,
    pub nominal_columns: Vec<ValidationNominalCol>,
    pub group_diff: Vec<ValidationGroupDiff>,
}

#[derive(Clone)]
pub struct RememberedSetting {
    pub label: String,
    pub overall: f64,
    pub factor_vals: Vec<(String, String)>,
    pub response_vals: Vec<(String, f64)>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum OptTab {
    Responses,
    Factors,
    Options,
}

#[derive(Clone, Default)]
pub struct VariableImportance {
    pub factors: Vec<String>,
    pub responses: Vec<String>,
    pub overall_main: Vec<f64>,
    pub overall_total: Vec<f64>,
    pub main: Vec<Vec<f64>>,
    pub total: Vec<Vec<f64>>,
    pub marginal_xs: Vec<Vec<f64>>,
    pub marginal_means: Vec<Vec<Vec<f64>>>,
    pub marginal_sds: Vec<Vec<Vec<f64>>>,
    pub marginal_data_xs: Vec<Vec<f64>>,
    pub marginal_data_ys: Vec<Vec<f64>>,
    pub marginal_data_colors: Vec<i64>,
    pub marginal_data_markers: Vec<i64>,
    pub marginal_data_hidden: Vec<bool>,
}

pub struct FitProfilersState {
    pub generation: u64,
    pub show_profiler: bool,
    pub show_desirability: bool,
    pub show_ci: bool,
    pub show_importance: bool,
    pub show_contour: bool,
    pub show_surfaces: bool,
    pub show_contour_lines: bool,
    pub show_optimization: bool,
    pub show_validation: bool,
    pub loaded: bool,
    pub pending: bool,
    pub error: String,
    pub factors: Vec<ProfilerFactor>,
    pub responses: Vec<ProfilerResponse>,
    pub curves: Vec<Vec<ProfileCurve>>,
    pub contour: ContourData,
    pub importance: VariableImportance,
    pub overall_desirability: f64,
    pub feasible: bool,
    pub constraints: Vec<LinearConstraint>,
    pub equal_groups: Vec<EqualGroup>,
    pub comparison: Option<OptComparison>,
    pub validation_scope: String,
    pub validation_overrides: BTreeMap<String, String>,
    pub validation_report: Option<ValidationReport>,
    pub remembered: Vec<RememberedSetting>,
    pub trips: String,
    pub max_iter: String,
    pub tol: String,
    pub max_cycles: String,
    pub save_iter_log: bool,
    opt_tab: OptTab,
    edit_desirabilities_open: bool,
    colorize_profiler: bool,
    marginal_sync_y: bool,
    marginal_show_estimate: bool,
    marginal_show_band: bool,
    marginal_show_data: bool,
    profiler_cell_w: Option<f32>,
    profiler_cell_h: Option<f32>,
}

impl Default for FitProfilersState {
    fn default() -> Self {
        Self {
            generation: 0,
            show_profiler: false,
            show_desirability: true,
            show_ci: true,
            show_importance: false,
            show_contour: false,
            show_surfaces: true,
            show_contour_lines: false,
            show_optimization: false,
            show_validation: false,
            loaded: false,
            pending: false,
            error: String::new(),
            factors: Vec::new(),
            responses: Vec::new(),
            curves: Vec::new(),
            contour: ContourData::default(),
            importance: VariableImportance::default(),
            overall_desirability: 0.0,
            feasible: true,
            constraints: Vec::new(),
            equal_groups: Vec::new(),
            comparison: None,
            validation_scope: "validation".into(),
            validation_overrides: BTreeMap::new(),
            validation_report: None,
            remembered: Vec::new(),
            trips: "20".into(),
            max_iter: "250".into(),
            tol: "0.000001".into(),
            max_cycles: "50".into(),
            save_iter_log: false,
            opt_tab: OptTab::Responses,
            edit_desirabilities_open: false,
            colorize_profiler: false,
            marginal_sync_y: true,
            marginal_show_estimate: true,
            marginal_show_band: true,
            marginal_show_data: false,
            profiler_cell_w: None,
            profiler_cell_h: None,
        }
    }
}

fn paint_disclosure_triangle(p: &egui::Painter, center: Pos2, open: bool, color: Color32) {
    let pts = if open {
        vec![
            center + vec2(-3.5, -2.0),
            center + vec2(3.5, -2.0),
            center + vec2(0.0, 2.5),
        ]
    } else {
        vec![
            center + vec2(-2.0, -3.5),
            center + vec2(2.5, 0.0),
            center + vec2(-2.0, 3.5),
        ]
    };
    p.add(egui::Shape::convex_polygon(pts, color, Stroke::NONE));
}

fn show_outline_menu_header(
    ui: &mut Ui,
    state: &mut egui::collapsing_header::CollapsingState,
    title: &str,
    add_menu: impl FnOnce(&mut Ui),
) -> egui::Response {
    let hdr_font = bold_font(ui, 12.5);
    let open = state.is_open();
    ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 3.0;
        let (disc_rect, disc_resp) = ui.allocate_exact_size(vec2(12.0, 16.0), egui::Sense::click());
        let disc_col = if disc_resp.hovered() {
            Color32::from_gray(20)
        } else {
            Color32::from_gray(75)
        };
        paint_disclosure_triangle(ui.painter(), disc_rect.center(), open, disc_col);
        if disc_resp.clicked() {
            state.toggle(ui);
        }

        let (tri_rect, tri_resp) = ui.allocate_exact_size(vec2(12.0, 16.0), egui::Sense::click());
        let c = tri_rect.center();
        let tri_col = if tri_resp.hovered() {
            Color32::from_rgb(220, 48, 56)
        } else {
            Color32::from_rgb(190, 36, 46)
        };
        ui.painter().add(egui::Shape::convex_polygon(
            vec![c + vec2(-3.8, -2.0), c + vec2(3.8, -2.0), c + vec2(0.0, 2.8)],
            tri_col,
            Stroke::NONE,
        ));
        egui::Popup::menu(&tri_resp).show(add_menu);

        let lbl_resp = ui.add(
            egui::Label::new(
                egui::RichText::new(title)
                    .font(hdr_font)
                    .color(Color32::from_gray(20)),
            )
            .sense(egui::Sense::click()),
        );
        if lbl_resp.clicked() {
            state.toggle(ui);
        }
    })
    .response
}

fn bold_font(ui: &Ui, size: f32) -> egui::FontId {
    let family = egui::FontFamily::Name("bold".into());
    if ui.fonts(|f| f.families().contains(&family)) {
        egui::FontId::new(size, family)
    } else {
        egui::FontId::proportional(size)
    }
}

fn hermite_cubic(t: f64, y0: f64, y1: f64, m0: f64, m1: f64, h: f64) -> f64 {
    let t2 = t * t;
    let t3 = t2 * t;
    (2.0 * t3 - 3.0 * t2 + 1.0) * y0
        + (t3 - 2.0 * t2 + t) * h * m0
        + (-2.0 * t3 + 3.0 * t2) * y1
        + (t3 - t2) * h * m1
}

/// Evaluate one response's smooth 3-point desirability function `d(v)` matching `QFStats.desirability(..., smooth = true)`.
fn eval_desirability(resp: &ProfilerResponse, v: f64) -> f64 {
    if !v.is_finite() || resp.goal == "none" {
        return 1.0;
    }
    let x1 = resp.lower;
    let x3 = resp.upper;
    if !(x1.is_finite() && x3.is_finite() && x3 > x1) {
        return 1.0;
    }
    let x2 = if resp.middle.is_finite() && resp.middle >= x1 && resp.middle <= x3 {
        resp.middle
    } else {
        0.5 * (x1 + x3)
    };
    let mut d1 = resp.low_d.clamp(0.0, 1.0);
    let d2 = resp.mid_d.clamp(0.0, 1.0);
    let mut d3 = resp.high_d.clamp(0.0, 1.0);
    if resp.goal == "minimize" && d1 < d3 {
        std::mem::swap(&mut d1, &mut d3);
    } else if resp.goal == "maximize" && d1 > d3 {
        std::mem::swap(&mut d1, &mut d3);
    }
    if resp.goal == "match_target" {
        let peak = d2.max(1e-12);
        if v <= x2 {
            let span = (x2 - x1).max(1e-12);
            let t = (x2 - v) / span;
            let base = (d1.max(1e-12) / peak).clamp(1e-12, 1.0);
            (peak * base.powf(t * t)).clamp(0.0, 1.0)
        } else {
            let span = (x3 - x2).max(1e-12);
            let t = (v - x2) / span;
            let base = (d3.max(1e-12) / peak).clamp(1e-12, 1.0);
            (peak * base.powf(t * t)).clamp(0.0, 1.0)
        }
    } else {
        let h1 = (x2 - x1).max(1e-12);
        let h2 = (x3 - x2).max(1e-12);
        let s1 = (d2 - d1) / h1;
        let s2 = (d3 - d2) / h2;
        let m2 = if s1 * s2 > 0.0 {
            2.0 * s1 * s2 / (s1 + s2)
        } else {
            0.0
        };
        if v <= x1 {
            if resp.goal == "maximize" {
                let rate = s1.max(0.0) / d1.max(1e-6);
                (d1 * (rate * (v - x1)).clamp(-40.0, 0.0).exp()).clamp(0.0, 1.0)
            } else {
                let rate = (-s1).max(0.0) / (1.0 - d1).max(1e-6);
                (1.0 - (1.0 - d1) * (rate * (v - x1)).clamp(-40.0, 0.0).exp()).clamp(0.0, 1.0)
            }
        } else if v >= x3 {
            if resp.goal == "maximize" {
                let rate = s2.max(0.0) / (1.0 - d3).max(1e-6);
                (1.0 - (1.0 - d3) * (-rate * (v - x3)).clamp(-40.0, 0.0).exp()).clamp(0.0, 1.0)
            } else {
                let rate = (-s2).max(0.0) / d3.max(1e-6);
                (d3 * (-rate * (v - x3)).clamp(-40.0, 0.0).exp()).clamp(0.0, 1.0)
            }
        } else if v <= x2 {
            hermite_cubic((v - x1) / h1, d1, d2, s1, m2, h1).clamp(0.0, 1.0)
        } else {
            hermite_cubic((v - x2) / h2, d2, d3, m2, s2, h2).clamp(0.0, 1.0)
        }
    }
}

fn goal_display_label(goal: &str) -> &'static str {
    match goal {
        "maximize" => t("Maximize", "最大化"),
        "minimize" => t("Minimize", "最小化"),
        "match_target" => t("Match Target", "匹配目标值"),
        _ => t("None", "无"),
    }
}

/// Return the 3 `(d, y)` control points of one response's desirability curve for drawing square handles.
fn desirability_control_points(resp: &ProfilerResponse) -> Option<[(f64, f64); 3]> {
    if resp.goal == "none" || !(resp.lower.is_finite() && resp.upper.is_finite() && resp.upper > resp.lower) {
        return None;
    }
    let mid = if resp.middle.is_finite() && resp.middle >= resp.lower && resp.middle <= resp.upper {
        resp.middle
    } else {
        0.5 * (resp.lower + resp.upper)
    };
    Some([
        (eval_desirability(resp, resp.lower), resp.lower),
        (eval_desirability(resp, mid), mid),
        (eval_desirability(resp, resp.upper), resp.upper),
    ])
}

fn fmt_tick(v: f64) -> String {
    let v = if v.abs() < 1e-12 { 0.0 } else { v };
    let av = v.abs();
    if av >= 10000.0 || (av > 0.0 && av < 0.001) {
        format!("{v:.2e}")
    } else if (v - v.round()).abs() < 1e-6 {
        format!("{}", v.round() as i64)
    } else {
        let s = if av >= 100.0 {
            format!("{v:.1}")
        } else if av >= 10.0 {
            format!("{v:.2}")
        } else {
            format!("{v:.4}")
        };
        s.trim_end_matches('0').trim_end_matches('.').to_owned()
    }
}

/// Clip a single triangle against a scalar halfspace (`val <= thresh` when `keep_less`,
/// or `val >= thresh` otherwise) and append the smooth polygon to `mesh`.
fn add_clipped_tri(
    mesh: &mut egui::Mesh,
    pts: [Pos2; 3],
    vals: [f64; 3],
    thresh: f64,
    keep_less: bool,
    color: Color32,
) {
    let s = [
        if keep_less { thresh - vals[0] } else { vals[0] - thresh },
        if keep_less { thresh - vals[1] } else { vals[1] - thresh },
        if keep_less { thresh - vals[2] } else { vals[2] - thresh },
    ];
    let mut poly = [Pos2::ZERO; 4];
    let mut len = 0usize;
    for i in 0..3 {
        let j = (i + 1) % 3;
        if s[i] >= 0.0 {
            poly[len] = pts[i];
            len += 1;
        }
        if (s[i] >= 0.0) != (s[j] >= 0.0) {
            let denom = s[i] - s[j];
            let t = if denom.abs() > 1e-12 {
                (s[i] / denom).clamp(0.0, 1.0) as f32
            } else {
                0.5
            };
            poly[len] = pts[i].lerp(pts[j], t);
            len += 1;
        }
    }
    if len >= 3 {
        let base = mesh.vertices.len() as u32;
        for pt in &poly[..len] {
            mesh.colored_vertex(*pt, color);
        }
        for k in 1..(len - 1) {
            mesh.add_triangle(base, base + k as u32, base + k as u32 + 1);
        }
    }
}

fn fmt_limit(v: f64) -> String {
    if (v - v.round()).abs() < 1e-9 && v.abs() < 1e9 {
        format!("{}", v.round() as i64)
    } else {
        let s = format!("{v:.4}");
        s.trim_end_matches('0').trim_end_matches('.').to_owned()
    }
}

/// Generate clean human-readable round tick values (steps of 1, 2, 2.5, 5 × 10^k)
/// strictly within `[lo, hi]`, matching publication-quality profiler axes.
fn nice_ticks(lo: f64, hi: f64, target: usize) -> Vec<f64> {
    if !lo.is_finite() || !hi.is_finite() || hi <= lo {
        return vec![lo];
    }
    let span = hi - lo;
    let rough = span / (target.max(2) as f64);
    let mag = 10.0_f64.powf(rough.log10().floor());
    let norm = rough / mag;
    let step = if norm <= 1.25 {
        1.0 * mag
    } else if norm <= 2.2 {
        2.0 * mag
    } else if norm <= 3.5 {
        2.5 * mag
    } else if norm <= 7.0 {
        5.0 * mag
    } else {
        10.0 * mag
    };
    let eps = step * 1e-6;
    let first = ((lo - eps) / step).ceil() * step;
    let mut ticks = Vec::new();
    let mut v = first;
    let mut guard = 0;
    while v <= hi + eps && guard < 24 {
        let clean = if v.abs() < step * 1e-9 { 0.0 } else { v };
        ticks.push(clean);
        v += step;
        guard += 1;
    }
    if ticks.len() < 2 {
        return vec![lo, 0.5 * (lo + hi), hi];
    }
    ticks
}

/// Draw a dashed straight line segment (used for Profiler red crosshairs).
fn draw_dashed_line(p: &egui::Painter, a: Pos2, b: Pos2, stroke: Stroke, dash: f32, gap: f32) {
    let delta = b - a;
    let len = delta.length();
    if len <= 1e-3 {
        return;
    }
    let dir = delta / len;
    let mut t = 0.0_f32;
    while t < len {
        let end = (t + dash).min(len);
        p.line_segment([a + dir * t, a + dir * end], stroke);
        t += dash + gap;
    }
}

/// Draw a crisp vector 5-pointed star (`★`) marker at `center`.
fn draw_star(p: &egui::Painter, center: Pos2, outer_r: f32, fill: Color32, border: Color32) {
    let inner_r = outer_r * 0.42;
    let mut pts = Vec::with_capacity(10);
    for i in 0..10 {
        let angle = -std::f32::consts::FRAC_PI_2 + (i as f32) * std::f32::consts::PI / 5.0;
        let r = if i % 2 == 0 { outer_r } else { inner_r };
        pts.push(pos2(center.x + r * angle.cos(), center.y + r * angle.sin()));
    }
    // Render 5 triangles from center so concave star fills cleanly in egui
    for i in 0..10 {
        let a = pts[i];
        let b = pts[(i + 1) % 10];
        p.add(egui::Shape::convex_polygon(vec![center, a, b], fill, Stroke::NONE));
    }
    let mut closed = pts;
    closed.push(closed[0]);
    p.add(egui::Shape::line(closed, Stroke::new(1.0_f32, border)));
}

/// Interactive horizontal axis drag/Ctrl+scroll/double-click controller.
/// Plain mouse wheel scrolls the page normally; hold Ctrl + wheel or drag the axis to pan/zoom.
fn interact_x_axis(
    ui: &mut Ui,
    rect: Rect,
    id: egui::Id,
    range: &mut (f64, f64),
    default: (f64, f64),
) -> bool {
    let resp = ui.interact(rect, id, egui::Sense::click_and_drag());
    let mut changed = false;
    if resp.hovered() || resp.dragged() {
        let pos_t = resp
            .hover_pos()
            .or_else(|| resp.interact_pointer_pos())
            .map(|p| ((p.x - rect.left()) / rect.width().max(1.0)).clamp(0.0, 1.0))
            .unwrap_or(0.5);
        let cursor = if pos_t < 0.25 || pos_t > 0.75 {
            egui::CursorIcon::ResizeHorizontal
        } else if resp.dragged() {
            egui::CursorIcon::Grabbing
        } else {
            egui::CursorIcon::Grab
        };
        ui.ctx().set_cursor_icon(cursor);
    }
    if resp.double_clicked() {
        *range = default;
        return true;
    }
    if resp.drag_started() {
        if let Some(p) = resp.interact_pointer_pos() {
            let t = ((p.x - rect.left()) / rect.width().max(1.0)).clamp(0.0, 1.0);
            ui.ctx().data_mut(|d| d.insert_temp(id.with("mode_t"), t));
        }
    }
    if resp.dragged() {
        let dx = resp.drag_delta().x;
        if dx.abs() > 0.0 {
            let (lo, hi) = *range;
            let span = (hi - lo).max(1e-9);
            let delta = -(dx as f64 / rect.width().max(1.0) as f64) * span;
            let start_t = ui.ctx().data(|d| d.get_temp::<f32>(id.with("mode_t"))).unwrap_or(0.5);
            if start_t < 0.25 {
                let nlo = (lo + delta).min(hi - span * 0.05);
                *range = (nlo, hi);
            } else if start_t > 0.75 {
                let nhi = (hi + delta).max(lo + span * 0.05);
                *range = (lo, nhi);
            } else {
                *range = (lo + delta, hi + delta);
            }
            changed = true;
        }
    }
    if resp.hovered() && ui.input(|i| i.modifiers.ctrl || i.modifiers.command) {
        let scroll = ui.input(|i| i.raw_scroll_delta.y);
        if scroll.abs() > 0.1 {
            let (lo, hi) = *range;
            let mid = 0.5 * (lo + hi);
            let half = 0.5 * (hi - lo).max(1e-9);
            let factor = if scroll > 0.0 { 0.88 } else { 1.14 };
            let nhalf = (half * factor).max(1e-9);
            *range = (mid - nhalf, mid + nhalf);
            changed = true;
        }
    }
    changed
}

/// Interactive vertical axis drag/Ctrl+scroll/double-click controller.
fn interact_y_axis(
    ui: &mut Ui,
    rect: Rect,
    id: egui::Id,
    range: &mut (f64, f64),
    default: (f64, f64),
) -> bool {
    let resp = ui.interact(rect, id, egui::Sense::click_and_drag());
    let mut changed = false;
    if resp.hovered() || resp.dragged() {
        let pos_t = resp
            .hover_pos()
            .or_else(|| resp.interact_pointer_pos())
            .map(|p| ((p.y - rect.top()) / rect.height().max(1.0)).clamp(0.0, 1.0))
            .unwrap_or(0.5);
        let cursor = if pos_t < 0.25 || pos_t > 0.75 {
            egui::CursorIcon::ResizeVertical
        } else if resp.dragged() {
            egui::CursorIcon::Grabbing
        } else {
            egui::CursorIcon::Grab
        };
        ui.ctx().set_cursor_icon(cursor);
    }
    if resp.double_clicked() {
        *range = default;
        return true;
    }
    if resp.drag_started() {
        if let Some(p) = resp.interact_pointer_pos() {
            let t = ((p.y - rect.top()) / rect.height().max(1.0)).clamp(0.0, 1.0);
            ui.ctx().data_mut(|d| d.insert_temp(id.with("mode_t"), t));
        }
    }
    if resp.dragged() {
        let dy = resp.drag_delta().y;
        if dy.abs() > 0.0 {
            let (lo, hi) = *range;
            let span = (hi - lo).max(1e-9);
            let delta = (dy as f64 / rect.height().max(1.0) as f64) * span;
            let start_t = ui.ctx().data(|d| d.get_temp::<f32>(id.with("mode_t"))).unwrap_or(0.5);
            if start_t < 0.25 {
                let nhi = (hi + delta).max(lo + span * 0.05);
                *range = (lo, nhi);
            } else if start_t > 0.75 {
                let nlo = (lo + delta).min(hi - span * 0.05);
                *range = (nlo, hi);
            } else {
                *range = (lo + delta, hi + delta);
            }
            changed = true;
        }
    }
    if resp.hovered() && ui.input(|i| i.modifiers.ctrl || i.modifiers.command) {
        let scroll = ui.input(|i| i.raw_scroll_delta.y);
        if scroll.abs() > 0.1 {
            let (lo, hi) = *range;
            let mid = 0.5 * (lo + hi);
            let half = 0.5 * (hi - lo).max(1e-9);
            let factor = if scroll > 0.0 { 0.88 } else { 1.14 };
            let nhalf = (half * factor).max(1e-9);
            *range = (mid - nhalf, mid + nhalf);
            changed = true;
        }
    }
    changed
}

impl FitProfilersState {
    pub fn reset_for_new_report(&mut self, generation: u64) {
        self.generation = generation;
        self.loaded = false;
        self.pending = false;
        self.error.clear();
        self.factors.clear();
        self.responses.clear();
        self.curves.clear();
        self.contour = ContourData::default();
        self.importance = VariableImportance::default();
        self.equal_groups.clear();
        self.comparison = None;
        self.validation_report = None;
        self.validation_overrides.clear();
        self.remembered.clear();
        self.profiler_cell_w = None;
        self.profiler_cell_h = None;
    }

    pub fn detect_phase_groups(&mut self) {
        let mut by_prefix: BTreeMap<String, Vec<String>> = BTreeMap::new();
        for f in &self.factors {
            if !f.continuous {
                continue;
            }
            let bytes = f.name.as_bytes();
            let mut split = bytes.len();
            while split > 0 && bytes[split - 1].is_ascii_digit() {
                split -= 1;
            }
            if split > 0 && split < bytes.len() {
                let prefix = f.name[..split].to_string();
                by_prefix.entry(prefix).or_default().push(f.name.clone());
            }
        }
        let mut groups = Vec::new();
        for (_, mut members) in by_prefix {
            if members.len() >= 2 {
                members.sort();
                groups.push(EqualGroup { members, enabled: true });
            }
        }
        if !groups.is_empty() {
            self.equal_groups = groups;
        }
    }

    pub fn has_active_equality_constraints(&self) -> bool {
        self.equal_groups.iter().any(|g| g.enabled && g.members.len() >= 2)
            || self.constraints.iter().any(|c| c.sense == "eq")
    }

    pub fn build_profile_request(&self) -> Value {
        let mut cur = BTreeMap::new();
        let mut franges = BTreeMap::new();
        for f in &self.factors {
            if f.continuous {
                cur.insert(f.name.clone(), Value::Float(f.current));
                if f.view_high > f.view_low {
                    franges.insert(
                        f.name.clone(),
                        Value::Array(vec![Value::Float(f.view_low), Value::Float(f.view_high)]),
                    );
                }
            } else {
                cur.insert(f.name.clone(), Value::String(f.current_level.clone()));
            }
        }
        let rlims: Vec<Value> = self
            .responses
            .iter()
            .map(|r| {
                native!({
                    "goal": r.goal.clone(),
                    "lower": r.lower,
                    "middle": r.middle,
                    "upper": r.upper,
                    "low_d": r.low_d,
                    "mid_d": r.mid_d,
                    "high_d": r.high_d,
                    "importance": r.importance,
                })
            })
            .collect();
        let mut req = native!({
            "op": "fit_model_profile",
            "table_generation": self.generation,
            "current_x": Value::Object(cur),
            "x_factor": self.contour.x_factor.clone(),
            "y_factor": self.contour.y_factor.clone(),
            "response_limits": Value::Array(rlims),
            "factor_ranges": Value::Object(franges),
            "include_importance": self.show_importance && self.importance.factors.is_empty(),
        });
        if let Some((x0, x1)) = self.contour.x_view {
            if x1 > x0 {
                req["x_range"] = Value::Array(vec![Value::Float(x0), Value::Float(x1)]);
            }
        }
        if let Some((y0, y1)) = self.contour.y_view {
            if y1 > y0 {
                req["y_range"] = Value::Array(vec![Value::Float(y0), Value::Float(y1)]);
            }
        }
        req
    }

    pub fn build_optimize_request(&self) -> Value {
        let mut req = self.build_profile_request();
        req["op"] = Value::String("fit_model_optimize".into());
        let mut bounds_map = BTreeMap::new();
        let mut locked = Vec::new();
        for f in &self.factors {
            if f.continuous {
                bounds_map.insert(
                    f.name.clone(),
                    Value::Array(vec![Value::Float(f.bound_low), Value::Float(f.bound_high)]),
                );
            }
            if f.locked {
                locked.push(Value::String(f.name.clone()));
            }
        }
        req["bounds"] = Value::Object(bounds_map);
        req["locked"] = Value::Array(locked);
        let cons: Vec<Value> = self
            .constraints
            .iter()
            .filter_map(|c| {
                let rhs = c.rhs.trim().parse::<f64>().ok()?;
                let mut cmap = BTreeMap::new();
                for (k, v) in &c.coeffs {
                    if let Ok(a) = v.trim().parse::<f64>() {
                        if a != 0.0 {
                            cmap.insert(k.clone(), Value::Float(a));
                        }
                    }
                }
                if cmap.is_empty() {
                    None
                } else {
                    Some(native!({"coeffs": Value::Object(cmap), "rhs": rhs, "sense": c.sense.clone()}))
                }
            })
            .collect();
        req["linear_constraints"] = Value::Array(cons);
        let egs: Vec<Value> = self
            .equal_groups
            .iter()
            .filter(|g| g.enabled && g.members.len() >= 2)
            .map(|g| Value::Array(g.members.iter().cloned().map(Value::String).collect()))
            .collect();
        req["equal_groups"] = Value::Array(egs);
        req["trips"] = native!(self.trips.trim().parse::<u64>().unwrap_or(20).clamp(1, 200));
        req["max_iter"] = native!(self.max_iter.trim().parse::<u64>().unwrap_or(250).clamp(10, 5000));
        req["tol"] = native!(self.tol.trim().parse::<f64>().unwrap_or(1e-5).clamp(1e-9, 1e-1));
        req
    }

    pub fn build_compare_opt_request(&self) -> Value {
        let mut req = self.build_optimize_request();
        req["op"] = Value::String("fit_model_compare_opt".into());
        req
    }

    pub fn build_validation_request(&self) -> Value {
        let mut ov = BTreeMap::new();
        for (k, v) in &self.validation_overrides {
            if !v.is_empty() && v != "(auto)" {
                ov.insert(k.clone(), Value::String(v.clone()));
            }
        }
        native!({
            "op": "fit_model_validation",
            "table_generation": self.generation,
            "scope": self.validation_scope.clone(),
            "unseen_nominal": "zero",
            "nominal_overrides": Value::Object(ov),
        })
    }

    pub fn receive_comparison(&mut self, data: &Value) {
        self.pending = false;
        self.error.clear();
        let equal_groups = data["equal_groups"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|g| {
                g.as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect()
            })
            .collect();
        let factors = data["factors"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|f| {
                let continuous = f["continuous"].as_bool().unwrap_or(true);
                let unconstrained_num = f["unconstrained"].as_f64().unwrap_or(0.0);
                let constrained_num = f["constrained"].as_f64().unwrap_or(0.0);
                let unconstrained_str = if continuous {
                    format!("{unconstrained_num:.4}")
                } else {
                    f["unconstrained"].as_str().unwrap_or("").to_string()
                };
                let constrained_str = if continuous {
                    format!("{constrained_num:.4}")
                } else {
                    f["constrained"].as_str().unwrap_or("").to_string()
                };
                OptCompFactor {
                    name: f["name"].as_str().unwrap_or("").to_string(),
                    unconstrained_num,
                    constrained_num,
                    unconstrained_str,
                    constrained_str,
                }
            })
            .collect();
        let responses = data["responses"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|r| OptCompResponse {
                name: r["name"].as_str().unwrap_or("").to_string(),
                unconstrained: r["unconstrained"].as_f64().unwrap_or(0.0),
                constrained: r["constrained"].as_f64().unwrap_or(0.0),
                delta: r["delta"].as_f64().unwrap_or(0.0),
                unconstrained_d: r["unconstrained_d"].as_f64().unwrap_or(0.0),
                constrained_d: r["constrained_d"].as_f64().unwrap_or(0.0),
            })
            .collect();
        self.comparison = Some(OptComparison {
            equal_groups,
            unconstrained_overall: data["unconstrained_overall"].as_f64().unwrap_or(0.0),
            constrained_overall: data["constrained_overall"].as_f64().unwrap_or(0.0),
            gain_overall: data["gain_overall"].as_f64().unwrap_or(0.0),
            factors,
            responses,
        });
    }

    pub fn receive_validation(&mut self, data: &Value) {
        self.pending = false;
        self.error.clear();
        let responses = data["responses"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|r| {
                let entries = r["entries"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|e| ValidationEntry {
                        label: e["label"].as_str().unwrap_or("").to_string(),
                        group: e["group"].as_str().unwrap_or("").to_string(),
                        actual: e["actual"].as_f64(),
                        predicted: e["predicted"].as_f64(),
                        residual: e["residual"].as_f64(),
                        ci_low: e["ci_low"].as_f64(),
                        ci_high: e["ci_high"].as_f64(),
                        pi_low: e["pi_low"].as_f64(),
                        pi_high: e["pi_high"].as_f64(),
                        in_ci: e["in_ci"].as_bool().unwrap_or(false),
                        in_pi: e["in_pi"].as_bool().unwrap_or(false),
                    })
                    .collect();
                ValidationResponse {
                    name: r["name"].as_str().unwrap_or("").to_string(),
                    units: r["units"].as_str().unwrap_or("").to_string(),
                    n: r["n"].as_u64().unwrap_or(0),
                    rmsep: r["rmsep"].as_f64(),
                    mae: r["mae"].as_f64(),
                    bias: r["bias"].as_f64(),
                    ci_coverage: r["ci_coverage"].as_f64(),
                    pi_coverage: r["pi_coverage"].as_f64(),
                    entries,
                }
            })
            .collect();
        let nominal_columns = data["nominal_columns"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|c| ValidationNominalCol {
                name: c["name"].as_str().unwrap_or("").to_string(),
                levels: c["levels"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect(),
            })
            .collect();
        let n_rows = data["rows"].as_array().map_or(0, Vec::len);
        let group_diff = data["group_diff"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|g| ValidationGroupDiff {
                name: g["name"].as_str().unwrap_or("").to_string(),
                obs_pd_mean: g["obs_pd_mean"].as_f64(),
                obs_static_mean: g["obs_static_mean"].as_f64(),
                obs_delta: g["obs_delta"].as_f64(),
                pred_delta: g["pred_delta"].as_f64(),
                pi_half: g["pi_half"].as_f64(),
                in_pi: g["in_pi"].as_bool().unwrap_or(false),
            })
            .collect();
        self.validation_report = Some(ValidationReport {
            level: data["level"].as_f64().unwrap_or(0.95),
            n_rows,
            responses,
            nominal_columns,
            group_diff,
        });
    }

    pub fn receive(&mut self, data: &Value) {
        self.pending = false;
        self.error.clear();
        self.overall_desirability = data["overall_desirability"].as_f64().unwrap_or(0.0);
        self.feasible = data["feasible"].as_bool().unwrap_or(true);

        let old_factors = self.factors.clone();
        let old_responses = self.responses.clone();
        let old_contour_x = self.contour.x_factor.clone();
        let old_contour_y = self.contour.y_factor.clone();
        let old_x_view = self.contour.x_view;
        let old_y_view = self.contour.y_view;

        self.factors = data["factors"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|f| {
                let name = f["name"].as_str().unwrap_or("").to_string();
                let prev = old_factors.iter().find(|o| o.name == name);
                let low = f["low"].as_f64().unwrap_or(0.0);
                let high = f["high"].as_f64().unwrap_or(1.0);
                let continuous = f["continuous"].as_bool().unwrap_or(true);
                let current = f["current"].as_f64().unwrap_or((low + high) * 0.5);
                let current_level = f["current"].as_str().unwrap_or("").to_string();
                let levels = f["levels"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect();
                ProfilerFactor {
                    name,
                    continuous,
                    low,
                    high,
                    view_low: prev.map_or(low, |p| p.view_low),
                    view_high: prev.map_or(high, |p| p.view_high),
                    bound_low: prev.map_or(low, |p| p.bound_low),
                    bound_high: prev.map_or(high, |p| p.bound_high),
                    current,
                    current_level,
                    levels,
                    locked: prev.map_or(f["locked"].as_bool().unwrap_or(false), |p| p.locked),
                    show: prev.map_or(f["show"].as_bool().unwrap_or(true), |p| p.show),
                }
            })
            .collect();

        self.responses = data["responses"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|r| {
                let name = r["name"].as_str().unwrap_or("").to_string();
                let prev = old_responses.iter().find(|o| o.name == name);
                let current_y = r["current_y"].as_f64().unwrap_or(0.0);
                let lower = r["lower"].as_f64().unwrap_or(0.0);
                let middle = r["middle"].as_f64().unwrap_or(0.5);
                let upper = r["upper"].as_f64().unwrap_or(1.0);
                let default_lo = r["spec_lower"]
                    .as_f64()
                    .filter(|v| v.is_finite())
                    .map(fmt_limit)
                    .unwrap_or_default();
                let default_hi = r["spec_upper"]
                    .as_f64()
                    .filter(|v| v.is_finite())
                    .map(fmt_limit)
                    .unwrap_or_default();
                ProfilerResponse {
                    name,
                    units: r["units"].as_str().unwrap_or("").to_string(),
                    current_y,
                    se: r["se"].as_f64().unwrap_or(0.0),
                    ci_low: r["ci_low"].as_f64().unwrap_or(current_y),
                    ci_high: r["ci_high"].as_f64().unwrap_or(current_y),
                    goal: r["goal"].as_str().unwrap_or("maximize").to_string(),
                    lower,
                    middle,
                    upper,
                    low_d: r["low_d"].as_f64().unwrap_or(0.0183),
                    mid_d: r["mid_d"].as_f64().unwrap_or(0.5),
                    high_d: r["high_d"].as_f64().unwrap_or(0.9819),
                    importance: r["importance"].as_f64().unwrap_or(1.0),
                    desirability: r["desirability"].as_f64().unwrap_or(0.5),
                    show: prev.map_or(true, |p| p.show),
                    y_view: prev.and_then(|p| p.y_view),
                    contour_level: prev
                        .map(|p| p.contour_level.clone())
                        .unwrap_or_else(|| format!("{:.4}", middle)),
                    lo_limit: prev.map(|p| p.lo_limit.clone()).unwrap_or(default_lo),
                    hi_limit: prev.map(|p| p.hi_limit.clone()).unwrap_or(default_hi),
                    show_contour: prev.map_or(true, |p| p.show_contour),
                    surface_yaw: prev.map_or(-0.62, |p| p.surface_yaw),
                    surface_pitch: prev.map_or(0.42, |p| p.surface_pitch),
                }
            })
            .collect();

        let to_f64s = |v: &Value| -> Vec<f64> {
            v.as_array()
                .into_iter()
                .flatten()
                .filter_map(|x| x.as_f64())
                .collect()
        };
        self.curves = data["curves"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|row| {
                row.as_array()
                    .into_iter()
                    .flatten()
                    .map(|c| ProfileCurve {
                        xs: to_f64s(&c["xs"]),
                        ys: to_f64s(&c["ys"]),
                        ci_low: to_f64s(&c["ci_low"]),
                        ci_high: to_f64s(&c["ci_high"]),
                    })
                    .collect()
            })
            .collect();

        let c = &data["contour"];
        self.contour = if c["available"] == true {
            let x_factor = c["x_factor"].as_str().unwrap_or("").to_string();
            let y_factor = c["y_factor"].as_str().unwrap_or("").to_string();
            let xs = to_f64s(&c["xs"]);
            let ys = to_f64s(&c["ys"]);
            let x_view = if x_factor == old_contour_x { old_x_view } else { None };
            let y_view = if y_factor == old_contour_y { old_y_view } else { None };
            ContourData {
                available: true,
                x_factor,
                y_factor,
                nx: c["nx"].as_u64().unwrap_or(0) as usize,
                ny: c["ny"].as_u64().unwrap_or(0) as usize,
                xs,
                ys,
                grids: c["grids"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(to_f64s)
                    .collect(),
                x_view,
                y_view,
            }
        } else {
            ContourData::default()
        };
        let vi = &data["variable_importance"];
        if let Some(fs) = vi["factors"].as_array() {
            let marg = &vi["marginal"];
            let to_2d = |v: &Value| -> Vec<Vec<Vec<f64>>> {
                v.as_array()
                    .into_iter()
                    .flatten()
                    .map(|row| row.as_array().into_iter().flatten().map(to_f64s).collect())
                    .collect()
            };
            let to_f64s_nan = |v: &Value| -> Vec<f64> {
                v.as_array()
                    .into_iter()
                    .flatten()
                    .map(|x| x.as_f64().unwrap_or(f64::NAN))
                    .collect()
            };
            self.importance = VariableImportance {
                factors: fs.iter().filter_map(|v| v.as_str().map(str::to_owned)).collect(),
                responses: vi["responses"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect(),
                overall_main: to_f64s(&vi["overall_main"]),
                overall_total: to_f64s(&vi["overall_total"]),
                main: vi["main"].as_array().into_iter().flatten().map(to_f64s).collect(),
                total: vi["total"].as_array().into_iter().flatten().map(to_f64s).collect(),
                marginal_xs: marg["xs"].as_array().into_iter().flatten().map(to_f64s).collect(),
                marginal_means: to_2d(&marg["means"]),
                marginal_sds: to_2d(&marg["sds"]),
                marginal_data_xs: marg["data_xs"].as_array().into_iter().flatten().map(to_f64s_nan).collect(),
                marginal_data_ys: marg["data_ys"].as_array().into_iter().flatten().map(to_f64s_nan).collect(),
                marginal_data_colors: marg["data_colors"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|x| x.as_i64().unwrap_or(0))
                    .collect(),
                marginal_data_markers: marg["data_markers"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|x| x.as_i64().unwrap_or(0))
                    .collect(),
                marginal_data_hidden: marg["data_hidden"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|x| x.as_bool().unwrap_or(false))
                    .collect(),
            };
        }
        self.loaded = true;
    }

    pub fn remember_current(&mut self, label: String) {
        let fvals = self
            .factors
            .iter()
            .map(|f| {
                (
                    f.name.clone(),
                    if f.continuous {
                        format!("{:.4}", f.current)
                    } else {
                        f.current_level.clone()
                    },
                )
            })
            .collect();
        let rvals = self
            .responses
            .iter()
            .map(|r| (r.name.clone(), r.current_y))
            .collect();
        self.remembered.push(RememberedSetting {
            label,
            overall: self.overall_desirability,
            factor_vals: fvals,
            response_vals: rvals,
        });
    }

    pub fn show(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut req = None;
        ui.horizontal(|ui| {
            let p_btn = ui.selectable_label(self.show_profiler, t("Prediction Profiler", "预测刻画器"));
            if p_btn.clicked() {
                self.show_profiler = !self.show_profiler;
                if self.show_profiler && !self.loaded && !self.pending {
                    self.pending = true;
                    req = Some(self.build_profile_request());
                }
            }
            let c_btn = ui.selectable_label(self.show_contour, t("Contour Profiler", "等高线刻画器"));
            if c_btn.clicked() {
                self.show_contour = !self.show_contour;
                if self.show_contour && !self.loaded && !self.pending {
                    self.pending = true;
                    req = Some(self.build_profile_request());
                }
            }
            let v_btn = ui.selectable_label(self.show_validation, t("Validation Comparison", "独立验证集对照"));
            if v_btn.clicked() {
                self.show_validation = !self.show_validation;
                if self.show_validation && self.validation_report.is_none() && !self.pending && !busy {
                    self.pending = true;
                    req = Some(self.build_validation_request());
                }
            }
            if (self.show_profiler || self.show_contour) && self.loaded {
                if ui.selectable_label(self.show_optimization, t("Optimization", "优化")).clicked() {
                    self.show_optimization = !self.show_optimization;
                }
                if ui
                    .add_enabled(!busy && !self.pending, egui::Button::new(t("Maximize Desirability", "最大化意愿")))
                    .clicked()
                {
                    self.pending = true;
                    req = Some(self.build_optimize_request());
                }
            }
        });
        if !self.error.is_empty() {
            ui.colored_label(Color32::DARK_RED, &self.error);
        }
        if self.show_validation {
            if let Some(r) = self.show_validation_panel(ui, busy) {
                req = Some(r);
            }
        }
        if !self.loaded {
            if self.show_profiler || self.show_contour {
                ui.weak(t("Evaluating interactive profiler...", "正在计算交互式刻画器..."));
            }
            return req;
        }

        if self.show_profiler {
            if let Some(r) = self.show_prediction_profiler(ui, busy) {
                req = Some(r);
            }
        }
        if self.show_optimization {
            if let Some(r) = self.show_optimization_panel(ui, busy) {
                req = Some(r);
            }
        }
        if self.show_contour {
            if let Some(r) = self.show_contour_profiler(ui, busy) {
                req = Some(r);
            }
        }
        req
    }

    fn auto_y_bounds(&self, ri: usize, vis_f: &[usize]) -> (f64, f64) {
        let mut ylo = f64::INFINITY;
        let mut yhi = f64::NEG_INFINITY;
        if let Some(row) = self.curves.get(ri) {
            for &fi in vis_f {
                if let Some(cv) = row.get(fi) {
                    for &v in cv.ci_low.iter().chain(cv.ci_high.iter()).chain(cv.ys.iter()) {
                        if v.is_finite() {
                            ylo = ylo.min(v);
                            yhi = yhi.max(v);
                        }
                    }
                }
            }
        }
        if !ylo.is_finite() || !yhi.is_finite() {
            let cy = self.responses.get(ri).map_or(0.0, |r| r.current_y);
            return (cy - 1.0, cy + 1.0);
        }
        if (yhi - ylo).abs() < 1e-9 {
            ylo -= 1.0;
            yhi += 1.0;
        }
        let pad = (yhi - ylo) * 0.14;
        (ylo - pad, yhi + pad)
    }

    fn show_prediction_profiler(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut req = None;
        let mut changed = false;
        let mut optimize_now = false;
        let pp_id = ui.make_persistent_id("sls_prediction_profiler");
        let mut pp_state = egui::collapsing_header::CollapsingState::load_with_default_open(
            ui.ctx(),
            pp_id,
            true,
        );
        let pp_hdr = show_outline_menu_header(
            ui,
            &mut pp_state,
            t("Prediction Profiler", "预测刻画器"),
            |ui| {
                ui.menu_button(t("Optimization and Desirability", "优化和意愿"), |ui| {
                    ui.checkbox(
                        &mut self.show_desirability,
                        t("Desirability Functions", "意愿函数"),
                    );
                    if ui
                        .add_enabled(!busy, egui::Button::new(t("Maximize Desirability", "最大化意愿")))
                        .clicked()
                    {
                        optimize_now = true;
                        ui.close();
                    }
                    if ui
                        .add_enabled(!busy, egui::Button::new(t("Maximize and Remember", "最大化并记住")))
                        .clicked()
                    {
                        let n = self.remembered.len() + 1;
                        self.remember_current(format!("Opt {n}"));
                        optimize_now = true;
                        ui.close();
                    }
                    if ui.button(t("Remember Settings", "记住设置")).clicked() {
                        let n = self.remembered.len() + 1;
                        self.remember_current(format!("Setting {n}"));
                        ui.close();
                    }
                    ui.separator();
                    ui.checkbox(
                        &mut self.show_optimization,
                        t("Optimization Control Panel", "优化控制面板"),
                    );
                });
                ui.checkbox(&mut self.show_ci, t("Confidence Intervals", "置信区间"));
                ui.separator();
                ui.menu_button(t("Assess Variable Importance", "评估变量重要性"), |ui| {
                    if ui
                        .checkbox(
                            &mut self.show_importance,
                            t("Independent Uniform Inputs", "独立均匀输入"),
                        )
                        .changed()
                        && self.show_importance
                        && self.importance.factors.is_empty()
                    {
                        changed = true;
                    }
                });
                ui.checkbox(&mut self.show_contour, t("Contour Profiler", "等高线刻画器"));
                ui.separator();
                if ui
                    .add_enabled(!busy, egui::Button::new(t("Reset Factors", "重置因子")))
                    .clicked()
                {
                    for f in &mut self.factors {
                        if f.continuous {
                            f.current = (f.low + f.high) * 0.5;
                        } else if let Some(first) = f.levels.first() {
                            f.current_level = first.clone();
                        }
                    }
                    changed = true;
                    ui.close();
                }
                if ui
                    .add_enabled(!busy, egui::Button::new(t("Reset Axes", "重置坐标轴")))
                    .clicked()
                {
                    for f in &mut self.factors {
                        f.view_low = f.low;
                        f.view_high = f.high;
                    }
                    for r in &mut self.responses {
                        r.y_view = None;
                    }
                    changed = true;
                    ui.close();
                }
                ui.separator();
                ui.menu_button(t("Appearance", "外观"), |ui| {
                    ui.checkbox(
                        &mut self.colorize_profiler,
                        t("Colorize Profiler", "按重要性着色刻画器"),
                    );
                    ui.separator();
                    if ui.button(t("Compact Size", "紧凑尺寸")).clicked() {
                        self.profiler_cell_w = Some(68.0);
                        self.profiler_cell_h = Some(48.0);
                        ui.close();
                    }
                    if ui.button(t("Default Size", "默认尺寸")).clicked() {
                        self.profiler_cell_w = None;
                        self.profiler_cell_h = None;
                        ui.close();
                    }
                    if ui.button(t("Large Size", "大尺寸")).clicked() {
                        self.profiler_cell_w = Some(124.0);
                        self.profiler_cell_h = Some(86.0);
                        ui.close();
                    }
                });
            },
        );
        if !self.feasible {
            ui.colored_label(
                Color32::DARK_RED,
                t("(constraint violated)", "（违反约束）"),
            );
        }
        pp_state.show_body_indented(&pp_hdr, ui, |ui| {

                let vis_f: Vec<usize> = self
                    .factors
                    .iter()
                    .enumerate()
                    .filter(|(_, f)| f.show)
                    .map(|(i, _)| i)
                    .collect();
                let vis_r: Vec<usize> = self
                    .responses
                    .iter()
                    .enumerate()
                    .filter(|(_, r)| r.show)
                    .map(|(i, _)| i)
                    .collect();

                let auto_ys: Vec<(f64, f64)> = vis_r.iter().map(|&ri| self.auto_y_bounds(ri, &vis_f)).collect();
                let default_cell_w = if vis_f.len() >= 6 { 76.0_f32 } else { 112.0_f32 };
                let default_cell_h = if vis_r.len() >= 5 { 54.0_f32 } else { 78.0_f32 };
                let cell_w = self.profiler_cell_w.unwrap_or(default_cell_w).clamp(44.0, 240.0);
                let cell_h = self.profiler_cell_h.unwrap_or(default_cell_h).clamp(36.0, 160.0);
                let desir_w = (cell_w * 0.72).clamp(42.0, 96.0);
                let desir_row_h = (cell_h * 0.90).clamp(38.0, 86.0);
                let rotate_xticks = cell_w < 96.0;
                let xtick_h = if rotate_xticks { 28.0_f32 } else { 20.0_f32 };
                let footer_h = xtick_h + 44.0;
                let tick_font = egui::FontId::proportional(9.5);
                let title_font = bold_font(ui, if cell_h < 62.0 { 9.5 } else { 10.5 });
                let val_font = egui::FontId::proportional(10.5);
                let ci_font = egui::FontId::proportional(9.5);
                let sep_stroke = Stroke::new(0.7_f32, Color32::from_gray(170));
                let show_d = self.show_desirability && !vis_r.is_empty();
                let mut resize_corner_rect: Option<Rect> = None;

                // Tightly size left label & Y-axis strips to actual content so there is no dead gap
                // and wide negative ticks (e.g. "-2000") never clip.
                let name_strip_w = 38.0_f32;
                let mut max_val_w = ui
                    .painter()
                    .layout_no_wrap(format!("{:.6}", self.overall_desirability), val_font.clone(), Color32::BLACK)
                    .size()
                    .x;
                let mut max_ytick_w = 18.0_f32;
                for (row_idx, &ri) in vis_r.iter().enumerate() {
                    let resp = &self.responses[ri];
                    let vw = ui
                        .painter()
                        .layout_no_wrap(format!("{:.4}", resp.current_y), val_font.clone(), Color32::BLACK)
                        .size()
                        .x;
                    max_val_w = max_val_w.max(vw);
                    if (resp.ci_high - resp.ci_low).abs() > 1e-9 {
                        for s in [format!("[{:.3},", resp.ci_low), format!("{:.3}]", resp.ci_high)] {
                            let cw = ui
                                .painter()
                                .layout_no_wrap(s, ci_font.clone(), Color32::BLACK)
                                .size()
                                .x;
                            max_val_w = max_val_w.max(cw);
                        }
                    } else {
                        let cw = ui
                            .painter()
                            .layout_no_wrap(format!("d={:.3}", resp.desirability), ci_font.clone(), Color32::BLACK)
                            .size()
                            .x;
                        max_val_w = max_val_w.max(cw);
                    }
                    let (ylo_m, yhi_m) = resp.y_view.unwrap_or(auto_ys[row_idx]);
                    for &tv in &nice_ticks(ylo_m, yhi_m, if cell_h < 62.0 { 3 } else { 5 }) {
                        let tw = ui
                            .painter()
                            .layout_no_wrap(fmt_tick(tv), tick_font.clone(), Color32::BLACK)
                            .size()
                            .x;
                        max_ytick_w = max_ytick_w.max(tw);
                    }
                }
                let lbl_w = name_strip_w + max_val_w.clamp(42.0, 76.0) + 6.0;
                let yaxis_w = (max_ytick_w + 9.0).clamp(30.0, 54.0);

                // Explicit zero-gap compact matrix matching the reference Profiler,
                // with a draggable bottom-right corner handle to scale width & height.
                egui::ScrollArea::horizontal().id_salt("prof_grid_scroll").show(ui, |ui| {
                    ui.vertical(|ui| {
                        ui.spacing_mut().item_spacing = vec2(0.0, 0.0);
                        for (row_idx, &ri) in vis_r.iter().enumerate() {
                            let auto_y = auto_ys[row_idx];
                            let (ylo, yhi) = self.responses[ri].y_view.unwrap_or(auto_y);

                            ui.horizontal(|ui| {
                                ui.spacing_mut().item_spacing = vec2(0.0, 0.0);

                                // Column 0: Vertical rotated response name (left) + red prediction & blue [CI] (right)
                                let (lbl_rect, lbl_resp) = ui.allocate_exact_size(vec2(lbl_w, cell_h), egui::Sense::hover());
                                {
                                    let resp = &self.responses[ri];
                                    let lbl = if resp.units.is_empty() {
                                        resp.name.clone()
                                    } else {
                                        format!("{} ({})", resp.name, resp.units)
                                    };
                                    let lp = ui.painter().with_clip_rect(ui.clip_rect().intersect(lbl_rect));
                                    let name_strip = Rect::from_min_max(
                                        lbl_rect.min,
                                        pos2(lbl_rect.left() + name_strip_w, lbl_rect.bottom()),
                                    );
                                    let val_strip = Rect::from_min_max(
                                        pos2(lbl_rect.left() + name_strip_w + 2.0, lbl_rect.top()),
                                        pos2(lbl_rect.right() - 2.0, lbl_rect.bottom()),
                                    );
                                    let mut name_job = egui::text::LayoutJob::simple(
                                        lbl.clone(),
                                        title_font.clone(),
                                        Color32::from_gray(25),
                                        (cell_h - 4.0).max(28.0),
                                    );
                                    name_job.halign = egui::Align::Center;
                                    let g_name = lp.layout_job(name_job);
                                    let name_pos = name_strip.center() - g_name.rect.center().to_vec2();
                                    lp.add(
                                        egui::epaint::TextShape::new(name_pos, g_name, Color32::from_gray(25))
                                            .with_angle_and_anchor(-std::f32::consts::FRAC_PI_2, egui::Align2::CENTER_CENTER),
                                    );

                                    let val_str = format!("{:.4}", resp.current_y);
                                    let g_val = lp.layout_no_wrap(
                                        val_str,
                                        val_font.clone(),
                                        Color32::from_rgb(196, 38, 52),
                                    );
                                    let has_ci = self.show_ci && (resp.ci_high - resp.ci_low).abs() > 1e-9;
                                    let ci_text = if has_ci {
                                        format!("[{:.3},\n{:.3}]", resp.ci_low, resp.ci_high)
                                    } else {
                                        format!("d={:.3}", resp.desirability)
                                    };
                                    let g_ci = lp.layout(
                                        ci_text,
                                        ci_font.clone(),
                                        Color32::from_rgb(56, 108, 188),
                                        val_strip.width(),
                                    );
                                    let total_h = g_val.size().y + 1.0 + g_ci.size().y;
                                    let cy = (val_strip.center().y - total_h * 0.5).max(val_strip.top() + 1.0);
                                    lp.galley(pos2(val_strip.left() + 2.0, cy), g_val.clone(), Color32::from_rgb(196, 38, 52));
                                    lp.galley(pos2(val_strip.left() + 2.0, cy + g_val.size().y + 1.0), g_ci, Color32::from_rgb(56, 108, 188));

                                    lbl_resp.on_hover_text(format!(
                                        "{lbl}\nPredicted = {:.5}\n95% CI = [{:.4}, {:.4}]\nDesirability d = {:.4}\nSE = {:.4}",
                                        resp.current_y, resp.ci_low, resp.ci_high, resp.desirability, resp.se
                                    ));
                                }

                                // Column 1: Dedicated Y-axis strip (flush against Plot 0)
                                let (y_rect, _) = ui.allocate_exact_size(vec2(yaxis_w, cell_h), egui::Sense::hover());
                                let mut yr = (ylo, yhi);
                                if interact_y_axis(ui, y_rect, ui.id().with(("prof_yaxis", ri)), &mut yr, auto_y) {
                                    self.responses[ri].y_view = if (yr.0 - auto_y.0).abs() < 1e-9 && (yr.1 - auto_y.1).abs() < 1e-9 {
                                        None
                                    } else {
                                        Some(yr)
                                    };
                                }
                                let (ylo, yhi) = self.responses[ri].y_view.unwrap_or(auto_y);
                                let y_ticks = nice_ticks(ylo, yhi, if cell_h < 62.0 { 3 } else { 5 });
                                let yp = ui.painter();
                                draw_dashed_line(yp, pos2(lbl_rect.left(), lbl_rect.top()), pos2(y_rect.right(), lbl_rect.top()), sep_stroke, 2.5, 2.5);
                                if row_idx + 1 == vis_r.len() && !show_d {
                                    draw_dashed_line(yp, pos2(lbl_rect.left(), lbl_rect.bottom()), pos2(y_rect.right(), lbl_rect.bottom()), sep_stroke, 2.5, 2.5);
                                }
                                for &tv in &y_ticks {
                                    let frac = ((tv - ylo) / (yhi - ylo).max(1e-9)) as f32;
                                    if !(-0.01..=1.01).contains(&frac) { continue; }
                                    let py = y_rect.bottom() - 4.0 - frac * (y_rect.height() - 8.0);
                                    yp.line_segment(
                                        [pos2(y_rect.right() - 4.0, py), pos2(y_rect.right(), py)],
                                        Stroke::new(0.8_f32, Color32::from_gray(90)),
                                    );
                                    yp.text(
                                        pos2(y_rect.right() - 5.0, py),
                                        egui::Align2::RIGHT_CENTER,
                                        fmt_tick(tv),
                                        tick_font.clone(),
                                        Color32::from_gray(30),
                                    );
                                }

                                let cur_y = self.responses[ri].current_y;

                                // Factor plot columns (zero gap between cells)
                                for (col_i, &fi) in vis_f.iter().enumerate() {
                                    let factor = &mut self.factors[fi];
                                    let curve = self.curves.get(ri).and_then(|row| row.get(fi));
                                    let (rect, resp_cell) =
                                        ui.allocate_exact_size(vec2(cell_w, cell_h), egui::Sense::click_and_drag());
                                    if !show_d && row_idx + 1 == vis_r.len() && col_i + 1 == vis_f.len() {
                                        resize_corner_rect = Some(Rect::from_min_max(
                                            pos2(rect.right() - 16.0, rect.bottom() - 16.0),
                                            rect.right_bottom(),
                                        ));
                                    }
                                    let p = ui.painter().with_clip_rect(ui.clip_rect().intersect(rect));
                                    let cell_bg = if self.colorize_profiler {
                                        let imp_v = self
                                            .importance
                                            .factors
                                            .iter()
                                            .position(|fnm| fnm == &factor.name)
                                            .and_then(|if_idx| {
                                                self.importance
                                                    .total
                                                    .get(ri)
                                                    .and_then(|row| row.get(if_idx))
                                                    .copied()
                                            })
                                            .unwrap_or(0.0)
                                            .clamp(0.0, 1.0) as f32;
                                        // White -> soft warm yellow -> soft coral-red heat tint
                                        let r_c = 255u8;
                                        let g_c = (255.0 - 75.0 * imp_v).round().clamp(170.0, 255.0) as u8;
                                        let b_c = (255.0 - 110.0 * imp_v).round().clamp(135.0, 255.0) as u8;
                                        Color32::from_rgb(r_c, g_c, b_c)
                                    } else {
                                        Color32::WHITE
                                    };
                                    p.rect_filled(rect, 0.0, cell_bg);
                                    let xlo = factor.view_low;
                                    let xhi = factor.view_high.max(xlo + 1e-9);
                                    if let Some(cv) = curve {
                                        if !cv.ys.is_empty() {
                                            let to_pt = |t: f64, y: f64| -> Pos2 {
                                                let px = rect.left() + 3.0 + (t as f32) * (rect.width() - 6.0);
                                                let py = rect.bottom() - 4.0 - (((y - ylo) / (yhi - ylo).max(1e-9)) as f32) * (rect.height() - 8.0);
                                                pos2(px, py)
                                            };
                                            let n = cv.ys.len();
                                            let ts: Vec<f64> = if factor.continuous && cv.xs.len() == n {
                                                cv.xs.iter().map(|&xv| (xv - xlo) / (xhi - xlo)).collect()
                                            } else if n <= 1 {
                                                vec![0.5]
                                            } else {
                                                (0..n).map(|k| k as f64 / (n - 1) as f64).collect()
                                            };
                                            if self.show_ci && cv.ci_low.len() == n && cv.ci_high.len() == n && n >= 2 {
                                                let band_fill = Color32::from_rgba_unmultiplied(150, 165, 190, 62);
                                                for k in 0..(n - 1) {
                                                    let quad = vec![
                                                        to_pt(ts[k], cv.ci_low[k]),
                                                        to_pt(ts[k + 1], cv.ci_low[k + 1]),
                                                        to_pt(ts[k + 1], cv.ci_high[k + 1]),
                                                        to_pt(ts[k], cv.ci_high[k]),
                                                    ];
                                                    p.add(egui::Shape::convex_polygon(quad, band_fill, Stroke::NONE));
                                                }
                                                let lo_pts: Vec<Pos2> = (0..n).map(|k| to_pt(ts[k], cv.ci_low[k])).collect();
                                                let hi_pts: Vec<Pos2> = (0..n).map(|k| to_pt(ts[k], cv.ci_high[k])).collect();
                                                p.add(egui::Shape::line(lo_pts, Stroke::new(0.8_f32, Color32::from_rgb(75, 118, 200))));
                                                p.add(egui::Shape::line(hi_pts, Stroke::new(0.8_f32, Color32::from_rgb(75, 118, 200))));
                                            }
                                            if n >= 2 {
                                                let pts: Vec<Pos2> = (0..n).map(|k| to_pt(ts[k], cv.ys[k])).collect();
                                                p.add(egui::Shape::line(pts, Stroke::new(1.3_f32, Color32::from_rgb(20, 22, 28))));
                                            }
                                            let cur_t = if factor.continuous {
                                                (factor.current - xlo) / (xhi - xlo)
                                            } else if !factor.levels.is_empty() {
                                                let idx = factor.levels.iter().position(|l| l == &factor.current_level).unwrap_or(0);
                                                if factor.levels.len() <= 1 { 0.5 } else { idx as f64 / (factor.levels.len() - 1) as f64 }
                                            } else {
                                                0.5
                                            };
                                            let dash_stroke = Stroke::new(0.9_f32, Color32::from_rgb(205, 42, 52));
                                            if (-0.02..=1.02).contains(&cur_t) {
                                                let vx = rect.left() + 3.0 + (cur_t as f32) * (rect.width() - 6.0);
                                                draw_dashed_line(&p, pos2(vx, rect.top()), pos2(vx, rect.bottom()), dash_stroke, 2.5, 2.5);
                                            }
                                            let hy = to_pt(cur_t, cur_y).y;
                                            if hy >= rect.top() && hy <= rect.bottom() {
                                                draw_dashed_line(&p, pos2(rect.left(), hy), pos2(rect.right(), hy), dash_stroke, 2.5, 2.5);
                                            }
                                        }
                                    }
                                    p.rect_stroke(rect, 0.0, Stroke::new(0.7_f32, Color32::from_gray(145)), egui::StrokeKind::Inside);

                                    let live_drag = resp_cell.dragged() && !self.pending && !busy;
                                    if (resp_cell.clicked() || live_drag || resp_cell.drag_stopped()) && !busy {
                                        if let Some(pointer) = resp_cell.interact_pointer_pos() {
                                            let in_resize_grip = !show_d
                                                && row_idx + 1 == vis_r.len()
                                                && col_i + 1 == vis_f.len()
                                                && pointer.x >= rect.right() - 16.0
                                                && pointer.y >= rect.bottom() - 16.0;
                                            if !in_resize_grip {
                                                let t = ((pointer.x - rect.left() - 3.0) / (rect.width() - 6.0)).clamp(0.0, 1.0) as f64;
                                                if factor.continuous {
                                                    let new_val = xlo + t * (xhi - xlo);
                                                    if (new_val - factor.current).abs() > 1e-12 || resp_cell.drag_stopped() {
                                                        factor.current = new_val;
                                                        changed = true;
                                                    }
                                                } else if !factor.levels.is_empty() {
                                                    let idx = ((t * (factor.levels.len() - 1) as f64).round() as usize)
                                                        .min(factor.levels.len() - 1);
                                                    if factor.current_level != factor.levels[idx] {
                                                        factor.current_level = factor.levels[idx].clone();
                                                        changed = true;
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Rightmost column: Desirability curve d(y) vs y
                                if show_d {
                                    let resp = &self.responses[ri];
                                    let (d_rect, _) = ui.allocate_exact_size(vec2(desir_w, cell_h), egui::Sense::hover());
                                    let dp = ui.painter().with_clip_rect(ui.clip_rect().intersect(d_rect));
                                    dp.rect_filled(d_rect, 0.0, Color32::WHITE);
                                    let to_dpt = |d_val: f64, y_val: f64| -> Pos2 {
                                        let px = d_rect.left() + 5.0 + (d_val.clamp(0.0, 1.0) as f32) * (d_rect.width() - 10.0);
                                        let py = d_rect.bottom() - 4.0 - (((y_val - ylo) / (yhi - ylo).max(1e-9)) as f32) * (d_rect.height() - 8.0);
                                        pos2(px, py)
                                    };
                                    let hy = to_dpt(0.0, cur_y).y;
                                    if hy >= d_rect.top() && hy <= d_rect.bottom() {
                                        draw_dashed_line(
                                            &dp,
                                            pos2(d_rect.left(), hy),
                                            pos2(d_rect.right(), hy),
                                            Stroke::new(0.8_f32, Color32::from_rgb(205, 42, 52)),
                                            2.5,
                                            2.5,
                                        );
                                    }
                                    let samples = 48usize;
                                    let pts: Vec<Pos2> = (0..=samples)
                                        .map(|k| {
                                            let yv = ylo + (yhi - ylo) * (k as f64 / samples as f64);
                                            to_dpt(eval_desirability(resp, yv), yv)
                                        })
                                        .collect();
                                    dp.add(egui::Shape::line(pts, Stroke::new(1.1_f32, Color32::from_gray(35))));
                                    if let Some(cpts) = desirability_control_points(resp) {
                                        for (dv, yv) in cpts {
                                            let pt = to_dpt(dv, yv);
                                            if pt.y >= d_rect.top() - 2.0 && pt.y <= d_rect.bottom() + 2.0 {
                                                let sq = Rect::from_center_size(pt, vec2(4.0, 4.0));
                                                dp.rect_filled(sq, 0.0, Color32::WHITE);
                                                dp.rect_stroke(sq, 0.0, Stroke::new(0.8_f32, Color32::from_gray(45)), egui::StrokeKind::Inside);
                                            }
                                        }
                                    }
                                    dp.rect_stroke(d_rect, 0.0, Stroke::new(0.7_f32, Color32::from_gray(145)), egui::StrokeKind::Inside);
                                }
                            });
                        }

                        // Bottom Desirability row: overall desirability D(x_fi) vs each factor
                        if show_d {
                            ui.horizontal(|ui| {
                                ui.spacing_mut().item_spacing = vec2(0.0, 0.0);

                                let (d_lbl_rect, _) = ui.allocate_exact_size(vec2(lbl_w, desir_row_h), egui::Sense::hover());
                                {
                                    let lp = ui.painter().with_clip_rect(ui.clip_rect().intersect(d_lbl_rect));
                                    let name_strip = Rect::from_min_max(
                                        d_lbl_rect.min,
                                        pos2(d_lbl_rect.left() + name_strip_w, d_lbl_rect.bottom()),
                                    );
                                    let val_strip = Rect::from_min_max(
                                        pos2(d_lbl_rect.left() + name_strip_w + 2.0, d_lbl_rect.top()),
                                        pos2(d_lbl_rect.right() - 2.0, d_lbl_rect.bottom()),
                                    );
                                    let mut d_job = egui::text::LayoutJob::simple(
                                        t("Desirability", "意愿").to_owned(),
                                        title_font.clone(),
                                        Color32::from_gray(25),
                                        (desir_row_h - 4.0).max(28.0),
                                    );
                                    d_job.halign = egui::Align::Center;
                                    let g_t = lp.layout_job(d_job);
                                    let name_pos = name_strip.center() - g_t.rect.center().to_vec2();
                                    lp.add(
                                        egui::epaint::TextShape::new(name_pos, g_t, Color32::from_gray(25))
                                            .with_angle_and_anchor(-std::f32::consts::FRAC_PI_2, egui::Align2::CENTER_CENTER),
                                    );
                                    let g_v = lp.layout_no_wrap(
                                        format!("{:.6}", self.overall_desirability),
                                        val_font.clone(),
                                        Color32::from_gray(25),
                                    );
                                    lp.galley(
                                        pos2(val_strip.left() + 2.0, val_strip.center().y - g_v.size().y * 0.5),
                                        g_v,
                                        Color32::from_gray(25),
                                    );
                                }

                                let (dy_rect, _) = ui.allocate_exact_size(vec2(yaxis_w, desir_row_h), egui::Sense::hover());
                                let dyp = ui.painter();
                                draw_dashed_line(dyp, pos2(d_lbl_rect.left(), d_lbl_rect.top()), pos2(dy_rect.right(), d_lbl_rect.top()), sep_stroke, 2.5, 2.5);
                                draw_dashed_line(dyp, pos2(d_lbl_rect.left(), d_lbl_rect.bottom()), pos2(dy_rect.right(), d_lbl_rect.bottom()), sep_stroke, 2.5, 2.5);
                                for tv in [0.0_f64, 0.5, 1.0] {
                                    let py = dy_rect.bottom() - 4.0 - (tv as f32) * (dy_rect.height() - 8.0);
                                    dyp.line_segment(
                                        [pos2(dy_rect.right() - 4.0, py), pos2(dy_rect.right(), py)],
                                        Stroke::new(0.8_f32, Color32::from_gray(90)),
                                    );
                                    dyp.text(
                                        pos2(dy_rect.right() - 5.0, py),
                                        egui::Align2::RIGHT_CENTER,
                                        fmt_tick(tv),
                                        tick_font.clone(),
                                        Color32::from_gray(30),
                                    );
                                }

                                for &fi in &vis_f {
                                    let factor = &mut self.factors[fi];
                                    let (rect, resp_cell) =
                                        ui.allocate_exact_size(vec2(cell_w, desir_row_h), egui::Sense::click_and_drag());
                                    let p = ui.painter().with_clip_rect(ui.clip_rect().intersect(rect));
                                    p.rect_filled(rect, 0.0, Color32::WHITE);
                                    let xlo = factor.view_low;
                                    let xhi = factor.view_high.max(xlo + 1e-9);
                                    let n_pts = vis_r
                                        .iter()
                                        .filter_map(|&ri| self.curves.get(ri).and_then(|r| r.get(fi)))
                                        .map(|cv| cv.ys.len())
                                        .min()
                                        .unwrap_or(0);
                                    let to_pt = |t: f64, d_val: f64| -> Pos2 {
                                        let px = rect.left() + 3.0 + (t as f32) * (rect.width() - 6.0);
                                        let py = rect.bottom() - 4.0 - (d_val.clamp(0.0, 1.0) as f32) * (rect.height() - 8.0);
                                        pos2(px, py)
                                    };
                                    if n_pts >= 2 {
                                        let ref_cv = self.curves.get(vis_r[0]).and_then(|r| r.get(fi));
                                        let ts: Vec<f64> = if let Some(cv) = ref_cv {
                                            if factor.continuous && cv.xs.len() == n_pts {
                                                cv.xs.iter().map(|&xv| (xv - xlo) / (xhi - xlo)).collect()
                                            } else {
                                                (0..n_pts).map(|k| k as f64 / (n_pts - 1) as f64).collect()
                                            }
                                        } else {
                                            (0..n_pts).map(|k| k as f64 / (n_pts - 1) as f64).collect()
                                        };
                                        let mut pts = Vec::with_capacity(n_pts);
                                        for k in 0..n_pts {
                                            let mut w_sum = 0.0_f64;
                                            let mut log_sum = 0.0_f64;
                                            for (ri, r) in self.responses.iter().enumerate() {
                                                if r.goal == "none" || r.importance <= 0.0 { continue; }
                                                if let Some(cv) = self.curves.get(ri).and_then(|row| row.get(fi)) {
                                                    if let Some(&yv) = cv.ys.get(k) {
                                                        let dv = eval_desirability(r, yv);
                                                        if dv.is_finite() {
                                                            log_sum += r.importance * dv.max(1e-300).ln();
                                                            w_sum += r.importance;
                                                        }
                                                    }
                                                }
                                            }
                                            let od = if w_sum > 0.0 { (log_sum / w_sum).exp() } else { 0.0 };
                                            pts.push(to_pt(ts[k], od));
                                        }
                                        p.add(egui::Shape::line(pts, Stroke::new(1.2_f32, Color32::from_rgb(20, 22, 28))));
                                    }
                                    let cur_t = if factor.continuous {
                                        (factor.current - xlo) / (xhi - xlo)
                                    } else if !factor.levels.is_empty() {
                                        let idx = factor.levels.iter().position(|l| l == &factor.current_level).unwrap_or(0);
                                        if factor.levels.len() <= 1 { 0.5 } else { idx as f64 / (factor.levels.len() - 1) as f64 }
                                    } else {
                                        0.5
                                    };
                                    let dash_stroke = Stroke::new(0.9_f32, Color32::from_rgb(205, 42, 52));
                                    if (-0.02..=1.02).contains(&cur_t) {
                                        let vx = rect.left() + 3.0 + (cur_t as f32) * (rect.width() - 6.0);
                                        draw_dashed_line(&p, pos2(vx, rect.top()), pos2(vx, rect.bottom()), dash_stroke, 2.5, 2.5);
                                    }
                                    let hy = to_pt(cur_t, self.overall_desirability).y;
                                    draw_dashed_line(&p, pos2(rect.left(), hy), pos2(rect.right(), hy), dash_stroke, 2.5, 2.5);
                                    p.rect_stroke(rect, 0.0, Stroke::new(0.7_f32, Color32::from_gray(145)), egui::StrokeKind::Inside);

                                    let live_drag = resp_cell.dragged() && !self.pending && !busy;
                                    if (resp_cell.clicked() || live_drag || resp_cell.drag_stopped()) && !busy {
                                        if let Some(pointer) = resp_cell.interact_pointer_pos() {
                                            let t = ((pointer.x - rect.left() - 3.0) / (rect.width() - 6.0)).clamp(0.0, 1.0) as f64;
                                            if factor.continuous {
                                                let new_val = xlo + t * (xhi - xlo);
                                                if (new_val - factor.current).abs() > 1e-12 || resp_cell.drag_stopped() {
                                                    factor.current = new_val;
                                                    changed = true;
                                                }
                                            } else if !factor.levels.is_empty() {
                                                let idx = ((t * (factor.levels.len() - 1) as f64).round() as usize)
                                                    .min(factor.levels.len() - 1);
                                                if factor.current_level != factor.levels[idx] {
                                                    factor.current_level = factor.levels[idx].clone();
                                                    changed = true;
                                                }
                                            }
                                        }
                                    }
                                }

                                // Bottom-right blank corner under the Desirability curve column (also hosts resize grip)
                                let (corner_rect, _) = ui.allocate_exact_size(vec2(desir_w, desir_row_h), egui::Sense::hover());
                                ui.painter().rect_stroke(corner_rect, 0.0, Stroke::new(0.6_f32, Color32::from_gray(195)), egui::StrokeKind::Inside);
                                resize_corner_rect = Some(Rect::from_min_max(
                                    pos2((corner_rect.right() - 18.0).max(corner_rect.left()), (corner_rect.bottom() - 18.0).max(corner_rect.top())),
                                    corner_rect.right_bottom(),
                                ));
                            });
                        }

                        // Interactive bottom-right corner resize handle for the entire Profiler matrix
                        if let Some(grip_rect) = resize_corner_rect {
                            let grip_resp = ui.interact(
                                grip_rect,
                                ui.id().with("prof_matrix_resize_grip"),
                                egui::Sense::click_and_drag(),
                            );
                            if grip_resp.hovered() || grip_resp.dragged() {
                                ui.ctx().set_cursor_icon(egui::CursorIcon::ResizeNwSe);
                            }
                            if grip_resp.dragged_by(egui::PointerButton::Primary) {
                                let d = grip_resp.drag_delta();
                                let n_cols = (vis_f.len() as f32) + if show_d { 0.72 } else { 0.0 };
                                let n_rows = (vis_r.len() as f32) + if show_d { 0.90 } else { 0.0 };
                                if n_cols > 0.0 && n_rows > 0.0 {
                                    self.profiler_cell_w = Some((cell_w + d.x / n_cols).clamp(44.0, 240.0));
                                    self.profiler_cell_h = Some((cell_h + d.y / n_rows).clamp(36.0, 160.0));
                                }
                            }
                            if grip_resp.double_clicked() {
                                self.profiler_cell_w = None;
                                self.profiler_cell_h = None;
                            }
                            let gp = ui.painter();
                            let grip_col = if grip_resp.hovered() || grip_resp.dragged() {
                                Color32::from_rgb(65, 115, 200)
                            } else {
                                Color32::from_gray(150)
                            };
                            for k in 0..3 {
                                let off = 3.0 + k as f32 * 4.0;
                                gp.line_segment(
                                    [
                                        pos2(grip_rect.right() - off, grip_rect.bottom() - 1.5),
                                        pos2(grip_rect.right() - 1.5, grip_rect.bottom() - off),
                                    ],
                                    Stroke::new(1.1_f32, grip_col),
                                );
                            }
                            grip_resp.on_hover_text(t(
                                "Drag to resize Profiler · Double-click to reset size",
                                "拖动右下角放大/缩小刻画器 · 双击恢复默认大小",
                            ));
                        }

                        // Footer row: exact (lbl_w + yaxis_w) spacer + rotated/horizontal X ticks + red setting + factor name
                        ui.horizontal_top(|ui| {
                            ui.spacing_mut().item_spacing = vec2(0.0, 0.0);
                            ui.add_space(lbl_w + yaxis_w);
                            for (col_idx, &fi) in vis_f.iter().enumerate() {
                                let f = &mut self.factors[fi];
                                let col_rect = ui
                                    .allocate_ui_with_layout(
                                        vec2(cell_w, footer_h),
                                        egui::Layout::top_down(egui::Align::Center),
                                        |ui| {
                                            ui.spacing_mut().item_spacing.y = 2.0;
                                            if f.continuous {
                                                let (x_rect, _) = ui.allocate_exact_size(vec2(cell_w, xtick_h), egui::Sense::hover());
                                                let mut xr = (f.view_low, f.view_high);
                                                if interact_x_axis(ui, x_rect, ui.id().with(("prof_xaxis", fi)), &mut xr, (f.low, f.high)) {
                                                    f.view_low = xr.0;
                                                    f.view_high = xr.1;
                                                    changed = true;
                                                }
                                                let x_ticks = nice_ticks(f.view_low, f.view_high, if cell_w < 84.0 { 3 } else { 5 });
                                                let xp = ui.painter();
                                                let xspan = (f.view_high - f.view_low).max(1e-9);
                                                for &tv in &x_ticks {
                                                    let frac = ((tv - f.view_low) / xspan) as f32;
                                                    if !(-0.01..=1.01).contains(&frac) { continue; }
                                                    let px = x_rect.left() + 3.0 + frac * (x_rect.width() - 6.0);
                                                    xp.line_segment(
                                                        [pos2(px, x_rect.top()), pos2(px, x_rect.top() + 3.5)],
                                                        Stroke::new(0.8_f32, Color32::from_gray(90)),
                                                    );
                                                    if rotate_xticks {
                                                        let g = xp.layout_no_wrap(fmt_tick(tv), tick_font.clone(), Color32::from_gray(30));
                                                        let center = pos2(px, x_rect.top() + 5.0 + g.size().x * 0.5);
                                                        let pos = center - g.size() * 0.5;
                                                        xp.add(
                                                            egui::epaint::TextShape::new(pos, g, Color32::from_gray(30))
                                                                .with_angle_and_anchor(-std::f32::consts::FRAC_PI_2, egui::Align2::CENTER_CENTER),
                                                        );
                                                    } else {
                                                        let align = if frac < 0.08 {
                                                            egui::Align2::LEFT_TOP
                                                        } else if frac > 0.92 {
                                                            egui::Align2::RIGHT_TOP
                                                        } else {
                                                            egui::Align2::CENTER_TOP
                                                        };
                                                        xp.text(
                                                            pos2(px, x_rect.top() + 5.0),
                                                            align,
                                                            fmt_tick(tv),
                                                            tick_font.clone(),
                                                            Color32::from_gray(30),
                                                        );
                                                    }
                                                }
                                                ui.scope(|ui| {
                                                    ui.visuals_mut().override_text_color = Some(Color32::from_rgb(196, 38, 52));
                                                    let r = ui.add_sized(
                                                        vec2((cell_w - 6.0).max(34.0), 17.0),
                                                        egui::DragValue::new(&mut f.current)
                                                            .range(f.view_low.min(f.low)..=f.view_high.max(f.high))
                                                            .speed((f.view_high - f.view_low).abs().max(1e-3) / 200.0)
                                                            .max_decimals(4),
                                                    );
                                                    if r.changed() {
                                                        changed = true;
                                                    }
                                                });
                                                ui.add(
                                                    egui::Label::new(
                                                        egui::RichText::new(&f.name).font(title_font.clone()).color(Color32::from_gray(20)),
                                                    )
                                                    .wrap(),
                                                );
                                            } else {
                                                ui.add_space(4.0);
                                                egui::ComboBox::from_id_salt(("prof_lvl", fi))
                                                    .width((cell_w - 8.0).max(38.0))
                                                    .selected_text(&f.current_level)
                                                    .show_ui(ui, |ui| {
                                                        for lv in &f.levels {
                                                            if ui.selectable_label(&f.current_level == lv, lv).clicked() {
                                                                f.current_level = lv.clone();
                                                                changed = true;
                                                            }
                                                        }
                                                    });
                                                ui.add(
                                                    egui::Label::new(
                                                        egui::RichText::new(&f.name).font(title_font.clone()).color(Color32::from_gray(20)),
                                                    )
                                                    .wrap(),
                                                );
                                            }
                                        },
                                    )
                                    .response
                                    .rect;
                                let fp = ui.painter();
                                draw_dashed_line(fp, pos2(col_rect.left(), col_rect.top()), pos2(col_rect.left(), col_rect.bottom()), sep_stroke, 2.5, 2.5);
                                if col_idx + 1 == vis_f.len() && !show_d {
                                    draw_dashed_line(fp, pos2(col_rect.right(), col_rect.top()), pos2(col_rect.right(), col_rect.bottom()), sep_stroke, 2.5, 2.5);
                                }
                            }
                            if show_d {
                                let rotate_dticks = rotate_xticks || desir_w < 118.0;
                                let d_xtick_h = if rotate_dticks { 28.0_f32 } else { 20.0_f32 };
                                let d_footer_h = footer_h.max(d_xtick_h + 44.0);
                                let (dx_rect, _) = ui.allocate_exact_size(vec2(desir_w, d_footer_h), egui::Sense::hover());
                                let dxp = ui.painter();
                                draw_dashed_line(dxp, pos2(dx_rect.left(), dx_rect.top()), pos2(dx_rect.left(), dx_rect.bottom()), sep_stroke, 2.5, 2.5);
                                draw_dashed_line(dxp, pos2(dx_rect.right(), dx_rect.top()), pos2(dx_rect.right(), dx_rect.bottom()), sep_stroke, 2.5, 2.5);
                                // Minor ticks at 0.125, 0.375, 0.625, 0.875
                                for mtv in [0.125_f64, 0.375, 0.625, 0.875] {
                                    let px = dx_rect.left() + 5.0 + (mtv as f32) * (dx_rect.width() - 10.0);
                                    dxp.line_segment(
                                        [pos2(px, dx_rect.top()), pos2(px, dx_rect.top() + 2.0)],
                                        Stroke::new(0.7_f32, Color32::from_gray(135)),
                                    );
                                }
                                // Major ticks at 0, 0.25, 0.5, 0.75, 1
                                for tv in [0.0_f64, 0.25, 0.5, 0.75, 1.0] {
                                    let px = dx_rect.left() + 5.0 + (tv as f32) * (dx_rect.width() - 10.0);
                                    dxp.line_segment(
                                        [pos2(px, dx_rect.top()), pos2(px, dx_rect.top() + 4.0)],
                                        Stroke::new(0.8_f32, Color32::from_gray(90)),
                                    );
                                    if rotate_dticks {
                                        let g = dxp.layout_no_wrap(fmt_tick(tv), tick_font.clone(), Color32::from_gray(30));
                                        let center = pos2(px, dx_rect.top() + 5.0 + g.size().x * 0.5);
                                        let pos = center - g.size() * 0.5;
                                        dxp.add(
                                            egui::epaint::TextShape::new(pos, g, Color32::from_gray(30))
                                                .with_angle_and_anchor(-std::f32::consts::FRAC_PI_2, egui::Align2::CENTER_CENTER),
                                        );
                                    } else {
                                        let align = if tv <= 0.01 {
                                            egui::Align2::LEFT_TOP
                                        } else if tv >= 0.99 {
                                            egui::Align2::RIGHT_TOP
                                        } else {
                                            egui::Align2::CENTER_TOP
                                        };
                                        dxp.text(
                                            pos2(px, dx_rect.top() + 5.0),
                                            align,
                                            fmt_tick(tv),
                                            tick_font.clone(),
                                            Color32::from_gray(30),
                                        );
                                    }
                                }
                                dxp.text(
                                    pos2(dx_rect.center().x, dx_rect.top() + d_xtick_h + 24.0),
                                    egui::Align2::CENTER_CENTER,
                                    t("Desirability", "意愿"),
                                    title_font.clone(),
                                    Color32::from_gray(20),
                                );
                            }
                        });
                    });
                });

                if self.show_importance && !self.importance.factors.is_empty() {
                    ui.add_space(6.0);
                    let vi_id = ui.make_persistent_id("sls_var_importance");
                    let mut vi_state = egui::collapsing_header::CollapsingState::load_with_default_open(
                        ui.ctx(),
                        vi_id,
                        true,
                    );
                    let mut reorder_mode: Option<bool> = None; // Some(true)=main, Some(false)=total
                    let vi_hdr = show_outline_menu_header(
                        ui,
                        &mut vi_state,
                        t(
                            "Variable Importance: Independent Uniform Inputs",
                            "变量重要性：独立均匀输入",
                        ),
                        |ui| {
                            if ui
                                .button(t(
                                    "Reorder factors by main effect importance",
                                    "按主效应重要性重排因子",
                                ))
                                .clicked()
                            {
                                reorder_mode = Some(true);
                                ui.close();
                            }
                            if ui
                                .button(t(
                                    "Reorder factors by total importance",
                                    "按总效应重要性重排因子",
                                ))
                                .clicked()
                            {
                                reorder_mode = Some(false);
                                ui.close();
                            }
                            ui.separator();
                            if ui
                                .checkbox(
                                    &mut self.colorize_profiler,
                                    t("Colorize Profiler", "按重要性着色刻画器"),
                                )
                                .clicked()
                            {
                                ui.close();
                            }
                        },
                    );
                    vi_state.show_body_indented(&vi_hdr, ui, |ui| {
                        let render_vi_table = |ui: &mut Ui, grid_id: (&str, usize), factors: &[String], main: &[f64], total: &[f64]| {
                            let label_bg = if ui.visuals().dark_mode { Color32::from_gray(48) } else { Color32::from_gray(236) };
                            let mut ord: Vec<usize> = (0..factors.len()).collect();
                            ord.sort_by(|&a, &b| {
                                let ta = total.get(a).copied().unwrap_or(0.0);
                                let tb = total.get(b).copied().unwrap_or(0.0);
                                tb.total_cmp(&ta)
                            });
                            let col_w = factors
                                .iter()
                                .map(|s| s.chars().count() as f32 * 7.2)
                                .fold(54.0_f32, f32::max)
                                .clamp(54.0, 140.0);
                            egui::Grid::new(grid_id).spacing([0.0, 0.0]).show(ui, |ui| {
                                for (txt, w) in [
                                    (t("Column", "列"), col_w),
                                    (t("Main Effect", "主效应"), 68.0),
                                    (t("Total Effect", "总效应"), 68.0),
                                    (".2  .4  .6  .8", 88.0),
                                ] {
                                    egui::Frame::NONE
                                        .fill(label_bg)
                                        .inner_margin(egui::Margin::symmetric(5, 3))
                                        .show(ui, |ui| {
                                            ui.set_width(w);
                                            ui.vertical_centered(|ui| {
                                                ui.strong(txt);
                                            });
                                        });
                                }
                                ui.end_row();
                                for idx in ord {
                                    let fname = &factors[idx];
                                    let m = main.get(idx).copied().unwrap_or(0.0).clamp(0.0, 1.0);
                                    let tot = total.get(idx).copied().unwrap_or(0.0).clamp(0.0, 1.0);
                                    egui::Frame::NONE
                                        .fill(label_bg)
                                        .inner_margin(egui::Margin::symmetric(5, 2))
                                        .show(ui, |ui| {
                                            ui.set_width(col_w);
                                            ui.label(fname);
                                        });
                                    for val in [m, tot] {
                                        egui::Frame::NONE
                                            .inner_margin(egui::Margin::symmetric(5, 2))
                                            .show(ui, |ui| {
                                                ui.set_width(68.0);
                                                ui.vertical_centered(|ui| {
                                                    ui.label(format!("{val:.3}"));
                                                });
                                            });
                                    }
                                    egui::Frame::NONE
                                        .inner_margin(egui::Margin::symmetric(4, 1))
                                        .show(ui, |ui| {
                                            let (bar_rect, _) = ui.allocate_exact_size(vec2(88.0, 16.0), egui::Sense::hover());
                                            let bp = ui.painter();
                                            bp.rect_filled(bar_rect, 0.0, Color32::WHITE);
                                            for frac in [0.2_f32, 0.4, 0.6, 0.8] {
                                                let gx = bar_rect.left() + frac * bar_rect.width();
                                                bp.line_segment(
                                                    [pos2(gx, bar_rect.top()), pos2(gx, bar_rect.bottom())],
                                                    Stroke::new(0.6_f32, Color32::from_gray(225)),
                                                );
                                            }
                                            let tot_w = (tot as f32) * bar_rect.width();
                                            if tot_w > 0.5 {
                                                let r_tot = Rect::from_min_size(
                                                    bar_rect.min + vec2(0.0, 2.0),
                                                    vec2(tot_w, bar_rect.height() - 4.0),
                                                );
                                                bp.rect_filled(r_tot, 0.0, Color32::from_gray(218));
                                                bp.rect_stroke(r_tot, 0.0, Stroke::new(0.6_f32, Color32::from_gray(155)), egui::StrokeKind::Inside);
                                            }
                                            let main_w = (m as f32) * bar_rect.width();
                                            if main_w > 0.5 {
                                                let r_main = Rect::from_min_size(
                                                    bar_rect.min + vec2(0.0, 2.0),
                                                    vec2(main_w, bar_rect.height() - 4.0),
                                                );
                                                bp.rect_filled(r_main, 0.0, Color32::from_rgb(176, 176, 168));
                                                bp.rect_stroke(r_main, 0.0, Stroke::new(0.6_f32, Color32::from_gray(120)), egui::StrokeKind::Inside);
                                            }
                                        });
                                    ui.end_row();
                                }
                            });
                        };

                        egui::CollapsingHeader::new(t("Summary Report", "汇总报表"))
                            .id_salt("sls_vi_summary")
                            .default_open(true)
                            .show(ui, |ui| {
                                egui::CollapsingHeader::new(t("Overall", "综合"))
                                    .id_salt("sls_vi_overall")
                                    .default_open(true)
                                    .show(ui, |ui| {
                                        render_vi_table(
                                            ui,
                                            ("sls_vi_tbl", 0),
                                            &self.importance.factors,
                                            &self.importance.overall_main,
                                            &self.importance.overall_total,
                                        );
                                    });
                                for (r, rname) in self.importance.responses.iter().enumerate() {
                                    let main_row = self.importance.main.get(r).map(Vec::as_slice).unwrap_or(&[]);
                                    let tot_row = self.importance.total.get(r).map(Vec::as_slice).unwrap_or(&[]);
                                    egui::CollapsingHeader::new(rname)
                                        .id_salt(("sls_vi_resp", r))
                                        .default_open(r == 0)
                                        .show(ui, |ui| {
                                            render_vi_table(
                                                ui,
                                                ("sls_vi_tbl", r + 1),
                                                &self.importance.factors,
                                                main_row,
                                                tot_row,
                                            );
                                        });
                                }
                            });

                        if !self.importance.marginal_means.is_empty() && !self.importance.marginal_xs.is_empty() {
                            let mm_id = ui.make_persistent_id("sls_vi_marginal_plots");
                            let mut mm_state = egui::collapsing_header::CollapsingState::load_with_default_open(
                                ui.ctx(),
                                mm_id,
                                false,
                            );
                            let mm_hdr = show_outline_menu_header(
                                ui,
                                &mut mm_state,
                                t("Marginal Model Plots", "边际模型图"),
                                |ui| {
                                    ui.checkbox(
                                        &mut self.marginal_show_estimate,
                                        t("Estimate", "估计值"),
                                    );
                                    ui.checkbox(
                                        &mut self.marginal_show_band,
                                        t("Confidence Interval", "置信区间"),
                                    );
                                    ui.checkbox(
                                        &mut self.marginal_show_data,
                                        t("Data", "数据点"),
                                    );
                                    ui.separator();
                                    ui.checkbox(
                                        &mut self.marginal_sync_y,
                                        t("Sync Y Scales with Profiler", "与刻画器同步纵坐标范围"),
                                    );
                                },
                            );
                            mm_state.show_body_indented(&mm_hdr, ui, |ui| {
                                    let mut f_ord: Vec<usize> = (0..self.importance.factors.len()).collect();
                                    f_ord.sort_by(|&a, &b| {
                                        let ta = self.importance.overall_total.get(a).copied().unwrap_or(0.0);
                                        let tb = self.importance.overall_total.get(b).copied().unwrap_or(0.0);
                                        tb.total_cmp(&ta)
                                    });
                                    let m_cell_w = cell_w.clamp(68.0, 92.0);
                                    let m_cell_h = cell_h.clamp(58.0, 76.0);
                                    let m_lbl_w = 38.0_f32;
                                    let m_lbl_font = bold_font(ui, 9.0);
                                    let m_xtick_h = 26.0_f32;

                                    // Precompute per-response Y bounds (synced with Profiler response limits/range by default)
                                    let mut row_bounds: Vec<(f64, f64)> = Vec::with_capacity(self.importance.responses.len());
                                    let mut max_m_ytick_w = 18.0_f32;
                                    for (ri, rname) in self.importance.responses.iter().enumerate() {
                                        let mut ylo = f64::INFINITY;
                                        let mut yhi = f64::NEG_INFINITY;
                                        if self.marginal_sync_y {
                                            if let Some(p_ri) = self.responses.iter().position(|r| &r.name == rname) {
                                                let r_ref = &self.responses[p_ri];
                                                let (p_lo, p_hi) = r_ref.y_view.unwrap_or_else(|| self.auto_y_bounds(p_ri, &vis_f));
                                                ylo = ylo.min(p_lo);
                                                yhi = yhi.max(p_hi);
                                                if r_ref.lower.is_finite() && r_ref.upper.is_finite() && r_ref.upper > r_ref.lower {
                                                    ylo = ylo.min(r_ref.lower);
                                                    yhi = yhi.max(r_ref.upper);
                                                }
                                            }
                                        }
                                        if let Some(r_means) = self.importance.marginal_means.get(ri) {
                                            let r_sds = self.importance.marginal_sds.get(ri);
                                            for &fi in &f_ord {
                                                if let Some(ms) = r_means.get(fi) {
                                                    let sds = r_sds.and_then(|v| v.get(fi));
                                                    for (k, &mv) in ms.iter().enumerate() {
                                                        let sd = if self.marginal_show_band {
                                                            sds.and_then(|s| s.get(k)).copied().unwrap_or(0.0)
                                                        } else {
                                                            0.0
                                                        };
                                                        if mv.is_finite() {
                                                            ylo = ylo.min(mv - sd);
                                                            yhi = yhi.max(mv + sd);
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                        if !(ylo.is_finite() && yhi.is_finite()) {
                                            ylo = 0.0;
                                            yhi = 1.0;
                                        }
                                        let span = (yhi - ylo).abs().max(1e-6);
                                        ylo -= 0.06 * span;
                                        yhi += 0.06 * span;
                                        for &tv in &nice_ticks(ylo, yhi, 3) {
                                            let tw = ui
                                                .painter()
                                                .layout_no_wrap(fmt_tick(tv), tick_font.clone(), Color32::BLACK)
                                                .size()
                                                .x;
                                            max_m_ytick_w = max_m_ytick_w.max(tw);
                                        }
                                        row_bounds.push((ylo, yhi));
                                    }
                                    let m_yaxis_w = (max_m_ytick_w + 8.0).clamp(28.0, 48.0);

                                    egui::ScrollArea::horizontal().id_salt("sls_marginal_hscroll").show(ui, |ui| {
                                        ui.vertical(|ui| {
                                            ui.spacing_mut().item_spacing = vec2(0.0, 0.0);
                                            for (ri, rname) in self.importance.responses.iter().enumerate() {
                                                let Some(r_means) = self.importance.marginal_means.get(ri) else { continue; };
                                                let r_sds = self.importance.marginal_sds.get(ri);
                                                let (ylo, yhi) = row_bounds[ri];

                                                ui.horizontal(|ui| {
                                                    ui.spacing_mut().item_spacing = vec2(0.0, 0.0);
                                                    let (rl_rect, _) = ui.allocate_exact_size(vec2(m_lbl_w, m_cell_h), egui::Sense::hover());
                                                    {
                                                        let lp = ui.painter().with_clip_rect(ui.clip_rect().intersect(rl_rect));
                                                        let mut job = egui::text::LayoutJob::simple(
                                                            rname.clone(),
                                                            m_lbl_font.clone(),
                                                            Color32::from_gray(25),
                                                            (m_cell_h - 4.0).max(32.0),
                                                        );
                                                        job.halign = egui::Align::Center;
                                                        let g = lp.layout_job(job);
                                                        // Hug the right side of rl_rect so the rotated label sits snug next to Y ticks
                                                        let center = pos2(
                                                            (rl_rect.right() - g.size().y * 0.5 - 1.0).max(rl_rect.center().x),
                                                            rl_rect.center().y,
                                                        );
                                                        let pos = center - g.rect.center().to_vec2();
                                                        lp.add(
                                                            egui::epaint::TextShape::new(pos, g, Color32::from_gray(25))
                                                                .with_angle_and_anchor(-std::f32::consts::FRAC_PI_2, egui::Align2::CENTER_CENTER),
                                                        );
                                                    }
                                                    let (my_rect, _) = ui.allocate_exact_size(vec2(m_yaxis_w, m_cell_h), egui::Sense::hover());
                                                    let myp = ui.painter();
                                                    for &tv in &nice_ticks(ylo, yhi, 3) {
                                                        let frac = ((tv - ylo) / (yhi - ylo).max(1e-9)) as f32;
                                                        if !(-0.01..=1.01).contains(&frac) { continue; }
                                                        let py = my_rect.bottom() - 4.0 - frac * (my_rect.height() - 8.0);
                                                        myp.line_segment(
                                                            [pos2(my_rect.right() - 3.5, py), pos2(my_rect.right(), py)],
                                                            Stroke::new(0.8_f32, Color32::from_gray(90)),
                                                        );
                                                        myp.text(
                                                            pos2(my_rect.right() - 4.5, py),
                                                            egui::Align2::RIGHT_CENTER,
                                                            fmt_tick(tv),
                                                            tick_font.clone(),
                                                            Color32::from_gray(30),
                                                        );
                                                    }
                                                    for &fi in &f_ord {
                                                        let (crect, _) = ui.allocate_exact_size(vec2(m_cell_w, m_cell_h), egui::Sense::hover());
                                                        let p = ui.painter().with_clip_rect(ui.clip_rect().intersect(crect));
                                                        p.rect_filled(crect, 0.0, Color32::WHITE);
                                                        if let (Some(xs), Some(ms)) = (self.importance.marginal_xs.get(fi), r_means.get(fi)) {
                                                            let n = xs.len().min(ms.len());
                                                            if n >= 2 {
                                                                let x0 = xs[0];
                                                                let x1 = xs[n - 1].max(x0 + 1e-9);
                                                                let to_pt = |xv: f64, yv: f64| -> Pos2 {
                                                                    let tx = ((xv - x0) / (x1 - x0)) as f32;
                                                                    let ty = ((yv - ylo) / (yhi - ylo).max(1e-9)) as f32;
                                                                    pos2(
                                                                        crect.left() + 3.0 + tx * (crect.width() - 6.0),
                                                                        crect.bottom() - 4.0 - ty * (crect.height() - 8.0),
                                                                    )
                                                                };
                                                                if self.marginal_show_band {
                                                                    if let Some(sds) = r_sds.and_then(|v| v.get(fi)) {
                                                                        if sds.len() >= n {
                                                                            let band_col = Color32::from_rgba_unmultiplied(165, 165, 165, 115);
                                                                            for k in 0..(n - 1) {
                                                                                let quad = vec![
                                                                                    to_pt(xs[k], ms[k] - sds[k]),
                                                                                    to_pt(xs[k + 1], ms[k + 1] - sds[k + 1]),
                                                                                    to_pt(xs[k + 1], ms[k + 1] + sds[k + 1]),
                                                                                    to_pt(xs[k], ms[k] + sds[k]),
                                                                                ];
                                                                                p.add(egui::Shape::convex_polygon(quad, band_col, Stroke::NONE));
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                                if self.marginal_show_data {
                                                                    if let (Some(dxs), Some(dys)) = (
                                                                        self.importance.marginal_data_xs.get(fi),
                                                                        self.importance.marginal_data_ys.get(ri),
                                                                    ) {
                                                                        let n_rows = dxs.len().min(dys.len());
                                                                        for row_i in 0..n_rows {
                                                                            if self.importance.marginal_data_hidden.get(row_i).copied().unwrap_or(false) {
                                                                                continue;
                                                                            }
                                                                            let xv = dxs[row_i];
                                                                            let yv = dys[row_i];
                                                                            if !(xv.is_finite() && yv.is_finite()) {
                                                                                continue;
                                                                            }
                                                                            let pt = to_pt(xv, yv);
                                                                            let col_code = self.importance.marginal_data_colors.get(row_i).copied().unwrap_or(0);
                                                                            let mk_code = self.importance.marginal_data_markers.get(row_i).copied().unwrap_or(0);
                                                                            let col = match col_code {
                                                                                2 => Color32::from_rgb(208, 42, 42),
                                                                                3 => Color32::from_rgb(40, 148, 68),
                                                                                4 => Color32::from_rgb(42, 108, 210),
                                                                                5 => Color32::from_rgb(220, 128, 24),
                                                                                _ => Color32::from_gray(25),
                                                                            };
                                                                            if mk_code == 9 {
                                                                                let r_s = 3.2_f32;
                                                                                let st = Stroke::new(1.0_f32, col);
                                                                                p.line_segment([pt + vec2(0.0, -r_s), pt + vec2(0.0, r_s)], st);
                                                                                p.line_segment([pt + vec2(-r_s * 0.866, -r_s * 0.5), pt + vec2(r_s * 0.866, r_s * 0.5)], st);
                                                                                p.line_segment([pt + vec2(-r_s * 0.866, r_s * 0.5), pt + vec2(r_s * 0.866, -r_s * 0.5)], st);
                                                                            } else {
                                                                                p.circle_filled(pt, 1.8, col);
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                                if self.marginal_show_estimate {
                                                                    let pts: Vec<Pos2> = (0..n).map(|k| to_pt(xs[k], ms[k])).collect();
                                                                    p.add(egui::Shape::line(pts, Stroke::new(1.1_f32, Color32::from_gray(25))));
                                                                }
                                                            }
                                                        }
                                                        p.rect_stroke(crect, 0.0, Stroke::new(0.7_f32, Color32::from_gray(155)), egui::StrokeKind::Inside);
                                                    }
                                                });
                                            }
                                            // Bottom X ticks & factor names ordered by importance
                                            ui.horizontal_top(|ui| {
                                                ui.spacing_mut().item_spacing = vec2(0.0, 0.0);
                                                ui.add_space(m_lbl_w + m_yaxis_w);
                                                for &fi in &f_ord {
                                                    let (fx_rect, _) = ui.allocate_exact_size(vec2(m_cell_w, m_xtick_h + 18.0), egui::Sense::hover());
                                                    let xp = ui.painter();
                                                    if let Some(xs) = self.importance.marginal_xs.get(fi) {
                                                        if xs.len() >= 2 {
                                                            let x0 = xs[0];
                                                            let x1 = xs[xs.len() - 1].max(x0 + 1e-9);
                                                            for &tv in &nice_ticks(x0, x1, 3) {
                                                                let frac = ((tv - x0) / (x1 - x0)) as f32;
                                                                if !(-0.01..=1.01).contains(&frac) { continue; }
                                                                let px = fx_rect.left() + 3.0 + frac * (fx_rect.width() - 6.0);
                                                                xp.line_segment(
                                                                    [pos2(px, fx_rect.top()), pos2(px, fx_rect.top() + 3.0)],
                                                                    Stroke::new(0.8_f32, Color32::from_gray(90)),
                                                                );
                                                                let g = xp.layout_no_wrap(fmt_tick(tv), tick_font.clone(), Color32::from_gray(30));
                                                                let center = pos2(px, fx_rect.top() + 4.0 + g.size().x * 0.5);
                                                                let pos = center - g.size() * 0.5;
                                                                xp.add(
                                                                    egui::epaint::TextShape::new(pos, g, Color32::from_gray(30))
                                                                        .with_angle_and_anchor(-std::f32::consts::FRAC_PI_2, egui::Align2::CENTER_CENTER),
                                                                );
                                                            }
                                                        }
                                                    }
                                                    if let Some(fname) = self.importance.factors.get(fi) {
                                                        xp.text(
                                                            pos2(fx_rect.center().x, fx_rect.top() + m_xtick_h + 9.0),
                                                            egui::Align2::CENTER_CENTER,
                                                            fname,
                                                            title_font.clone(),
                                                            Color32::from_gray(20),
                                                        );
                                                    }
                                                }
                                            });
                                        });
                                    });
                                });
                        }
                    });
                    if let Some(by_main) = reorder_mode {
                        let scores = if by_main {
                            &self.importance.overall_main
                        } else {
                            &self.importance.overall_total
                        };
                        let imp_factors = &self.importance.factors;
                        let score_of = |name: &str| -> f64 {
                            imp_factors
                                .iter()
                                .position(|s| s == name)
                                .and_then(|idx| scores.get(idx).copied())
                                .unwrap_or(-1.0)
                        };
                        let mut perm: Vec<usize> = (0..self.factors.len()).collect();
                        perm.sort_by(|&a, &b| {
                            score_of(&self.factors[b].name).total_cmp(&score_of(&self.factors[a].name))
                        });
                        let old_factors = std::mem::take(&mut self.factors);
                        self.factors = perm.iter().map(|&i| old_factors[i].clone()).collect();
                        for row in &mut self.curves {
                            if row.len() == perm.len() {
                                let old_row = std::mem::take(row);
                                *row = perm.iter().map(|&i| old_row[i].clone()).collect();
                            }
                        }
                    }
                }

                if !self.remembered.is_empty() {
                    ui.separator();
                    ui.strong(t("Remembered Settings", "记住的设置"));
                    egui::Grid::new("sls_remembered_grid").striped(true).show(ui, |ui| {
                        ui.strong(t("Setting", "设置"));
                        ui.strong(t("Desirability", "意愿"));
                        for f in &self.factors {
                            ui.strong(&f.name);
                        }
                        for r in &self.responses {
                            ui.strong(&r.name);
                        }
                        ui.end_row();
                        for rem in &self.remembered {
                            ui.label(&rem.label);
                            ui.label(format!("{:.4}", rem.overall));
                            for (_, v) in &rem.factor_vals {
                                ui.label(v);
                            }
                            for (_, rv) in &rem.response_vals {
                                ui.label(format!("{rv:.3}"));
                            }
                            ui.end_row();
                        }
                    });
                }
            });
        if optimize_now && !busy && !self.pending {
            self.pending = true;
            req = Some(self.build_optimize_request());
        } else if changed && !busy && !self.pending {
            self.pending = true;
            req = Some(self.build_profile_request());
        }
        req
    }

    fn show_optimization_panel(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut req = None;
        let mut limits_or_factors_changed = false;
        egui::CollapsingHeader::new(t("Optimization", "优化"))
            .id_salt("sls_optimization_panel")
            .default_open(true)
            .show(ui, |ui| {
                ui.horizontal_top(|ui| {
                    // Left action rail matching reference Optimization control panel
                    ui.vertical(|ui| {
                        let btn_w = 166.0_f32;
                        ui.set_width(btn_w);
                        ui.spacing_mut().item_spacing.y = 5.0;
                        if ui
                            .add_enabled(
                                !busy,
                                egui::Button::new(t("Maximize Desirability", "最大化意愿")).min_size(vec2(btn_w, 24.0)),
                            )
                            .clicked()
                        {
                            self.pending = true;
                            req = Some(self.build_optimize_request());
                        }
                        if ui
                            .add_enabled(
                                !busy,
                                egui::Button::new(t("Maximize and Remember", "最大化并记住")).min_size(vec2(btn_w, 24.0)),
                            )
                            .clicked()
                        {
                            let n = self.remembered.len() + 1;
                            self.remember_current(format!("Opt {n}"));
                            self.pending = true;
                            req = Some(self.build_optimize_request());
                        }
                        if ui
                            .add(egui::Button::new(t("Remember Settings", "记住设置")).min_size(vec2(btn_w, 24.0)))
                            .clicked()
                        {
                            let n = self.remembered.len() + 1;
                            self.remember_current(format!("Setting {n}"));
                        }
                        if ui
                            .add_enabled(
                                !busy,
                                egui::Button::new(t("Append Settings to Table", "将设置追加到表")).min_size(vec2(btn_w, 24.0)),
                            )
                            .on_hover_text(t(
                                "Save current factor & predicted response settings into Remembered Settings",
                                "将当前因子设置与预测响应记录到已记住设置列表",
                            ))
                            .clicked()
                        {
                            let n = self.remembered.len() + 1;
                            self.remember_current(format!("Appended {n}"));
                        }
                        ui.add_space(2.0);
                        ui.checkbox(&mut self.show_desirability, t("Show Desirability Functions", "显示意愿函数"));
                        if self.has_active_equality_constraints() {
                            ui.add_space(4.0);
                            if ui
                                .add_enabled(
                                    !busy && !self.pending,
                                    egui::Button::new(t("Compare Locked vs Free", "对比锁定 vs 自由最优")).min_size(vec2(btn_w, 24.0)),
                                )
                                .clicked()
                            {
                                self.pending = true;
                                req = Some(self.build_compare_opt_request());
                            }
                        }
                    });

                    ui.add_space(12.0);

                    // Right tabbed container (Responses | Factors | Maximization Options)
                    ui.vertical(|ui| {
                        ui.spacing_mut().item_spacing.y = 0.0;
                        ui.horizontal(|ui| {
                            ui.spacing_mut().item_spacing.x = 2.0;
                            let tab_btn = |ui: &mut Ui, active: bool, label: &str| -> egui::Response {
                                let fill = if active { Color32::WHITE } else { Color32::from_gray(236) };
                                let txt_col = if active { Color32::from_gray(20) } else { Color32::from_gray(95) };
                                ui.add(
                                    egui::Button::new(egui::RichText::new(label).color(txt_col))
                                        .fill(fill)
                                        .stroke(Stroke::new(0.8_f32, Color32::from_gray(195))),
                                )
                            };
                            if tab_btn(ui, self.opt_tab == OptTab::Responses, t("Responses", "响应")).clicked() {
                                self.opt_tab = OptTab::Responses;
                            }
                            if tab_btn(ui, self.opt_tab == OptTab::Factors, t("Factors", "因子")).clicked() {
                                self.opt_tab = OptTab::Factors;
                            }
                            if tab_btn(ui, self.opt_tab == OptTab::Options, t("Maximization Options", "最大化选项")).clicked() {
                                self.opt_tab = OptTab::Options;
                            }
                        });
                        egui::Frame::new()
                            .fill(Color32::WHITE)
                            .stroke(Stroke::new(0.8_f32, Color32::from_gray(195)))
                            .inner_margin(egui::Margin::symmetric(12, 10))
                            .show(ui, |ui| {
                                ui.set_min_width(380.0);
                                ui.spacing_mut().item_spacing.y = 6.0;
                                // Ensure TextEdit / DragValue borders remain clearly visible on the white card
                                let vis = ui.visuals_mut();
                                vis.extreme_bg_color = Color32::WHITE;
                                vis.widgets.inactive.bg_stroke = Stroke::new(1.0_f32, Color32::from_gray(165));
                                vis.widgets.hovered.bg_stroke = Stroke::new(1.0_f32, Color32::from_rgb(70, 125, 200));
                                vis.widgets.active.bg_stroke = Stroke::new(1.2_f32, Color32::from_rgb(45, 105, 195));
                                match self.opt_tab {
                                    OptTab::Responses => {
                                        egui::Grid::new("opt_resp_grid").spacing([10.0, 5.0]).show(ui, |ui| {
                                            ui.strong(t("Response", "响应"));
                                            ui.strong(t("Goal", "目标"));
                                            ui.strong(t("Target", "目标值"));
                                            ui.strong(t("Importance", "重要性"));
                                            ui.strong(t("Show", "显示"));
                                            ui.end_row();
                                            for (i, r) in self.responses.iter_mut().enumerate() {
                                                ui.label(&r.name);
                                                let prev_goal = r.goal.clone();
                                                egui::ComboBox::from_id_salt(("opt_goal", i))
                                                    .width(108.0)
                                                    .selected_text(goal_display_label(&r.goal))
                                                    .show_ui(ui, |ui| {
                                                        for g in ["maximize", "minimize", "match_target", "none"] {
                                                            ui.selectable_value(&mut r.goal, g.into(), goal_display_label(g));
                                                        }
                                                    });
                                                if r.goal != prev_goal {
                                                    if r.goal == "minimize" && r.low_d < r.high_d {
                                                        std::mem::swap(&mut r.low_d, &mut r.high_d);
                                                    } else if r.goal == "maximize" && r.low_d > r.high_d {
                                                        std::mem::swap(&mut r.low_d, &mut r.high_d);
                                                    } else if r.goal == "match_target" {
                                                        r.low_d = 0.0183;
                                                        r.mid_d = 0.9819;
                                                        r.high_d = 0.0183;
                                                    }
                                                    limits_or_factors_changed = true;
                                                }
                                                if r.goal == "match_target" {
                                                    if ui
                                                        .add_sized(
                                                            vec2(64.0, 20.0),
                                                            egui::DragValue::new(&mut r.middle)
                                                                .range(r.lower..=r.upper)
                                                                .max_decimals(4),
                                                        )
                                                        .changed()
                                                    {
                                                        limits_or_factors_changed = true;
                                                    }
                                                } else {
                                                    egui::Frame::new()
                                                        .fill(Color32::WHITE)
                                                        .stroke(Stroke::new(0.8_f32, Color32::from_gray(175)))
                                                        .inner_margin(egui::Margin::symmetric(6, 2))
                                                        .show(ui, |ui| {
                                                            ui.set_width(52.0);
                                                            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                                                ui.weak(".");
                                                            });
                                                        });
                                                }
                                                if ui
                                                    .add_sized(
                                                        vec2(72.0, 20.0),
                                                        egui::DragValue::new(&mut r.importance)
                                                            .range(0.0..=100.0)
                                                            .speed(0.1)
                                                            .max_decimals(3),
                                                    )
                                                    .changed()
                                                {
                                                    limits_or_factors_changed = true;
                                                }
                                                ui.checkbox(&mut r.show, "");
                                                ui.end_row();
                                            }
                                        });
                                        ui.add_space(6.0);
                                        ui.horizontal(|ui| {
                                            if ui
                                                .button(t("Edit Desirabilities", "编辑意愿函数"))
                                                .clicked()
                                            {
                                                self.edit_desirabilities_open = !self.edit_desirabilities_open;
                                            }
                                            if ui
                                                .add_enabled(!busy, egui::Button::new(t("Save Desirabilities", "保存意愿设置")))
                                                .clicked()
                                            {
                                                limits_or_factors_changed = true;
                                            }
                                        });
                                        if self.edit_desirabilities_open {
                                            ui.separator();
                                            egui::Grid::new("opt_edit_desir_grid").striped(true).spacing([8.0, 4.0]).show(ui, |ui| {
                                                ui.strong(t("Response", "响应"));
                                                ui.strong(t("Low", "下限"));
                                                ui.strong(t("Middle", "中值"));
                                                ui.strong(t("High", "上限"));
                                                ui.strong("d(L/M/H)");
                                                ui.end_row();
                                                for r in &mut self.responses {
                                                    ui.label(&r.name);
                                                    limits_or_factors_changed |= ui.add(egui::DragValue::new(&mut r.lower).max_decimals(4)).changed();
                                                    limits_or_factors_changed |= ui.add(egui::DragValue::new(&mut r.middle).max_decimals(4)).changed();
                                                    limits_or_factors_changed |= ui.add(egui::DragValue::new(&mut r.upper).max_decimals(4)).changed();
                                                    ui.horizontal(|ui| {
                                                        ui.spacing_mut().item_spacing.x = 3.0;
                                                        limits_or_factors_changed |= ui.add(egui::DragValue::new(&mut r.low_d).range(0.0..=1.0).speed(0.01).max_decimals(4)).changed();
                                                        limits_or_factors_changed |= ui.add(egui::DragValue::new(&mut r.mid_d).range(0.0..=1.0).speed(0.01).max_decimals(4)).changed();
                                                        limits_or_factors_changed |= ui.add(egui::DragValue::new(&mut r.high_d).range(0.0..=1.0).speed(0.01).max_decimals(4)).changed();
                                                    });
                                                    ui.end_row();
                                                }
                                            });
                                        }
                                    }
                                    OptTab::Factors => {
                                        egui::Grid::new("opt_fac_grid").spacing([10.0, 5.0]).show(ui, |ui| {
                                            ui.strong(t("Factor", "因子"));
                                            ui.strong(t("Current", "当前"));
                                            ui.strong(t("Lower Limit", "下限"));
                                            ui.strong(t("Upper Limit", "上限"));
                                            ui.strong(t("Lock", "锁定"));
                                            ui.strong(t("Show", "显示"));
                                            ui.end_row();
                                            for f in &mut self.factors {
                                                ui.label(&f.name);
                                                if f.continuous {
                                                    if ui
                                                        .add_sized(
                                                            vec2(72.0, 20.0),
                                                            egui::DragValue::new(&mut f.current).max_decimals(5),
                                                        )
                                                        .changed()
                                                    {
                                                        limits_or_factors_changed = true;
                                                    }
                                                    ui.add_sized(vec2(72.0, 20.0), egui::DragValue::new(&mut f.bound_low).max_decimals(4));
                                                    ui.add_sized(vec2(72.0, 20.0), egui::DragValue::new(&mut f.bound_high).max_decimals(4));
                                                } else {
                                                    ui.label(&f.current_level);
                                                    ui.label("-");
                                                    ui.label("-");
                                                }
                                                ui.checkbox(&mut f.locked, "");
                                                ui.checkbox(&mut f.show, "");
                                                ui.end_row();
                                            }
                                        });
                                        ui.add_space(6.0);
                                        egui::CollapsingHeader::new(t("Linear Constraints", "线性约束"))
                                            .id_salt("opt_linear_constraints_hdr")
                                            .default_open(!self.constraints.is_empty())
                                            .show(ui, |ui| {
                                                if ui.small_button(t("Add Linear Constraint", "添加线性约束")).clicked() {
                                                    let mut coeffs = BTreeMap::new();
                                                    for f in &self.factors {
                                                        if f.continuous {
                                                            coeffs.insert(f.name.clone(), "0".into());
                                                        }
                                                    }
                                                    self.constraints.push(LinearConstraint { coeffs, rhs: "0".into(), sense: "le".into() });
                                                }
                                                let mut rm = None;
                                                for (ci, con) in self.constraints.iter_mut().enumerate() {
                                                    ui.horizontal_wrapped(|ui| {
                                                        for f in &self.factors {
                                                            if !f.continuous { continue; }
                                                            let entry = con.coeffs.entry(f.name.clone()).or_insert_with(|| "0".into());
                                                            let er = ui.add(egui::TextEdit::singleline(entry).desired_width(44.0));
                                                            crate::text_menu::attach(&er, entry, true);
                                                            ui.small(format!("× {} +", f.name));
                                                        }
                                                        egui::ComboBox::from_id_salt(("opt_con_sense", ci))
                                                            .width(42.0)
                                                            .selected_text(match con.sense.as_str() {
                                                                "eq" => "=",
                                                                "ge" => "≥",
                                                                _ => "≤",
                                                            })
                                                            .show_ui(ui, |ui| {
                                                                ui.selectable_value(&mut con.sense, "le".into(), "≤");
                                                                ui.selectable_value(&mut con.sense, "ge".into(), "≥");
                                                                ui.selectable_value(&mut con.sense, "eq".into(), "=");
                                                            });
                                                        let rr = ui.add(egui::TextEdit::singleline(&mut con.rhs).desired_width(56.0));
                                                        crate::text_menu::attach(&rr, &mut con.rhs, true);
                                                        if ui.small_button("×").clicked() {
                                                            rm = Some(ci);
                                                        }
                                                    });
                                                }
                                                if let Some(ci) = rm {
                                                    self.constraints.remove(ci);
                                                }
                                            });
                                        egui::CollapsingHeader::new(t(
                                            "Equality / Phase-Lock Groups (e.g. T1 = T2 = T3)",
                                            "等式约束 / 阶段锁定组 (如 T1 = T2 = T3)",
                                        ))
                                        .id_salt("opt_eq_groups_hdr")
                                        .default_open(!self.equal_groups.is_empty())
                                        .show(ui, |ui| {
                                            ui.horizontal_wrapped(|ui| {
                                                if ui
                                                    .small_button(t("Auto-Detect Phases", "自动识别阶段组"))
                                                    .clicked()
                                                {
                                                    self.detect_phase_groups();
                                                }
                                                if ui.small_button(t("+ Add Group", "+ 添加相等组")).clicked() {
                                                    self.equal_groups.push(EqualGroup {
                                                        members: Vec::new(),
                                                        enabled: true,
                                                    });
                                                }
                                            });
                                            let cont_names: Vec<String> = self
                                                .factors
                                                .iter()
                                                .filter(|f| f.continuous)
                                                .map(|f| f.name.clone())
                                                .collect();
                                            let mut rm_eg = None;
                                            for (gi, grp) in self.equal_groups.iter_mut().enumerate() {
                                                ui.horizontal_wrapped(|ui| {
                                                    ui.checkbox(&mut grp.enabled, "");
                                                    for fname in &cont_names {
                                                        let is_in = grp.members.contains(fname);
                                                        if ui.selectable_label(is_in, fname).clicked() {
                                                            if is_in {
                                                                grp.members.retain(|x| x != fname);
                                                            } else {
                                                                grp.members.push(fname.clone());
                                                            }
                                                        }
                                                    }
                                                    if grp.members.len() >= 2 {
                                                        ui.colored_label(
                                                            Color32::from_rgb(16, 98, 148),
                                                            grp.members.join(" = "),
                                                        );
                                                    } else {
                                                        ui.weak(t("pick ≥ 2 factors", "选择 ≥ 2 个因子"));
                                                    }
                                                    if ui.small_button("×").clicked() {
                                                        rm_eg = Some(gi);
                                                    }
                                                });
                                            }
                                            if let Some(gi) = rm_eg {
                                                self.equal_groups.remove(gi);
                                            }
                                        });
                                    }
                                    OptTab::Options => {
                                        egui::Grid::new("opt_opts_grid")
                                            .num_columns(2)
                                            .min_col_width(175.0)
                                            .spacing([18.0, 8.0])
                                            .show(ui, |ui| {
                                                let draw_box = |ui: &mut Ui, buf: &mut String| {
                                                    let r = ui.add(
                                                        egui::TextEdit::singleline(buf)
                                                            .desired_width(116.0)
                                                            .horizontal_align(egui::Align::Max)
                                                            .margin(egui::Margin::symmetric(6, 3)),
                                                    );
                                                    crate::text_menu::attach(&r, buf, true);
                                                };
                                                ui.label(t("Number of Trips", "往返次数"));
                                                draw_box(ui, &mut self.trips);
                                                ui.end_row();
                                                ui.label(t("Maximum Iterations", "最多迭代次数"));
                                                draw_box(ui, &mut self.max_iter);
                                                ui.end_row();
                                                ui.label(t("Convergence Tolerance", "收敛容差"));
                                                draw_box(ui, &mut self.tol);
                                                ui.end_row();
                                                ui.label(t("Maximum Cycles", "最多循环数"));
                                                draw_box(ui, &mut self.max_cycles);
                                                ui.end_row();
                                            });
                                        ui.add_space(6.0);
                                        ui.checkbox(
                                            &mut self.save_iter_log,
                                            t("Save Iterations to a log data table", "将迭代过程保存到日志数据表"),
                                        );
                                    }
                                }
                            });
                    });
                });
                if limits_or_factors_changed && req.is_none() && !busy && !self.pending {
                    self.pending = true;
                    req = Some(self.build_profile_request());
                }
                if let Some(comp) = self.comparison.clone() {
                    ui.separator();
                    let eq_desc = comp
                        .equal_groups
                        .iter()
                        .map(|g| g.join(" = "))
                        .collect::<Vec<_>>()
                        .join(", ");
                    ui.horizontal_wrapped(|ui| {
                        ui.strong(t(
                            "Static (Phase-Locked) vs Phase-Dependent (Free) Optimization",
                            "静态（阶段锁定）vs 阶段依赖（自由）优化对比",
                        ));
                        if !eq_desc.is_empty() {
                            ui.weak(format!("({eq_desc})"));
                        }
                        if ui
                            .add_enabled(!busy && !self.pending, egui::Button::new(t("Apply Free", "应用自由最优")))
                            .clicked()
                        {
                            for cf in &comp.factors {
                                if let Some(f) = self.factors.iter_mut().find(|x| x.name == cf.name) {
                                    if f.continuous { f.current = cf.unconstrained_num; } else { f.current_level = cf.unconstrained_str.clone(); }
                                }
                            }
                            self.pending = true;
                            req = Some(self.build_profile_request());
                        }
                        if ui
                            .add_enabled(!busy && !self.pending, egui::Button::new(t("Apply Locked", "应用锁定最优")))
                            .clicked()
                        {
                            for cf in &comp.factors {
                                if let Some(f) = self.factors.iter_mut().find(|x| x.name == cf.name) {
                                    if f.continuous { f.current = cf.constrained_num; } else { f.current_level = cf.constrained_str.clone(); }
                                }
                            }
                            self.pending = true;
                            req = Some(self.build_profile_request());
                        }
                    });
                    ui.horizontal_top(|ui| {
                        egui::Grid::new("opt_comp_resp_grid").striped(true).spacing([10.0, 2.0]).show(ui, |ui| {
                            ui.strong(t("Response", "响应"));
                            ui.strong(t("Locked (Static)", "锁定（静态）"));
                            ui.strong(t("Free (Phase-Dep.)", "自由（阶段依赖）"));
                            ui.strong(t("Δ Gain (Free − Locked)", "增益 (自由 − 锁定)"));
                            ui.strong(t("d (Locked → Free)", "意愿 (锁定 → 自由)"));
                            ui.end_row();
                            ui.strong(t("Overall Desirability", "综合意愿"));
                            ui.strong(format!("{:.4}", comp.constrained_overall));
                            ui.strong(format!("{:.4}", comp.unconstrained_overall));
                            let gcol = if comp.gain_overall >= 0.0 { Color32::from_rgb(24, 130, 56) } else { Color32::DARK_RED };
                            ui.colored_label(gcol, format!("{:+.4}", comp.gain_overall));
                            ui.label("");
                            ui.end_row();
                            for r in &comp.responses {
                                ui.label(&r.name);
                                ui.label(format!("{:.3}", r.constrained));
                                ui.label(format!("{:.3}", r.unconstrained));
                                ui.label(format!("{:+.3}", r.delta));
                                ui.label(format!("{:.3} → {:.3}", r.constrained_d, r.unconstrained_d));
                                ui.end_row();
                            }
                        });
                        ui.add_space(16.0);
                        egui::Grid::new("opt_comp_fac_grid").striped(true).spacing([10.0, 2.0]).show(ui, |ui| {
                            ui.strong(t("Factor", "因子"));
                            ui.strong(t("Locked", "锁定"));
                            ui.strong(t("Free", "自由"));
                            ui.end_row();
                            for f in &comp.factors {
                                ui.label(&f.name);
                                ui.label(&f.constrained_str);
                                ui.label(&f.unconstrained_str);
                                ui.end_row();
                            }
                        });
                    });
                }
            });
        req
    }

    fn show_validation_panel(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut req = None;
        egui::CollapsingHeader::new(t(
            "Independent Validation Set Comparison (Actual vs Predicted & 95% CI / PI)",
            "独立验证集对照（实测值 vs 预测值、95% 置信区间 / 预测区间与残差）",
        ))
        .id_salt("sls_validation_panel")
        .default_open(true)
        .show(ui, |ui| {
            let mut needs_refresh = false;
            ui.horizontal_wrapped(|ui| {
                ui.label(t("Rows:", "验证行范围:"));
                egui::ComboBox::from_id_salt("val_scope_combo")
                    .width(150.0)
                    .selected_text(if self.validation_scope == "excluded" {
                        t("All Excluded Rows", "全部已排除行")
                    } else {
                        t("Validation Rows", "Validation 标记行")
                    })
                    .show_ui(ui, |ui| {
                        if ui
                            .selectable_value(
                                &mut self.validation_scope,
                                "validation".into(),
                                t("Validation Rows", "Validation 标记行"),
                            )
                            .clicked()
                        {
                            needs_refresh = true;
                        }
                        if ui
                            .selectable_value(
                                &mut self.validation_scope,
                                "excluded".into(),
                                t("All Excluded Rows", "全部已排除行"),
                            )
                            .clicked()
                        {
                            needs_refresh = true;
                        }
                    });
                if let Some(vr) = self.validation_report.clone() {
                    for nc in &vr.nominal_columns {
                        ui.label(format!("{}:", nc.name));
                        let entry = self
                            .validation_overrides
                            .entry(nc.name.clone())
                            .or_insert_with(|| "(auto)".into());
                        let sel_txt = if entry == "(auto)" {
                            t("Population Mean (0)", "总体均值 (效应=0)").to_string()
                        } else {
                            entry.clone()
                        };
                        egui::ComboBox::from_id_salt(("val_nom_ov", &nc.name))
                            .width(135.0)
                            .selected_text(sel_txt)
                            .show_ui(ui, |ui| {
                                if ui
                                    .selectable_value(
                                        entry,
                                        "(auto)".into(),
                                        t("Population Mean (0)", "总体均值 (效应=0)"),
                                    )
                                    .clicked()
                                {
                                    needs_refresh = true;
                                }
                                for lv in &nc.levels {
                                    if ui.selectable_value(entry, lv.clone(), lv).clicked() {
                                        needs_refresh = true;
                                    }
                                }
                            });
                    }
                }
                if ui
                    .add_enabled(!busy && !self.pending, egui::Button::new(t("Refresh", "刷新对照")))
                    .clicked()
                {
                    needs_refresh = true;
                }
            });
            if needs_refresh && !busy && !self.pending {
                self.pending = true;
                req = Some(self.build_validation_request());
            }
            let Some(vr) = &self.validation_report else {
                ui.weak(t("Evaluating validation runs...", "正在计算验证集预测与区间..."));
                return;
            };
            if vr.n_rows == 0 {
                ui.weak(t(
                    "No excluded validation rows found in the active data table.",
                    "当前数据表中未找到已排除的验证行。",
                ));
                return;
            }
            let pct = (vr.level * 100.0).round() as i64;
            let fmt_opt = |v: Option<f64>| v.map_or_else(|| "—".to_string(), |x| format!("{x:.3}"));
            let fmt_pair = |a: Option<f64>, b: Option<f64>| match (a, b) {
                (Some(lo), Some(hi)) => format!("[{lo:.3}, {hi:.3}]"),
                _ => "—".to_string(),
            };
            egui::ScrollArea::horizontal()
                .id_salt("val_tables_scroll")
                .auto_shrink([false, true])
                .show(ui, |ui| {
                    if !vr.group_diff.is_empty() {
                        egui::CollapsingHeader::new(t(
                            "Block-Invariant Difference Comparison: Δ(Phase-Dependent − Static) ± 95% PI",
                            "去区组效应差值对照：Δ(阶段依赖 − 静态) ± 95% 预测区间",
                        ))
                        .id_salt("val_group_diff_hdr")
                        .default_open(true)
                        .show(ui, |ui| {
                            egui::Grid::new("val_group_diff_grid")
                                .striped(true)
                                .spacing([10.0, 2.0])
                                .show(ui, |ui| {
                                    ui.strong(t("Response", "响应"));
                                    ui.strong(t("Static Mean", "静态实测均值"));
                                    ui.strong(t("Phase-Dep. Mean", "阶段依赖实测均值"));
                                    ui.strong(t("Predicted Δ ± PI", "预测差值 Δ ± PI"));
                                    ui.strong(t("Validation Δ", "实测差值 Δ"));
                                    ui.strong(t("In PI", "在PI内"));
                                    ui.end_row();
                                    for g in &vr.group_diff {
                                        ui.label(&g.name);
                                        ui.label(fmt_opt(g.obs_static_mean));
                                        ui.label(fmt_opt(g.obs_pd_mean));
                                        let pred_txt = match (g.pred_delta, g.pi_half) {
                                            (Some(d), Some(h)) => format!("{d:.3} ± {h:.3}"),
                                            (Some(d), None) => format!("{d:.3}"),
                                            _ => "—".to_string(),
                                        };
                                        ui.label(pred_txt);
                                        ui.label(fmt_opt(g.obs_delta));
                                        ui.colored_label(
                                            if g.in_pi { Color32::from_rgb(24, 130, 56) } else { Color32::from_rgb(196, 42, 42) },
                                            if g.in_pi { "✓" } else { "✗" },
                                        );
                                        ui.end_row();
                                    }
                                });
                        });
                        ui.add_space(4.0);
                    }
                    for (ri, r) in vr.responses.iter().enumerate() {
                        let title = if r.units.is_empty() {
                            r.name.clone()
                        } else {
                            format!("{} ({})", r.name, r.units)
                        };
                        let summary = format!(
                            "N={} · RMSEP={} · MAE={} · Bias={} · {}% CI={:.0}% · {}% PI={:.0}%",
                            r.n,
                            fmt_opt(r.rmsep),
                            fmt_opt(r.mae),
                            fmt_opt(r.bias),
                            pct,
                            r.ci_coverage.unwrap_or(0.0) * 100.0,
                            pct,
                            r.pi_coverage.unwrap_or(0.0) * 100.0,
                        );
                        egui::CollapsingHeader::new(format!("{title}  —  {summary}"))
                            .id_salt(("val_resp", ri, &r.name))
                            .default_open(true)
                            .show(ui, |ui| {
                                egui::Grid::new(("val_resp_grid", ri))
                                    .striped(true)
                                    .spacing([10.0, 2.0])
                                    .show(ui, |ui| {
                                        ui.strong(t("Run", "实验"));
                                        ui.strong(t("Group", "组别"));
                                        ui.strong(t("Actual", "实测值"));
                                        ui.strong(t("Predicted", "预测值"));
                                        ui.strong(t("Residual", "残差"));
                                        ui.strong(format!("{pct}% CI"));
                                        ui.strong(format!("{pct}% PI"));
                                        ui.strong(t("In CI", "在CI内"));
                                        ui.strong(t("In PI", "在PI内"));
                                        ui.end_row();
                                        for e in &r.entries {
                                            ui.label(&e.label);
                                            ui.label(&e.group);
                                            ui.label(fmt_opt(e.actual));
                                            ui.label(fmt_opt(e.predicted));
                                            ui.label(fmt_opt(e.residual));
                                            ui.label(fmt_pair(e.ci_low, e.ci_high));
                                            ui.label(fmt_pair(e.pi_low, e.pi_high));
                                            ui.colored_label(
                                                if e.in_ci { Color32::from_rgb(24, 130, 56) } else { Color32::from_gray(120) },
                                                if e.in_ci { "✓" } else { "—" },
                                            );
                                            ui.colored_label(
                                                if e.in_pi { Color32::from_rgb(24, 130, 56) } else { Color32::from_rgb(196, 86, 20) },
                                                if e.in_pi { "✓" } else { "✗" },
                                            );
                                            ui.end_row();
                                        }
                                    });
                            });
                    }
                });
        });
        req
    }

    fn show_contour_profiler(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut req = None;
        let mut axis_or_x_changed = false;
        egui::CollapsingHeader::new(t("Contour Profiler", "等高线刻画器"))
            .id_salt("sls_contour_profiler")
            .default_open(true)
            .show(ui, |ui| {
                if !self.contour.available {
                    ui.weak(t(
                        "Contour Profiler requires at least two continuous factors.",
                        "等高线刻画器至少需要两个连续因子。",
                    ));
                    return;
                }
                ui.horizontal_wrapped(|ui| {
                    ui.checkbox(&mut self.show_surfaces, t("Surface Plots (3D)", "3D 响应曲面图"));
                    ui.checkbox(&mut self.show_contour_lines, t("Current Contours", "显示当前等高线"));
                    if ui.button(t("Reset Axes", "重置坐标轴")).clicked() {
                        self.contour.x_view = None;
                        self.contour.y_view = None;
                        axis_or_x_changed = true;
                    }
                    if self.show_surfaces && ui.button(t("Reset 3D Views", "重置全部 3D 视角")).clicked() {
                        for r in &mut self.responses {
                            r.surface_yaw = -0.62;
                            r.surface_pitch = 0.42;
                        }
                    }
                    if ui.button(t("Clear Limits", "清除上下限")).clicked() {
                        for r in &mut self.responses {
                            r.lo_limit.clear();
                            r.hi_limit.clear();
                        }
                    }
                    ui.weak(t(
                        "Drag axes to pan/zoom · Drag each 3D surface independently",
                        "拖动坐标轴平移/缩放 · 鼠标左键单独旋转每张 3D 曲面",
                    ));
                });

                // Top: Factor X/Y selector + full Response limits table inside horizontal scroll so nothing clips
                egui::ScrollArea::horizontal()
                    .id_salt("cp_top_tables_scroll")
                    .auto_shrink([false, true])
                    .show(ui, |ui| {
                        ui.horizontal_top(|ui| {
                            egui::Grid::new("cp_factors_grid").striped(true).spacing([8.0, 3.0]).show(ui, |ui| {
                                ui.strong("X");
                                ui.strong("Y");
                                ui.strong(t("Factor", "因子"));
                                ui.strong(t("Current X", "当前 X"));
                                ui.end_row();
                                for f in &mut self.factors {
                                    if f.continuous {
                                        if ui.radio(self.contour.x_factor == f.name, "").clicked()
                                            && self.contour.y_factor != f.name
                                        {
                                            self.contour.x_factor = f.name.clone();
                                            self.contour.x_view = None;
                                            axis_or_x_changed = true;
                                        }
                                        if ui.radio(self.contour.y_factor == f.name, "").clicked()
                                            && self.contour.x_factor != f.name
                                        {
                                            self.contour.y_factor = f.name.clone();
                                            self.contour.y_view = None;
                                            axis_or_x_changed = true;
                                        }
                                        ui.label(&f.name);
                                        if ui
                                            .add(
                                                egui::DragValue::new(&mut f.current)
                                                    .speed((f.high - f.low).abs().max(1e-3) / 200.0)
                                                    .max_decimals(4),
                                            )
                                            .changed()
                                        {
                                            axis_or_x_changed = true;
                                        }
                                    } else {
                                        ui.label("");
                                        ui.label("");
                                        ui.label(&f.name);
                                        ui.label(&f.current_level);
                                    }
                                    ui.end_row();
                                }
                            });

                            ui.add_space(14.0);

                            let body_font = egui::TextStyle::Body.resolve(ui.style());
                            let measure_col = |header: &str, values: Vec<&str>| -> f32 {
                                let max_w = std::iter::once(header)
                                    .chain(values)
                                    .map(|s| {
                                        ui.painter()
                                            .layout_no_wrap(s.to_owned(), body_font.clone(), Color32::BLACK)
                                            .size()
                                            .x
                                    })
                                    .fold(0.0_f32, f32::max);
                                (max_w + 26.0).max(96.0)
                            };
                            let contour_w = measure_col(
                                t("Contour", "等高线"),
                                self.responses.iter().map(|r| r.contour_level.as_str()).collect(),
                            );
                            let lo_w = measure_col(
                                t("Lo Limit", "下限"),
                                self.responses.iter().map(|r| r.lo_limit.as_str()).collect(),
                            );
                            let hi_w = measure_col(
                                t("Hi Limit", "上限"),
                                self.responses.iter().map(|r| r.hi_limit.as_str()).collect(),
                            );

                            ui.scope(|ui| {
                                let vis = ui.visuals_mut();
                                vis.extreme_bg_color = Color32::WHITE;
                                vis.widgets.inactive.bg_stroke = Stroke::new(1.0_f32, Color32::from_gray(165));
                                vis.widgets.hovered.bg_stroke = Stroke::new(1.0_f32, Color32::from_rgb(70, 125, 200));
                                vis.widgets.active.bg_stroke = Stroke::new(1.2_f32, Color32::from_rgb(45, 105, 195));
                                egui::Grid::new("cp_resp_grid").striped(true).spacing([10.0, 5.0]).show(ui, |ui| {
                                    ui.strong(t("Response", "响应"));
                                    ui.strong(t("Contour", "等高线"));
                                    ui.strong(t("Current Y", "当前 Y"));
                                    ui.strong(t("Lo Limit", "下限"));
                                    ui.strong(t("Hi Limit", "上限"));
                                    ui.end_row();
                                    let draw_cp_input = |ui: &mut Ui, buf: &mut String, w: f32| {
                                        let r = ui.add_sized(
                                            vec2(w, 22.0),
                                            egui::TextEdit::singleline(buf)
                                                .margin(egui::Margin::symmetric(6, 3)),
                                        );
                                        crate::text_menu::attach(&r, buf, true);
                                    };
                                    for (ri, r) in self.responses.iter_mut().enumerate() {
                                        let col = PALETTE[ri % PALETTE.len()];
                                        ui.horizontal(|ui| {
                                            ui.checkbox(&mut r.show_contour, "");
                                            ui.colored_label(col, format!("■ {}", r.name));
                                        });
                                        draw_cp_input(ui, &mut r.contour_level, contour_w);
                                        ui.label(format!("{:.4}", r.current_y));
                                        draw_cp_input(ui, &mut r.lo_limit, lo_w);
                                        draw_cp_input(ui, &mut r.hi_limit, hi_w);
                                        ui.end_row();
                                    }
                                });
                            });
                        });
                    });

                ui.add_space(8.0);

                // Interactive 2D Design Space Canvas + rotatable 3D Response Surface Plots
                let mut design_space_summary: Option<String> = None;
                ui.horizontal_top(|ui| {
                    let canvas_size = vec2(372.0, 332.0);
                    let (outer, _) = ui.allocate_exact_size(canvas_size, egui::Sense::hover());
                    let plot_rect = Rect::from_min_max(
                        outer.min + vec2(56.0, 10.0),
                        outer.max - vec2(12.0, 34.0),
                    );
                    let x_axis_rect = Rect::from_min_max(
                        pos2(plot_rect.left(), plot_rect.bottom()),
                        pos2(plot_rect.right(), outer.bottom()),
                    );
                    let y_axis_rect = Rect::from_min_max(
                        pos2(outer.left(), plot_rect.top()),
                        pos2(plot_rect.left(), plot_rect.bottom()),
                    );
                    let interact = ui.interact(plot_rect, ui.id().with("cp_canvas"), egui::Sense::click_and_drag());

                    let nx = self.contour.nx;
                    let ny = self.contour.ny;
                    let def_x = self
                        .factors
                        .iter()
                        .find(|f| f.name == self.contour.x_factor)
                        .map_or((0.0, 1.0), |f| (f.low, f.high));
                    let def_y = self
                        .factors
                        .iter()
                        .find(|f| f.name == self.contour.y_factor)
                        .map_or((0.0, 1.0), |f| (f.low, f.high));
                    let cur_x_range = self.contour.x_view.unwrap_or_else(|| {
                        if nx >= 2 && self.contour.xs.len() == nx {
                            (self.contour.xs[0], self.contour.xs[nx - 1])
                        } else {
                            def_x
                        }
                    });
                    let cur_y_range = self.contour.y_view.unwrap_or_else(|| {
                        if ny >= 2 && self.contour.ys.len() == ny {
                            (self.contour.ys[0], self.contour.ys[ny - 1])
                        } else {
                            def_y
                        }
                    });

                    // Draggable / zoomable X & Y axis strips
                    let mut xr = cur_x_range;
                    if interact_x_axis(ui, x_axis_rect, ui.id().with("cp_xaxis"), &mut xr, def_x) {
                        self.contour.x_view = if (xr.0 - def_x.0).abs() < 1e-9 && (xr.1 - def_x.1).abs() < 1e-9 {
                            None
                        } else {
                            Some(xr)
                        };
                        axis_or_x_changed = true;
                    }
                    let mut yr = cur_y_range;
                    if interact_y_axis(ui, y_axis_rect, ui.id().with("cp_yaxis"), &mut yr, def_y) {
                        self.contour.y_view = if (yr.0 - def_y.0).abs() < 1e-9 && (yr.1 - def_y.1).abs() < 1e-9 {
                            None
                        } else {
                            Some(yr)
                        };
                        axis_or_x_changed = true;
                    }

                    let p = ui.painter();
                    p.rect_filled(plot_rect, 0.0, Color32::WHITE);

                    if nx >= 2 && ny >= 2 && self.contour.xs.len() == nx && self.contour.ys.len() == ny {
                        let cw = plot_rect.width() / (nx - 1) as f32;
                        let ch = plot_rect.height() / (ny - 1) as f32;
                        let cp = p.with_clip_rect(ui.clip_rect().intersect(plot_rect));

                        let any_limits = self.responses.iter().any(|r| {
                            r.show_contour
                                && (r.lo_limit.trim().parse::<f64>().is_ok()
                                    || r.hi_limit.trim().parse::<f64>().is_ok())
                        });
                        let mut feasible_cells = vec![true; (nx - 1) * (ny - 1)];

                        // 1) Shade infeasible regions using exact triangle-clipped smooth meshes
                        // (zero staircasing and zero cell-seam grid lines), while tracking feasible cells.
                        for (ri, r) in self.responses.iter().enumerate() {
                            if !r.show_contour { continue; }
                            let lo = r.lo_limit.trim().parse::<f64>().ok();
                            let hi = r.hi_limit.trim().parse::<f64>().ok();
                            if lo.is_none() && hi.is_none() { continue; }
                            let Some(grid) = self.contour.grids.get(ri) else { continue; };
                            let col = PALETTE[ri % PALETTE.len()];
                            let wash = Color32::from_rgba_unmultiplied(col.r(), col.g(), col.b(), 44);
                            let mut mesh = egui::Mesh::default();
                            for iy in 0..(ny - 1) {
                                let y_bot = plot_rect.bottom() - iy as f32 * ch;
                                let y_top = plot_rect.bottom() - (iy + 1) as f32 * ch;
                                for ix in 0..(nx - 1) {
                                    let x_l = plot_rect.left() + ix as f32 * cw;
                                    let x_r = plot_rect.left() + (ix + 1) as f32 * cw;
                                    let v00 = grid[iy * nx + ix];
                                    let v10 = grid[iy * nx + ix + 1];
                                    let v11 = grid[(iy + 1) * nx + ix + 1];
                                    let v01 = grid[(iy + 1) * nx + ix];
                                    let vc = 0.25 * (v00 + v10 + v11 + v01);
                                    if lo.is_some_and(|l| vc < l) || hi.is_some_and(|h| vc > h) {
                                        feasible_cells[iy * (nx - 1) + ix] = false;
                                    }
                                    let p00 = pos2(x_l, y_bot);
                                    let p10 = pos2(x_r, y_bot);
                                    let p11 = pos2(x_r, y_top);
                                    let p01 = pos2(x_l, y_top);
                                    if let Some(l) = lo {
                                        add_clipped_tri(&mut mesh, [p00, p10, p11], [v00, v10, v11], l, true, wash);
                                        add_clipped_tri(&mut mesh, [p00, p11, p01], [v00, v11, v01], l, true, wash);
                                    }
                                    if let Some(h) = hi {
                                        add_clipped_tri(&mut mesh, [p00, p10, p11], [v00, v10, v11], h, false, wash);
                                        add_clipped_tri(&mut mesh, [p00, p11, p01], [v00, v11, v01], h, false, wash);
                                    }
                                }
                            }
                            if !mesh.indices.is_empty() {
                                cp.add(egui::Shape::mesh(mesh));
                            }
                        }

                        // Keep feasible Design Space pure white and place plain borderless "Design Space"
                        // text at its centroid + numeric bounds summary below.
                        if any_limits {
                            let mut f_count = 0usize;
                            let mut sum_x = 0.0_f32;
                            let mut sum_y = 0.0_f32;
                            let mut fx_min = f64::INFINITY;
                            let mut fx_max = f64::NEG_INFINITY;
                            let mut fy_min = f64::INFINITY;
                            let mut fy_max = f64::NEG_INFINITY;
                            for iy in 0..(ny - 1) {
                                for ix in 0..(nx - 1) {
                                    if feasible_cells[iy * (nx - 1) + ix] {
                                        let cell = Rect::from_min_size(
                                            pos2(plot_rect.left() + ix as f32 * cw, plot_rect.bottom() - (iy + 1) as f32 * ch),
                                            vec2(cw, ch),
                                        );
                                        f_count += 1;
                                        sum_x += cell.center().x;
                                        sum_y += cell.center().y;
                                        fx_min = fx_min.min(self.contour.xs[ix]);
                                        fx_max = fx_max.max(self.contour.xs[ix + 1]);
                                        fy_min = fy_min.min(self.contour.ys[iy]);
                                        fy_max = fy_max.max(self.contour.ys[iy + 1]);
                                    }
                                }
                            }
                            if f_count > 0 {
                                let cx = sum_x / f_count as f32;
                                let cy = sum_y / f_count as f32;
                                cp.text(
                                    pos2(cx, cy),
                                    egui::Align2::CENTER_CENTER,
                                    t("Design Space", "设计空间"),
                                    egui::FontId::proportional(12.0),
                                    Color32::from_rgb(20, 40, 70),
                                );
                                design_space_summary = Some(format!(
                                    "{}: {} [{}, {}],  {} [{}, {}]",
                                    t("Feasible Design Space", "可行设计空间"),
                                    self.contour.x_factor,
                                    fmt_tick(fx_min),
                                    fmt_tick(fx_max),
                                    self.contour.y_factor,
                                    fmt_tick(fy_min),
                                    fmt_tick(fy_max),
                                ));
                            } else {
                                design_space_summary = Some(
                                    t(
                                        "No feasible Design Space at current non-plotted factor settings (adjust Current X or Limits).",
                                        "当前固定因子取值下无同时满足全部上下限的可行设计空间（可调节其他因子的 Current X 或放宽上下限）。",
                                    )
                                    .to_owned(),
                                );
                            }
                        }

                        // 2) Marching-squares iso-contour lines with inline colored response-name labels
                        let lbl_font = egui::FontId::proportional(9.5);
                        let paint_curve_label = |pos: Pos2, text: &str, col: Color32| {
                            let g = cp.layout_no_wrap(text.to_owned(), lbl_font.clone(), col);
                            let sz = g.size();
                            let half = sz * 0.5;
                            let clamped = pos2(
                                pos.x.clamp(plot_rect.left() + half.x + 3.0, plot_rect.right() - half.x - 3.0),
                                pos.y.clamp(plot_rect.top() + half.y + 3.0, plot_rect.bottom() - half.y - 3.0),
                            );
                            let bg = Rect::from_center_size(clamped, sz + vec2(4.0, 2.0));
                            cp.rect_filled(bg, 2.0, Color32::from_rgba_unmultiplied(255, 255, 255, 200));
                            cp.galley(bg.min + vec2(2.0, 1.0), g, col);
                        };
                        let draw_current = self.show_contour_lines || !any_limits;
                        for (ri, r) in self.responses.iter().enumerate() {
                            if !r.show_contour { continue; }
                            let Some(grid) = self.contour.grids.get(ri) else { continue; };
                            let col = PALETTE[ri % PALETTE.len()];
                            let mut labeled = false;
                            if let Ok(lo) = r.lo_limit.trim().parse::<f64>() {
                                if let Some(mid) = draw_iso_contour(&cp, plot_rect, grid, nx, ny, lo, Stroke::new(1.6_f32, col)) {
                                    paint_curve_label(mid, &format!("{} ≥ {}", r.name, fmt_tick(lo)), col);
                                    labeled = true;
                                }
                            }
                            if let Ok(hi) = r.hi_limit.trim().parse::<f64>() {
                                if let Some(mid) = draw_iso_contour(&cp, plot_rect, grid, nx, ny, hi, Stroke::new(1.6_f32, col)) {
                                    paint_curve_label(mid, &format!("{} ≤ {}", r.name, fmt_tick(hi)), col);
                                    labeled = true;
                                }
                            }
                            if draw_current {
                                if let Ok(lv) = r.contour_level.trim().parse::<f64>() {
                                    let stroke = Stroke::new(
                                        if any_limits { 1.0_f32 } else { 1.6_f32 },
                                        Color32::from_rgba_unmultiplied(col.r(), col.g(), col.b(), if any_limits { 160 } else { 255 }),
                                    );
                                    if let Some(mid) = draw_iso_contour(&cp, plot_rect, grid, nx, ny, lv, stroke) {
                                        if !labeled {
                                            paint_curve_label(mid, &r.name, col);
                                        }
                                    }
                                }
                            }
                        }

                        // 3) Current X/Y crosshair + vector 5-pointed star (★) marker
                        let x0 = self.contour.xs[0];
                        let x1 = self.contour.xs[nx - 1];
                        let y0 = self.contour.ys[0];
                        let y1 = self.contour.ys[ny - 1];
                        let cur_x = self.factors.iter().find(|f| f.name == self.contour.x_factor).map_or((x0 + x1) * 0.5, |f| f.current);
                        let cur_y = self.factors.iter().find(|f| f.name == self.contour.y_factor).map_or((y0 + y1) * 0.5, |f| f.current);
                        let tx = if x1 > x0 { ((cur_x - x0) / (x1 - x0)) as f32 } else { 0.5 };
                        let ty = if y1 > y0 { ((cur_y - y0) / (y1 - y0)) as f32 } else { 0.5 };
                        let cx = plot_rect.left() + tx * plot_rect.width();
                        let cy = plot_rect.bottom() - ty * plot_rect.height();
                        if (0.0..=1.0).contains(&tx) {
                            cp.line_segment([pos2(cx, plot_rect.top()), pos2(cx, plot_rect.bottom())], Stroke::new(1.0_f32, Color32::from_gray(95)));
                        }
                        if (0.0..=1.0).contains(&ty) {
                            cp.line_segment([pos2(plot_rect.left(), cy), pos2(plot_rect.right(), cy)], Stroke::new(1.0_f32, Color32::from_gray(95)));
                        }
                        if (0.0..=1.0).contains(&tx) && (0.0..=1.0).contains(&ty) {
                            draw_star(
                                &cp,
                                pos2(cx, cy),
                                7.5,
                                Color32::from_rgb(245, 190, 30),
                                Color32::from_rgb(160, 45, 20),
                            );
                        }

                        // Bold round multi-tick axis labels & tight bold axis titles
                        let font = bold_font(ui, 10.0);
                        let title_font = bold_font(ui, 11.5);
                        for &xv in &nice_ticks(x0, x1, 5) {
                            let frac = ((xv - x0) / (x1 - x0).max(1e-9)) as f32;
                            if !(-0.01..=1.01).contains(&frac) { continue; }
                            let px = plot_rect.left() + frac * plot_rect.width();
                            p.line_segment([pos2(px, plot_rect.bottom()), pos2(px, plot_rect.bottom() + 4.0)], Stroke::new(0.8_f32, Color32::DARK_GRAY));
                            let align = if frac < 0.06 { egui::Align2::LEFT_TOP } else if frac > 0.94 { egui::Align2::RIGHT_TOP } else { egui::Align2::CENTER_TOP };
                            p.text(pos2(px, plot_rect.bottom() + 4.0), align, fmt_tick(xv), font.clone(), Color32::DARK_GRAY);
                        }
                        let mut max_ytick_w = 14.0_f32;
                        for &yv in &nice_ticks(y0, y1, 5) {
                            let frac = ((yv - y0) / (y1 - y0).max(1e-9)) as f32;
                            if !(-0.01..=1.01).contains(&frac) { continue; }
                            let py = plot_rect.bottom() - frac * plot_rect.height();
                            p.line_segment([pos2(plot_rect.left() - 4.0, py), pos2(plot_rect.left(), py)], Stroke::new(0.8_f32, Color32::DARK_GRAY));
                            let label = fmt_tick(yv);
                            let r = p.text(pos2(plot_rect.left() - 6.0, py), egui::Align2::RIGHT_CENTER, label, font.clone(), Color32::DARK_GRAY);
                            max_ytick_w = max_ytick_w.max(r.width());
                        }
                        p.text(
                            pos2(plot_rect.center().x, plot_rect.bottom() + 18.0),
                            egui::Align2::CENTER_TOP,
                            &self.contour.x_factor,
                            title_font.clone(),
                            Color32::BLACK,
                        );
                        // Vertical rotated (-90 deg) Y-axis title snug next to the Y tick labels
                        let y_galley = p.layout_no_wrap(
                            self.contour.y_factor.clone(),
                            title_font,
                            Color32::BLACK,
                        );
                        let y_title_x = (plot_rect.left() - 6.0 - max_ytick_w - 6.0 - y_galley.size().y)
                            .max(outer.left() + 2.0);
                        let y_pos = pos2(
                            y_title_x,
                            plot_rect.center().y + y_galley.size().x * 0.5,
                        );
                        p.add(egui::Shape::Text(
                            egui::epaint::TextShape::new(y_pos, y_galley, Color32::BLACK)
                                .with_angle(-std::f32::consts::FRAC_PI_2),
                        ));

                        // Live crosshair drag inside plot area
                        let live_drag = interact.dragged() && !self.pending && !busy;
                        if (interact.clicked() || live_drag || interact.drag_stopped()) && !busy {
                            if let Some(pos) = interact.interact_pointer_pos() {
                                let ntx = ((pos.x - plot_rect.left()) / plot_rect.width()).clamp(0.0, 1.0) as f64;
                                let nty = ((plot_rect.bottom() - pos.y) / plot_rect.height()).clamp(0.0, 1.0) as f64;
                                for f in &mut self.factors {
                                    if f.name == self.contour.x_factor {
                                        f.current = x0 + ntx * (x1 - x0);
                                    } else if f.name == self.contour.y_factor {
                                        f.current = y0 + nty * (y1 - y0);
                                    }
                                }
                                axis_or_x_changed = true;
                            }
                        }
                    }
                    p.rect_stroke(plot_rect, 0.0, Stroke::new(1.0_f32, Color32::DARK_GRAY), egui::StrokeKind::Inside);

                    // Interactive independently rotatable 3D Response Surface Plots (4-column horizontal grid)
                    if self.show_surfaces && nx >= 2 && ny >= 2 && self.contour.xs.len() == nx && self.contour.ys.len() == ny {
                        ui.add_space(10.0);
                        let x0 = self.contour.xs[0];
                        let x1 = self.contour.xs[nx - 1];
                        let y0 = self.contour.ys[0];
                        let y1 = self.contour.ys[ny - 1];
                        let cur_x = self.factors.iter().find(|f| f.name == self.contour.x_factor).map_or((x0 + x1) * 0.5, |f| f.current);
                        let cur_y = self.factors.iter().find(|f| f.name == self.contour.y_factor).map_or((y0 + y1) * 0.5, |f| f.current);
                        let x_lbl = self.contour.x_factor.clone();
                        let y_lbl = self.contour.y_factor.clone();
                        let grids = &self.contour.grids;
                        let n_resp = self.responses.len();
                        let surf_cols = match n_resp {
                            0..=3 => n_resp.max(1),
                            4 => 2,
                            5..=6 => 3,
                            _ => 4,
                        };
                        ui.vertical(|ui| {
                            egui::ScrollArea::horizontal()
                                .id_salt("cp_surfaces_hscroll")
                                .auto_shrink([false, true])
                                .show(ui, |ui| {
                                    egui::Grid::new("cp_surface_grid").spacing([6.0, 6.0]).show(ui, |ui| {
                                        for (ri, r) in self.responses.iter_mut().enumerate() {
                                            if let Some(grid) = grids.get(ri) {
                                                let accent = PALETTE[ri % PALETTE.len()];
                                                egui::Frame::new()
                                                    .fill(Color32::WHITE)
                                                    .stroke(Stroke::new(0.7_f32, Color32::from_gray(205)))
                                                    .inner_margin(egui::Margin::symmetric(5, 4))
                                                    .show(ui, |ui| {
                                                        ui.vertical_centered(|ui| {
                                                            ui.set_width(164.0);
                                                            ui.set_max_width(164.0);
                                                            ui.add(
                                                                egui::Label::new(
                                                                    egui::RichText::new(&r.name).small().color(Color32::from_gray(35)),
                                                                )
                                                                .truncate(),
                                                            )
                                                            .on_hover_text(&r.name);
                                                            let (srect, sresp) = ui.allocate_exact_size(
                                                                vec2(162.0, 138.0),
                                                                egui::Sense::click_and_drag(),
                                                            );
                                                            if sresp.hovered() || sresp.dragged() {
                                                                ui.ctx().set_cursor_icon(if sresp.dragged() {
                                                                    egui::CursorIcon::Grabbing
                                                                } else {
                                                                    egui::CursorIcon::Grab
                                                                });
                                                            }
                                                            if sresp.dragged() {
                                                                let d = sresp.drag_delta();
                                                                r.surface_yaw -= d.x * 0.015;
                                                                r.surface_pitch = (r.surface_pitch + d.y * 0.012).clamp(-1.45, 1.45);
                                                            }
                                                            if sresp.double_clicked() {
                                                                r.surface_yaw = -0.62;
                                                                r.surface_pitch = 0.42;
                                                            }
                                                            draw_3d_surface(
                                                                ui.painter(),
                                                                srect,
                                                                grid,
                                                                nx,
                                                                ny,
                                                                (x0, x1),
                                                                (y0, y1),
                                                                (cur_x, cur_y, r.current_y),
                                                                &x_lbl,
                                                                &y_lbl,
                                                                accent,
                                                                r.surface_yaw,
                                                                r.surface_pitch,
                                                            );
                                                        });
                                                    });
                                                if (ri + 1) % surf_cols == 0 {
                                                    ui.end_row();
                                                }
                                            }
                                        }
                                    });
                                });
                        });
                    }
                });
                if let Some(summary) = design_space_summary {
                    ui.add_space(4.0);
                    ui.colored_label(Color32::from_rgb(16, 92, 134), summary);
                }
            });

        if axis_or_x_changed && !busy && !self.pending {
            self.pending = true;
            req = Some(self.build_profile_request());
        }
        req
    }
}

/// Marching-squares contour segment extractor for one iso-level on an `nx × ny` grid.
/// Returns a representative midpoint along the contour for inline curve labeling.
fn draw_iso_contour(
    p: &egui::Painter,
    rect: Rect,
    grid: &[f64],
    nx: usize,
    ny: usize,
    level: f64,
    stroke: Stroke,
) -> Option<Pos2> {
    let to_screen = |fx: f64, fy: f64| -> Pos2 {
        let px = rect.left() + (fx / (nx - 1) as f64) as f32 * rect.width();
        let py = rect.bottom() - (fy / (ny - 1) as f64) as f32 * rect.height();
        pos2(px, py)
    };
    let interp = |a: f64, b: f64| -> f64 {
        let d = b - a;
        if d.abs() < 1e-12 { 0.5 } else { ((level - a) / d).clamp(0.0, 1.0) }
    };
    let mut mids: Vec<Pos2> = Vec::new();
    for iy in 0..(ny - 1) {
        for ix in 0..(nx - 1) {
            let v00 = grid[iy * nx + ix];
            let v10 = grid[iy * nx + ix + 1];
            let v11 = grid[(iy + 1) * nx + ix + 1];
            let v01 = grid[(iy + 1) * nx + ix];
            let mut pts = Vec::with_capacity(4);
            if (v00 < level) != (v10 < level) {
                pts.push(to_screen(ix as f64 + interp(v00, v10), iy as f64));
            }
            if (v10 < level) != (v11 < level) {
                pts.push(to_screen((ix + 1) as f64, iy as f64 + interp(v10, v11)));
            }
            if (v11 < level) != (v01 < level) {
                pts.push(to_screen(ix as f64 + 1.0 - interp(v11, v01), (iy + 1) as f64));
            }
            if (v01 < level) != (v00 < level) {
                pts.push(to_screen(ix as f64, iy as f64 + 1.0 - interp(v01, v00)));
            }
            if pts.len() >= 2 {
                p.line_segment([pts[0], pts[1]], stroke);
                mids.push(pos2(0.5 * (pts[0].x + pts[1].x), 0.5 * (pts[0].y + pts[1].y)));
            }
            if pts.len() == 4 {
                p.line_segment([pts[2], pts[3]], stroke);
                mids.push(pos2(0.5 * (pts[2].x + pts[3].x), 0.5 * (pts[2].y + pts[3].y)));
            }
        }
    }
    if mids.is_empty() {
        None
    } else {
        Some(mids[mids.len() / 2])
    }
}

/// True right-handed 3D mouse-rotatable perspective surface plot with proper
/// back-edge / surface / front-edge occlusion, X/Y/Z axes, ticks, and current-point marker.
#[allow(clippy::too_many_arguments)]
fn draw_3d_surface(
    p: &egui::Painter,
    rect: Rect,
    grid: &[f64],
    nx: usize,
    ny: usize,
    x_range: (f64, f64),
    y_range: (f64, f64),
    current: (f64, f64, f64),
    x_name: &str,
    y_name: &str,
    accent: Color32,
    yaw: f32,
    pitch: f32,
) {
    let painter = p.with_clip_rect(rect);
    painter.rect_filled(rect, 0.0, Color32::WHITE);

    let mut zlo = grid.iter().copied().filter(|v| v.is_finite()).fold(f64::INFINITY, f64::min);
    let mut zhi = grid.iter().copied().filter(|v| v.is_finite()).fold(f64::NEG_INFINITY, f64::max);
    if !zlo.is_finite() || !zhi.is_finite() {
        zlo = 0.0;
        zhi = 1.0;
    }
    if (zhi - zlo).abs() < 1e-9 {
        zlo -= 0.5;
        zhi += 0.5;
    }
    let zspan = zhi - zlo;

    let (sy, cy) = yaw.sin_cos();
    let (sp, cp) = pitch.sin_cos();
    let scale = rect.width().min(rect.height()) * 0.285;
    let center = rect.center() + vec2(4.0, -3.0);
    let cam_dist = 6.2_f32;

    // Right-handed 3D projection:
    //   1) yaw around vertical Z axis
    //   2) pitch around horizontal X axis (pitch > 0 looks down from above)
    //   depth = y2 (> 0 is FURTHER away from camera, < 0 is CLOSER to camera)
    let proj = |x: f32, y: f32, z: f32| -> (Pos2, f32) {
        let x1 = x * cy - y * sy;
        let y1 = x * sy + y * cy;
        let z1 = z;
        let y2 = y1 * cp - z1 * sp;
        let z2 = y1 * sp + z1 * cp;
        let persp = cam_dist / (cam_dist + y2).max(1.0);
        (pos2(center.x + x1 * scale * persp, center.y - z2 * scale * persp), y2)
    };

    let corners: [(f32, f32, f32); 8] = [
        (-1.0, -1.0, -1.0), // 0
        ( 1.0, -1.0, -1.0), // 1
        ( 1.0,  1.0, -1.0), // 2
        (-1.0,  1.0, -1.0), // 3
        (-1.0, -1.0,  1.0), // 4
        ( 1.0, -1.0,  1.0), // 5
        ( 1.0,  1.0,  1.0), // 6
        (-1.0,  1.0,  1.0), // 7
    ];
    let pc: Vec<(Pos2, f32)> = corners.iter().map(|&(x, y, z)| proj(x, y, z)).collect();

    // Furthest vertex (max depth) owns the 3 interior back edges;
    // closest vertex (min depth) owns the 3 interior front edges drawn OVER the surface.
    let back_corner = (0..8).max_by(|&a, &b| pc[a].1.total_cmp(&pc[b].1)).unwrap_or(2);
    let front_corner = (0..8).min_by(|&a, &b| pc[a].1.total_cmp(&pc[b].1)).unwrap_or(0);

    let edges: [(usize, usize); 12] = [
        (0, 1), (1, 2), (2, 3), (3, 0),
        (4, 5), (5, 6), (6, 7), (7, 4),
        (0, 4), (1, 5), (2, 6), (3, 7),
    ];

    // 1. Back 3 edges + 6 silhouette edges (drawn BEHIND the 3D surface)
    for &(a, b) in &edges {
        if a == front_corner || b == front_corner {
            continue;
        }
        let is_back = a == back_corner || b == back_corner;
        let col = if is_back { Color32::from_gray(200) } else { Color32::from_gray(90) };
        let w = if is_back { 0.65_f32 } else { 0.9_f32 };
        painter.line_segment([pc[a].0, pc[b].0], Stroke::new(w, col));
    }

    // 2. Depth-sorted shaded 3D surface quads (Painter's Algorithm: FURTHEST depth FIRST!)
    let step = ((nx.min(ny) - 1) / 9).max(1);
    let mut ixs: Vec<usize> = (0..nx).step_by(step).collect();
    if *ixs.last().unwrap_or(&0) != nx - 1 {
        ixs.push(nx - 1);
    }
    let mut iys: Vec<usize> = (0..ny).step_by(step).collect();
    if *iys.last().unwrap_or(&0) != ny - 1 {
        iys.push(ny - 1);
    }
    let mut quads: Vec<(f32, [Pos2; 4], f32)> = Vec::new();
    for wy in iys.windows(2) {
        let (iy0, iy1) = (wy[0], wy[1]);
        let v0 = -1.0 + 2.0 * (iy0 as f32 / (ny - 1) as f32);
        let v1 = -1.0 + 2.0 * (iy1 as f32 / (ny - 1) as f32);
        for wx in ixs.windows(2) {
            let (ix0, ix1) = (wx[0], wx[1]);
            let u0 = -1.0 + 2.0 * (ix0 as f32 / (nx - 1) as f32);
            let u1 = -1.0 + 2.0 * (ix1 as f32 / (nx - 1) as f32);
            let zn = |ix: usize, iy: usize| -> f32 {
                (-1.0 + 2.0 * ((grid[iy * nx + ix] - zlo) / zspan) as f32).clamp(-1.0, 1.0)
            };
            let z00 = zn(ix0, iy0);
            let z10 = zn(ix1, iy0);
            let z11 = zn(ix1, iy1);
            let z01 = zn(ix0, iy1);
            let p00 = proj(u0, v0, z00);
            let p10 = proj(u1, v0, z10);
            let p11 = proj(u1, v1, z11);
            let p01 = proj(u0, v1, z01);
            let avg_d = 0.25 * (p00.1 + p10.1 + p11.1 + p01.1);
            let avg_z = 0.25 * (z00 + z10 + z11 + z01);
            quads.push((avg_d, [p00.0, p10.0, p11.0, p01.0], avg_z));
        }
    }
    // Descending depth: largest y2 (furthest from camera) painted first!
    quads.sort_by(|a, b| b.0.total_cmp(&a.0));

    let mesh_stroke = Stroke::new(
        0.55_f32,
        Color32::from_rgba_unmultiplied(
            (accent.r() as u16 * 55 / 100) as u8,
            (accent.g() as u16 * 55 / 100) as u8,
            (accent.b() as u16 * 55 / 100) as u8,
            210,
        ),
    );
    for (_, pts, avg_z) in quads {
        let t = ((avg_z + 1.0) * 0.5).clamp(0.0, 1.0);
        let shade = |c: u8| -> u8 {
            let v = (c as f32) * (0.72 + 0.36 * t) + 28.0 * t;
            v.clamp(0.0, 255.0) as u8
        };
        let fill = Color32::from_rgba_unmultiplied(shade(accent.r()), shade(accent.g()), shade(accent.b()), 225);
        painter.add(egui::Shape::convex_polygon(pts.to_vec(), fill, mesh_stroke));
    }

    // Current (X, Y, Z) point marker on the surface
    let ux = if x_range.1 > x_range.0 {
        (-1.0 + 2.0 * ((current.0 - x_range.0) / (x_range.1 - x_range.0)) as f32).clamp(-1.0, 1.0)
    } else {
        0.0
    };
    let uy = if y_range.1 > y_range.0 {
        (-1.0 + 2.0 * ((current.1 - y_range.0) / (y_range.1 - y_range.0)) as f32).clamp(-1.0, 1.0)
    } else {
        0.0
    };
    let uz = (-1.0 + 2.0 * ((current.2 - zlo) / zspan) as f32).clamp(-1.0, 1.0);
    let (dot, _) = proj(ux, uy, uz);
    painter.circle_filled(dot, 2.6, Color32::from_rgb(220, 35, 45));
    painter.circle_stroke(dot, 2.6, Stroke::new(0.7_f32, Color32::WHITE));

    // 3. Front 3 cube edges drawn OVER the surface for unmistakable 3D cube depth!
    let front_stroke = Stroke::new(0.95_f32, Color32::from_gray(55));
    for &(a, b) in &edges {
        if a == front_corner || b == front_corner {
            painter.line_segment([pc[a].0, pc[b].0], front_stroke);
        }
    }

    // 4. Clean non-overlapping axis titles on the closest bottom X & Y edges + Z range on left
    let font = egui::FontId::proportional(8.5);
    let label_font = egui::FontId::proportional(9.0);
    // Smaller depth = closer to viewer!
    let x_edge = if (pc[0].1 + pc[1].1) <= (pc[3].1 + pc[2].1) { (0, 1, -1.0_f32) } else { (3, 2, 1.0_f32) };
    let y_edge = if (pc[0].1 + pc[3].1) <= (pc[1].1 + pc[2].1) { (0, 3, -1.0_f32) } else { (1, 2, 1.0_f32) };

    let xm = proj(0.0, x_edge.2, -1.0).0;
    let x_dir = (xm - center).normalized();
    let x_short: String = x_name.chars().take(12).collect();
    painter.text(
        xm + x_dir * 10.0,
        egui::Align2::CENTER_CENTER,
        x_short,
        label_font.clone(),
        Color32::from_gray(30),
    );

    let ym = proj(y_edge.2, 0.0, -1.0).0;
    let y_dir = (ym - center).normalized();
    let y_short: String = y_name.chars().take(12).collect();
    painter.text(
        ym + y_dir * 11.0,
        egui::Align2::CENTER_CENTER,
        y_short,
        label_font,
        Color32::from_gray(30),
    );

    let z_corner = [0usize, 1, 2, 3]
        .into_iter()
        .min_by(|&a, &b| pc[a].0.x.total_cmp(&pc[b].0.x))
        .unwrap_or(0);
    let zb = pc[z_corner].0;
    let zt = pc[z_corner + 4].0;
    painter.text(zb + vec2(-2.0, 0.0), egui::Align2::RIGHT_CENTER, fmt_tick(zlo), font.clone(), Color32::from_gray(85));
    painter.text(zt + vec2(-2.0, 0.0), egui::Align2::RIGHT_CENTER, fmt_tick(zhi), font, Color32::from_gray(85));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn profiler_state_builds_valid_optimize_request() {
        let mut st = FitProfilersState::default();
        st.generation = 3;
        st.factors.push(ProfilerFactor {
            name: "Feed Flux".into(),
            continuous: true,
            low: 100.0,
            high: 200.0,
            view_low: 100.0,
            view_high: 200.0,
            bound_low: 110.0,
            bound_high: 190.0,
            current: 150.0,
            current_level: String::new(),
            levels: Vec::new(),
            locked: true,
            show: true,
        });
        st.responses.push(ProfilerResponse {
            name: "Yield".into(),
            units: "%".into(),
            current_y: 91.5,
            se: 0.2,
            ci_low: 91.1,
            ci_high: 91.9,
            goal: "maximize".into(),
            lower: 88.0,
            middle: 91.5,
            upper: 95.0,
            low_d: 0.066,
            mid_d: 0.5,
            high_d: 0.9819,
            importance: 1.0,
            desirability: 0.5,
            show: true,
            y_view: None,
            contour_level: "91.5".into(),
            lo_limit: "85".into(),
            hi_limit: String::new(),
            show_contour: true,
            surface_yaw: -0.62,
            surface_pitch: 0.42,
        });
        let req = st.build_optimize_request();
        assert_eq!(req["op"].as_str(), Some("fit_model_optimize"));
        assert_eq!(req["locked"].as_array().map(|a| a.len()), Some(1));
    }

    #[test]
    fn profiler_state_detects_phase_groups_and_builds_compare_and_validation_requests() {
        let mut st = FitProfilersState::default();
        st.generation = 7;
        for name in ["T1", "T2", "T3", "DO1", "DO2", "DO3", "SCD", "Feed"] {
            st.factors.push(ProfilerFactor {
                name: name.into(),
                continuous: true,
                low: -1.0,
                high: 1.0,
                view_low: -1.0,
                view_high: 1.0,
                bound_low: -1.0,
                bound_high: 1.0,
                current: 0.0,
                current_level: String::new(),
                levels: Vec::new(),
                locked: false,
                show: true,
            });
        }
        st.detect_phase_groups();
        assert_eq!(st.equal_groups.len(), 2);
        assert!(st.has_active_equality_constraints());
        let cmp = st.build_compare_opt_request();
        assert_eq!(cmp["op"].as_str(), Some("fit_model_compare_opt"));
        assert_eq!(cmp["equal_groups"].as_array().map(|a| a.len()), Some(2));
        let val = st.build_validation_request();
        assert_eq!(val["op"].as_str(), Some("fit_model_validation"));
        assert_eq!(val["scope"].as_str(), Some("validation"));
    }
}
