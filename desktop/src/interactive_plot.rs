//! Interactive vector diagnostic plots for Fit Model / Fit Group reports.
//!
//! Supports direct axis panning/stretching by dragging the X/Y axes or plot canvas,
//! mouse-wheel zoom, double-click reset, point hover readouts, row-state colors/markers
//! (including red star/asterisk outlier markers), and click-to-edit plot & axis titles.

use crate::{i18n::t, native, payload::Value};
use eframe::egui::{self, Align2, Color32, FontId, Pos2, Rect, RichText, Sense, Shape, Stroke, Ui, Vec2};

#[derive(Clone, Debug)]
struct PlotState {
    x_min: f64,
    x_max: f64,
    y_min: f64,
    y_max: f64,
    default_x: (f64, f64),
    default_y: (f64, f64),
    title: String,
    xlabel: String,
    ylabel: String,
    default_title: String,
    default_xlabel: String,
    default_ylabel: String,
    editing: EditTarget,
    edit_buf: String,
    focus_edit: bool,
    custom_w: Option<f32>,
    custom_h: Option<f32>,
    brush_start: Option<Pos2>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum EditTarget {
    None,
    Title,
    XLabel,
    YLabel,
}

pub(crate) fn read_f64_vec(v: &Value) -> Vec<f64> {
    v.as_array()
        .map(|arr| {
            arr.iter()
                .map(|x| x.as_f64().unwrap_or(f64::NAN))
                .collect()
        })
        .unwrap_or_default()
}

fn read_i64_vec(v: &Value) -> Vec<i64> {
    v.as_array()
        .map(|arr| arr.iter().map(|x| x.as_i64().unwrap_or(0)).collect())
        .unwrap_or_default()
}

fn read_bool_vec(v: &Value) -> Vec<bool> {
    v.as_array()
        .map(|arr| arr.iter().map(|x| x.as_bool().unwrap_or(false)).collect())
        .unwrap_or_default()
}

fn read_str_vec(v: &Value) -> Vec<String> {
    v.as_array()
        .map(|arr| {
            arr.iter()
                .map(|x| x.as_str().unwrap_or("").to_owned())
                .collect()
        })
        .unwrap_or_default()
}

pub(crate) fn data_bounds(vals: &[f64], extra: &[f64]) -> (f64, f64) {
    data_bounds_iter(vals.iter().chain(extra).copied())
}

pub(crate) fn data_bounds_iter(values: impl Iterator<Item = f64>) -> (f64, f64) {
    let mut lo = f64::INFINITY;
    let mut hi = f64::NEG_INFINITY;
    for value in values {
        if value.is_finite() {
            if value < lo {
                lo = value;
            }
            if value > hi {
                hi = value;
            }
        }
    }
    if !lo.is_finite() || !hi.is_finite() {
        return (-1.0, 1.0);
    }
    if (hi - lo).abs() < 1e-12 {
        let pad = (lo.abs() * 0.1).max(1.0);
        return (lo - pad, hi + pad);
    }
    let pad = (hi - lo) * 0.06;
    (lo - pad, hi + pad)
}

fn read_range(v: &Value) -> Option<(f64, f64)> {
    let arr = v.as_array()?;
    if arr.len() != 2 {
        return None;
    }
    let lo = arr[0].as_f64()?;
    let hi = arr[1].as_f64()?;
    if lo.is_finite() && hi.is_finite() && hi > lo {
        Some((lo, hi))
    } else {
        None
    }
}

pub(crate) fn nice_ticks(min: f64, max: f64, target_count: usize) -> Vec<f64> {
    if !min.is_finite() || !max.is_finite() || max <= min {
        return vec![];
    }
    let span = max - min;
    let raw_step = span / (target_count.max(2) as f64);
    let mag = 10.0_f64.powf(raw_step.log10().floor());
    let norm = raw_step / mag;
    let nice = if norm <= 1.5 {
        1.0
    } else if norm <= 3.0 {
        2.0
    } else if norm <= 7.0 {
        5.0
    } else {
        10.0
    };
    let step = nice * mag;
    if !step.is_finite() || step <= 0.0 {
        return vec![];
    }
    let start = (min / step).ceil() * step;
    let mut ticks = Vec::new();
    let mut t = start;
    let mut guard = 0;
    while t <= max + step * 1e-6 && guard < 32 {
        let clean = if t.abs() < step * 1e-9 { 0.0 } else { t };
        ticks.push(clean);
        t += step;
        guard += 1;
    }
    ticks
}

pub(crate) fn format_tick(v: f64) -> String {
    if !v.is_finite() {
        return String::new();
    }
    if v.abs() < 1e-12 {
        return "0".into();
    }
    if v.abs() >= 1e5 || (v.abs() > 0.0 && v.abs() < 1e-3) {
        return format!("{v:.2e}");
    }
    let s = format!("{v:.4}");
    let trimmed = s.trim_end_matches('0').trim_end_matches('.');
    if trimmed == "-0" {
        "0".into()
    } else {
        trimmed.to_owned()
    }
}

fn row_color(code: i64) -> Color32 {
    const PALETTE: [[u8; 3]; 12] = [
        [75, 117, 177],
        [214, 70, 61],
        [58, 148, 95],
        [171, 100, 190],
        [224, 151, 43],
        [58, 165, 176],
        [207, 107, 153],
        [129, 119, 72],
        [100, 100, 100],
        [65, 75, 150],
        [155, 57, 77],
        [72, 134, 133],
    ];
    if code <= 0 {
        Color32::BLACK
    } else {
        let rgb = PALETTE[((code - 1) as usize) % PALETTE.len()];
        Color32::from_rgb(rgb[0], rgb[1], rgb[2])
    }
}

fn paint_marker(painter: &egui::Painter, center: Pos2, color: Color32, marker: i64) {
    match marker {
        0 => {
            painter.circle_filled(center, 2.5, color);
        }
        9 => {
            // Crisp 6-spoke asterisk / star matching outlier emphasis
            let r = 4.6_f32;
            let stroke = Stroke::new(1.15_f32, color);
            for k in 0..3 {
                let ang = (k as f32) * std::f32::consts::FRAC_PI_3;
                let d = Vec2::new(ang.cos() * r, ang.sin() * r);
                painter.line_segment([center - d, center + d], stroke);
            }
        }
        1 => {
            painter.circle_filled(center, 3.2, color);
        }
        2 => {
            painter.rect_filled(Rect::from_center_size(center, Vec2::splat(5.8)), 0.0, color);
        }
        3 => {
            let r = 3.8_f32;
            painter.add(Shape::convex_polygon(
                vec![
                    center + Vec2::new(0.0, -r),
                    center + Vec2::new(r, r * 0.85),
                    center + Vec2::new(-r, r * 0.85),
                ],
                color,
                Stroke::NONE,
            ));
        }
        4 => {
            let r = 3.8_f32;
            painter.add(Shape::convex_polygon(
                vec![
                    center + Vec2::new(0.0, -r),
                    center + Vec2::new(r, 0.0),
                    center + Vec2::new(0.0, r),
                    center + Vec2::new(-r, 0.0),
                ],
                color,
                Stroke::NONE,
            ));
        }
        5 => {
            let r = 3.8_f32;
            let st = Stroke::new(1.2_f32, color);
            painter.line_segment([center + Vec2::new(-r, 0.0), center + Vec2::new(r, 0.0)], st);
            painter.line_segment([center + Vec2::new(0.0, -r), center + Vec2::new(0.0, r)], st);
        }
        6 => {
            let r = 3.4_f32;
            let st = Stroke::new(1.2_f32, color);
            painter.line_segment([center + Vec2::new(-r, -r), center + Vec2::new(r, r)], st);
            painter.line_segment([center + Vec2::new(-r, r), center + Vec2::new(r, -r)], st);
        }
        7 => {
            painter.circle_stroke(center, 3.3, Stroke::new(1.1_f32, color));
        }
        8 => {
            painter.rect_stroke(
                Rect::from_center_size(center, Vec2::splat(6.0)),
                0.0,
                Stroke::new(1.1_f32, color),
                egui::StrokeKind::Middle,
            );
        }
        _ => {
            painter.circle_filled(center, 2.8, color);
        }
    }
}

fn paint_dashed_polyline(painter: &egui::Painter, pts: &[Pos2], stroke: Stroke) {
    if pts.len() < 2 {
        return;
    }
    let dash = 5.0_f32;
    let gap = 3.5_f32;
    let mut draw = true;
    let mut remain = dash;
    for win in pts.windows(2) {
        let mut a = win[0];
        let b = win[1];
        let mut seg_len = a.distance(b);
        if seg_len < 1e-4 {
            continue;
        }
        let dir = (b - a) / seg_len;
        while seg_len > 0.0 {
            let step = seg_len.min(remain);
            let next = a + dir * step;
            if draw {
                painter.line_segment([a, next], stroke);
            }
            a = next;
            seg_len -= step;
            remain -= step;
            if remain <= 1e-4 {
                draw = !draw;
                remain = if draw { dash } else { gap };
            }
        }
    }
}

pub fn take_selection(ui: &Ui) -> Option<Value> {
    ui.data_mut(|data| data.remove_temp(egui::Id::new("graph_builder_selection")))
}

/// Render an interactive diagnostic plot if `meta["interactive"]` is present.
/// Returns `true` if rendered interactively (so the caller skips PNG fallback).
pub fn show(ui: &mut Ui, id_key: egui::Id, meta: &Value, max_width: f32) -> bool {
    let spec = &meta["interactive"];
    if !matches!(spec, Value::Object(_)) {
        return false;
    }
    let kind = spec["kind"].as_str().unwrap_or("");
    if kind.is_empty() {
        return false;
    }
    let xs = read_f64_vec(&spec["x"]);
    let ys = read_f64_vec(&spec["y"]);
    let rows = read_i64_vec(&spec["rows"]);
    let linked = kind == "graph_builder" && rows.len() == xs.len() && xs.len() == ys.len();
    let selected = read_bool_vec(&spec["selected"]);
    let hidden = read_bool_vec(&spec["hidden"]);
    let colors = read_i64_vec(&spec["colors"]);
    let markers = read_i64_vec(&spec["markers"]);
    let curve_x = read_f64_vec(&spec["curve_x"]);
    let curve_y = read_f64_vec(&spec["curve_y"]);
    let lower = read_f64_vec(&spec["lower"]);
    let upper = read_f64_vec(&spec["upper"]);
    let mean_resp = spec["mean_response"].as_f64().filter(|v| v.is_finite());
    let zero_line = spec["zero_line"].as_bool().unwrap_or(false);
    let dashed_band = spec["dashed_band"].as_bool().unwrap_or(false);
    let indiv_limit = spec["indiv_limit"].as_f64().filter(|v| v.is_finite());
    let bonf_limit = spec["bonferroni_limit"].as_f64().filter(|v| v.is_finite());
    let tick_x = read_f64_vec(&spec["tick_x"]);
    let tick_labels = read_str_vec(&spec["tick_labels"]);

    let default_x = read_range(&spec["x_range"]).unwrap_or_else(|| data_bounds(&xs, &curve_x));
    let default_y = read_range(&spec["y_range"]).unwrap_or_else(|| {
        let mut extra = Vec::new();
        if let Some(m) = mean_resp {
            extra.push(m);
        }
        if zero_line {
            extra.push(0.0);
        }
        data_bounds(&ys, &extra)
    });
    let default_title = spec["title"].as_str().unwrap_or("").to_owned();
    let default_xlabel = spec["xlabel"].as_str().unwrap_or("").to_owned();
    let default_ylabel = spec["ylabel"].as_str().unwrap_or("").to_owned();

    let state_id = id_key.with("interactive_plot_state");
    let mut state = ui
        .ctx()
        .data_mut(|d| d.get_temp::<PlotState>(state_id))
        .unwrap_or_else(|| PlotState {
            x_min: default_x.0,
            x_max: default_x.1,
            y_min: default_y.0,
            y_max: default_y.1,
            default_x,
            default_y,
            title: default_title.clone(),
            xlabel: default_xlabel.clone(),
            ylabel: default_ylabel.clone(),
            default_title: default_title.clone(),
            default_xlabel: default_xlabel.clone(),
            default_ylabel: default_ylabel.clone(),
            editing: EditTarget::None,
            edit_buf: String::new(),
            focus_edit: false,
            custom_w: None,
            custom_h: None,
            brush_start: None,
        });

    let default_plot_w = match kind {
        "graph_builder" => max_width.clamp(280.0, 620.0),
        "effect_leverage" => max_width.min(278.0).max(220.0),
        "actual_by_predicted" => max_width.min(355.0).max(270.0),
        _ => max_width.min(410.0).max(280.0),
    };
    let default_plot_h = match kind {
        "graph_builder" => 325.0_f32,
        "effect_leverage" => 168.0_f32,
        "actual_by_predicted" => 225.0_f32,
        "residual_normal_quantile" => 235.0_f32,
        _ => 175.0_f32,
    };
    let plot_w = state.custom_w.unwrap_or(default_plot_w).clamp(180.0, 780.0);
    let plot_h = state.custom_h.unwrap_or(default_plot_h).clamp(110.0, 560.0);

    let has_title = !state.title.trim().is_empty() || state.editing == EditTarget::Title;
    let top_pad = if has_title { 24.0_f32 } else { 8.0_f32 };
    let tick_font = FontId::proportional(11.0);
    let y_ticks = nice_ticks(state.y_min, state.y_max, 6);
    let max_ytick_w = y_ticks
        .iter()
        .map(|&ty| {
            ui.painter()
                .layout_no_wrap(format_tick(ty), tick_font.clone(), Color32::BLACK)
                .size()
                .x
        })
        .fold(14.0_f32, f32::max);
    let ylabel_w = 18.0_f32;
    let left_margin = (ylabel_w + max_ytick_w + 14.0).clamp(40.0, 68.0);
    let right_pad = 12.0_f32;
    let x_tick_h = if !tick_x.is_empty() { 34.0_f32 } else { 20.0_f32 };
    let xlabel_lines = state.xlabel.lines().count().max(1) as f32;
    let bottom_margin = x_tick_h + xlabel_lines * 15.5 + 10.0;
    let total_size = Vec2::new(plot_w, top_pad + plot_h + bottom_margin);

    let (outer_rect, _) = ui.allocate_exact_size(total_size, Sense::hover());
    let plot_rect = Rect::from_min_max(
        Pos2::new(outer_rect.left() + left_margin, outer_rect.top() + top_pad),
        Pos2::new(
            (outer_rect.right() - right_pad).max(outer_rect.left() + left_margin + 80.0),
            outer_rect.top() + top_pad + plot_h,
        ),
    );
    let x_axis_rect = Rect::from_min_max(
        Pos2::new(plot_rect.left(), plot_rect.bottom()),
        Pos2::new(plot_rect.right(), plot_rect.bottom() + x_tick_h),
    );
    let ylabel_right = (plot_rect.left() - max_ytick_w - 8.0).max(outer_rect.left() + ylabel_w);
    let y_axis_rect = Rect::from_min_max(
        Pos2::new(ylabel_right, plot_rect.top()),
        Pos2::new(plot_rect.left(), plot_rect.bottom()),
    );
    let xlabel_rect = Rect::from_min_max(
        Pos2::new(plot_rect.left() - 6.0, x_axis_rect.bottom()),
        Pos2::new(plot_rect.right() + 6.0, outer_rect.bottom()),
    );
    let ylabel_rect = Rect::from_min_max(
        Pos2::new((ylabel_right - ylabel_w).max(outer_rect.left()), plot_rect.top()),
        Pos2::new(ylabel_right, plot_rect.bottom()),
    );
    let title_rect = Rect::from_min_max(
        Pos2::new(plot_rect.left(), outer_rect.top()),
        Pos2::new(plot_rect.right(), plot_rect.top()),
    );
    let grip_rect = Rect::from_min_max(
        Pos2::new(
            (plot_rect.right() - 14.0).max(plot_rect.left()),
            (plot_rect.bottom() - 14.0).max(plot_rect.top()),
        ),
        plot_rect.right_bottom(),
    );

    // Interactions: canvas pan/zoom, X-axis drag/stretch, Y-axis drag/stretch, bottom-right resize grip
    let canvas_resp = ui.interact(
        plot_rect,
        state_id.with("canvas"),
        Sense::click_and_drag(),
    );
    let grip_resp = ui.interact(
        grip_rect,
        state_id.with("resize_grip"),
        Sense::click_and_drag(),
    );
    let x_axis_resp = ui.interact(
        x_axis_rect,
        state_id.with("x_axis"),
        Sense::click_and_drag(),
    );
    let y_axis_resp = ui.interact(
        y_axis_rect,
        state_id.with("y_axis"),
        Sense::click_and_drag(),
    );
    let xlabel_resp = ui.interact(xlabel_rect, state_id.with("xlabel"), Sense::click());
    let ylabel_resp = ui.interact(ylabel_rect, state_id.with("ylabel"), Sense::click());
    let title_resp = if has_title {
        Some(ui.interact(title_rect, state_id.with("title"), Sense::click()))
    } else {
        None
    };

    if grip_resp.hovered() || grip_resp.dragged() {
        ui.ctx().set_cursor_icon(egui::CursorIcon::ResizeNwSe);
    } else if canvas_resp.hovered() {
        ui.ctx().set_cursor_icon(if linked {
            egui::CursorIcon::Crosshair
        } else if canvas_resp.dragged() {
            egui::CursorIcon::Grabbing
        } else {
            egui::CursorIcon::Grab
        });
    } else if x_axis_resp.hovered() || x_axis_resp.dragged() {
        ui.ctx().set_cursor_icon(egui::CursorIcon::ResizeHorizontal);
    } else if y_axis_resp.hovered() || y_axis_resp.dragged() {
        ui.ctx().set_cursor_icon(egui::CursorIcon::ResizeVertical);
    } else if xlabel_resp.hovered()
        || ylabel_resp.hovered()
        || title_resp.as_ref().is_some_and(|r| r.hovered())
    {
        ui.ctx().set_cursor_icon(egui::CursorIcon::Text);
    }

    if grip_resp.dragged_by(egui::PointerButton::Primary) {
        let d = grip_resp.drag_delta();
        state.custom_w = Some((plot_w + d.x).clamp(180.0, 780.0));
        state.custom_h = Some((plot_h + d.y).clamp(110.0, 560.0));
    }
    if grip_resp.double_clicked() {
        state.custom_w = None;
        state.custom_h = None;
    }

    // Pan / stretch axes
    let dx_per_px = (state.x_max - state.x_min) / plot_rect.width().max(1.0) as f64;
    let dy_per_px = (state.y_max - state.y_min) / plot_rect.height().max(1.0) as f64;

    if linked && canvas_resp.drag_started_by(egui::PointerButton::Primary) {
        state.brush_start = ui.input(|input| input.pointer.press_origin());
    }
    if !linked && canvas_resp.dragged_by(egui::PointerButton::Primary) && !grip_resp.dragged() {
        let d = canvas_resp.drag_delta();
        let shift_x = -(d.x as f64) * dx_per_px;
        let shift_y = (d.y as f64) * dy_per_px;
        state.x_min += shift_x;
        state.x_max += shift_x;
        state.y_min += shift_y;
        state.y_max += shift_y;
    }

    if x_axis_resp.dragged_by(egui::PointerButton::Primary) {
        let d = x_axis_resp.drag_delta();
        let pos = x_axis_resp
            .interact_pointer_pos()
            .unwrap_or(x_axis_rect.center());
        let frac = ((pos.x - plot_rect.left()) / plot_rect.width().max(1.0)).clamp(0.0, 1.0);
        if frac < 0.25 {
            // Stretch left bound while anchoring right bound
            let scale = (-d.x as f64 / plot_rect.width().max(1.0) as f64).exp();
            let span = ((state.x_max - state.x_min) * scale).clamp(1e-9, 1e12);
            state.x_min = state.x_max - span;
        } else if frac > 0.75 {
            // Stretch right bound while anchoring left bound
            let scale = (d.x as f64 / plot_rect.width().max(1.0) as f64).exp();
            let span = ((state.x_max - state.x_min) * scale).clamp(1e-9, 1e12);
            state.x_max = state.x_min + span;
        } else {
            let shift = -(d.x as f64) * dx_per_px;
            state.x_min += shift;
            state.x_max += shift;
        }
    }

    if y_axis_resp.dragged_by(egui::PointerButton::Primary) {
        let d = y_axis_resp.drag_delta();
        let pos = y_axis_resp
            .interact_pointer_pos()
            .unwrap_or(y_axis_rect.center());
        let frac = ((pos.y - plot_rect.top()) / plot_rect.height().max(1.0)).clamp(0.0, 1.0);
        if frac < 0.25 {
            // Stretch upper bound while anchoring lower bound
            let scale = (d.y as f64 / plot_rect.height().max(1.0) as f64).exp();
            let span = ((state.y_max - state.y_min) * scale).clamp(1e-9, 1e12);
            state.y_max = state.y_min + span;
        } else if frac > 0.75 {
            // Stretch lower bound while anchoring upper bound
            let scale = (-d.y as f64 / plot_rect.height().max(1.0) as f64).exp();
            let span = ((state.y_max - state.y_min) * scale).clamp(1e-9, 1e12);
            state.y_min = state.y_max - span;
        } else {
            let shift = (d.y as f64) * dy_per_px;
            state.y_min += shift;
            state.y_max += shift;
        }
    }

    // Scroll-wheel zoom on axes (with Ctrl on canvas so normal page scroll is unaffected)
    let scroll_y = ui.input(|i| i.smooth_scroll_delta.y);
    let ctrl = ui.input(|i| i.modifiers.ctrl || i.modifiers.command);
    if scroll_y.abs() > 0.1 {
        let factor = (-scroll_y as f64 * 0.004).exp().clamp(0.5, 2.0);
        if x_axis_resp.hovered() || (canvas_resp.hovered() && ctrl) {
            let mid = 0.5 * (state.x_min + state.x_max);
            let half = (0.5 * (state.x_max - state.x_min) * factor).clamp(1e-9, 1e12);
            state.x_min = mid - half;
            state.x_max = mid + half;
        }
        if y_axis_resp.hovered() || (canvas_resp.hovered() && ctrl) {
            let mid = 0.5 * (state.y_min + state.y_max);
            let half = (0.5 * (state.y_max - state.y_min) * factor).clamp(1e-9, 1e12);
            state.y_min = mid - half;
            state.y_max = mid + half;
        }
    }

    if canvas_resp.double_clicked() || x_axis_resp.double_clicked() || y_axis_resp.double_clicked() {
        state.x_min = state.default_x.0;
        state.x_max = state.default_x.1;
        state.y_min = state.default_y.0;
        state.y_max = state.default_y.1;
    }

    // Click-to-edit axis / plot titles
    if xlabel_resp.clicked() {
        state.editing = EditTarget::XLabel;
        state.edit_buf = state.xlabel.clone();
        state.focus_edit = true;
    } else if ylabel_resp.clicked() {
        state.editing = EditTarget::YLabel;
        state.edit_buf = state.ylabel.clone();
        state.focus_edit = true;
    } else if title_resp.as_ref().is_some_and(|r| r.clicked()) {
        state.editing = EditTarget::Title;
        state.edit_buf = state.title.clone();
        state.focus_edit = true;
    }

    // Right-click context menu on plot or axes
    let ctx_menu = |ui: &mut Ui, st: &mut PlotState| {
        if ui.button(t("Edit X Axis Title...", "编辑 X 轴标题...")).clicked() {
            st.editing = EditTarget::XLabel;
            st.edit_buf = st.xlabel.clone();
            st.focus_edit = true;
            ui.close();
        }
        if ui.button(t("Edit Y Axis Title...", "编辑 Y 轴标题...")).clicked() {
            st.editing = EditTarget::YLabel;
            st.edit_buf = st.ylabel.clone();
            st.focus_edit = true;
            ui.close();
        }
        if ui.button(t("Edit Plot Title...", "编辑图标题...")).clicked() {
            st.editing = EditTarget::Title;
            st.edit_buf = st.title.clone();
            st.focus_edit = true;
            ui.close();
        }
        ui.separator();
        if ui.button(t("Reset Axes", "重置坐标轴")).clicked() {
            st.x_min = st.default_x.0;
            st.x_max = st.default_x.1;
            st.y_min = st.default_y.0;
            st.y_max = st.default_y.1;
            ui.close();
        }
        if ui.button(t("Reset Size", "恢复默认大小")).clicked() {
            st.custom_w = None;
            st.custom_h = None;
            ui.close();
        }
        if ui.button(t("Reset Titles", "恢复默认标题")).clicked() {
            st.title = st.default_title.clone();
            st.xlabel = st.default_xlabel.clone();
            st.ylabel = st.default_ylabel.clone();
            st.editing = EditTarget::None;
            ui.close();
        }
    };
    canvas_resp.context_menu(|ui| ctx_menu(ui, &mut state));
    x_axis_resp.context_menu(|ui| ctx_menu(ui, &mut state));
    y_axis_resp.context_menu(|ui| ctx_menu(ui, &mut state));

    // Coordinate transforms
    let to_screen = |x: f64, y: f64| -> Pos2 {
        let tx = ((x - state.x_min) / (state.x_max - state.x_min).max(1e-12)) as f32;
        let ty = ((y - state.y_min) / (state.y_max - state.y_min).max(1e-12)) as f32;
        Pos2::new(
            plot_rect.left() + tx * plot_rect.width(),
            plot_rect.bottom() - ty * plot_rect.height(),
        )
    };

    let painter = ui.painter().clone();
    let dark = ui.visuals().dark_mode;
    let bg = if dark { Color32::from_gray(28) } else { Color32::WHITE };
    let border_col = if dark { Color32::from_gray(110) } else { Color32::from_gray(165) };
    let text_col = if dark { Color32::from_gray(225) } else { Color32::from_gray(30) };

    // Frame background
    painter.rect_filled(plot_rect, 0.0, bg);

    // Clipped plot interior
    let clip = painter.with_clip_rect(plot_rect);

    // Reference lines
    if let Some(m) = mean_resp {
        let py = to_screen(state.x_min, m).y;
        clip.line_segment(
            [Pos2::new(plot_rect.left(), py), Pos2::new(plot_rect.right(), py)],
            Stroke::new(1.1_f32, Color32::from_rgb(65, 105, 255)),
        );
    }
    if zero_line {
        let py = to_screen(state.x_min, 0.0).y;
        clip.line_segment(
            [Pos2::new(plot_rect.left(), py), Pos2::new(plot_rect.right(), py)],
            Stroke::new(1.15_f32, Color32::from_rgb(66, 128, 224)),
        );
    }
    if let Some(iv) = indiv_limit {
        for sgn in [-1.0, 1.0] {
            let py = to_screen(state.x_min, sgn * iv).y;
            clip.line_segment(
                [Pos2::new(plot_rect.left(), py), Pos2::new(plot_rect.right(), py)],
                Stroke::new(1.05_f32, Color32::from_rgb(46, 158, 82)),
            );
        }
    }
    if let Some(bv) = bonf_limit {
        for sgn in [-1.0, 1.0] {
            let py = to_screen(state.x_min, sgn * bv).y;
            clip.line_segment(
                [Pos2::new(plot_rect.left(), py), Pos2::new(plot_rect.right(), py)],
                Stroke::new(1.05_f32, Color32::from_rgb(217, 56, 71)),
            );
        }
    }

    // Confidence band & regression line
    if curve_x.len() >= 2 && curve_y.len() == curve_x.len() {
        let has_band = lower.len() == curve_x.len() && upper.len() == curve_x.len();
        if has_band {
            let mut lo_pts = Vec::with_capacity(curve_x.len());
            let mut hi_pts = Vec::with_capacity(curve_x.len());
            for i in 0..curve_x.len() {
                if curve_x[i].is_finite() && lower[i].is_finite() && upper[i].is_finite() {
                    lo_pts.push(to_screen(curve_x[i], lower[i]));
                    hi_pts.push(to_screen(curve_x[i], upper[i]));
                }
            }
            if dashed_band {
                let st = Stroke::new(1.0_f32, Color32::from_rgb(214, 64, 76));
                paint_dashed_polyline(&clip, &lo_pts, st);
                paint_dashed_polyline(&clip, &hi_pts, st);
            } else if lo_pts.len() >= 2 {
                let band_fill = Color32::from_rgba_unmultiplied(220, 42, 52, 34);
                for k in 0..(lo_pts.len() - 1) {
                    clip.add(Shape::convex_polygon(
                        vec![lo_pts[k], lo_pts[k + 1], hi_pts[k + 1], hi_pts[k]],
                        band_fill,
                        Stroke::NONE,
                    ));
                }
                let edge_st = Stroke::new(0.8_f32, Color32::from_rgba_unmultiplied(220, 42, 52, 110));
                clip.add(Shape::line(lo_pts, edge_st));
                clip.add(Shape::line(hi_pts, edge_st));
            }
        }
        let line_pts: Vec<Pos2> = curve_x
            .iter()
            .zip(&curve_y)
            .filter(|(x, y)| x.is_finite() && y.is_finite())
            .map(|(&x, &y)| to_screen(x, y))
            .collect();
        if line_pts.len() >= 2 {
            clip.add(Shape::line(
                line_pts,
                Stroke::new(1.5_f32, Color32::from_rgb(210, 32, 42)),
            ));
        }
    } else if kind == "actual_by_predicted" {
        let p0 = to_screen(state.x_min, state.x_min);
        let p1 = to_screen(state.x_max, state.x_max);
        clip.line_segment([p0, p1], Stroke::new(1.5_f32, Color32::from_rgb(210, 32, 42)));
    }

    // Scatter points + nearest hover detection
    let hover_pos = canvas_resp.hover_pos();
    let released = canvas_resp.drag_stopped_by(egui::PointerButton::Primary);
    let brush = state.brush_start.zip(canvas_resp.interact_pointer_pos())
        .map(|(start, end)| Rect::from_two_pos(start, end).intersect(plot_rect));
    let mut brushed = Vec::new();
    let accent = Color32::from_rgb(45, 115, 220);
    if let Some(rect) = brush {
        clip.rect_stroke(rect, 0.0, Stroke::new(1.2_f32, accent), egui::StrokeKind::Inside);
    }
    let mut nearest: Option<(usize, f32, Pos2)> = None;
    let n = xs.len().min(ys.len());
    for i in 0..n {
        if hidden.get(i).copied().unwrap_or(false) {
            continue;
        }
        let x = xs[i];
        let y = ys[i];
        if !x.is_finite() || !y.is_finite() {
            continue;
        }
        let p = to_screen(x, y);
        let c = row_color(colors.get(i).copied().unwrap_or(0));
        let m = markers.get(i).copied().unwrap_or(0);
        paint_marker(&clip, p, c, m);
        if linked {
            let inside = brush.is_some_and(|rect| rect.contains(p));
            if inside { brushed.push(rows[i]); }
            if inside || ((brush.is_none() || ctrl) && selected.get(i) == Some(&true)) {
                clip.circle_stroke(p, 5.5, Stroke::new(1.4_f32, accent));
            }
        }
        if let Some(hp) = hover_pos {
            let d = p.distance(hp);
            if d < 10.0 && nearest.is_none_or(|(_, bd, _)| d < bd) {
                nearest = Some((i, d, p));
            }
        }
    }
    if linked && (released || canvas_resp.clicked()) {
        state.brush_start = None;
        if !released && let Some((index, _, _)) = nearest {
            brushed.push(rows[index]);
        }
        if !released || brush.is_some() {
            let request = native!({"op":"select_row_range", "rows":brushed,
                "mode":if ctrl { "add" } else { "replace" }, "table_generation":spec["table_generation"],
                "data_version":spec["data_version"]});
            ui.data_mut(|data| data.insert_temp(egui::Id::new("graph_builder_selection"), request));
        }
    }
    if let Some((idx, _, pos)) = nearest {
        clip.circle_stroke(pos, 5.5, Stroke::new(1.2_f32, Color32::from_rgb(45, 115, 220)));
        let row_num = rows.get(idx).copied().unwrap_or((idx + 1) as i64);
        canvas_resp.on_hover_text(format!(
            "{} {row_num}\nX = {:.4}\nY = {:.4}",
            t("Row", "行"),
            xs[idx],
            ys[idx]
        ));
    }

    // Crisp outer border
    painter.rect_stroke(
        plot_rect,
        0.0,
        Stroke::new(1.0_f32, border_col),
        egui::StrokeKind::Inside,
    );

    // Subtle bottom-right resize grip indicator
    let grip_col = if grip_resp.hovered() || grip_resp.dragged() {
        Color32::from_rgb(65, 115, 200)
    } else if dark {
        Color32::from_gray(115)
    } else {
        Color32::from_gray(170)
    };
    for k in 0..3 {
        let off = 2.5 + k as f32 * 3.5;
        painter.line_segment(
            [
                Pos2::new(plot_rect.right() - off, plot_rect.bottom() - 1.5),
                Pos2::new(plot_rect.right() - 1.5, plot_rect.bottom() - off),
            ],
            Stroke::new(1.0_f32, grip_col),
        );
    }
    grip_resp.on_hover_text(t(
        "Drag to resize · Double-click to reset size",
        "拖动右下角放大/缩小 · 双击恢复默认大小",
    ));

    // X ticks
    if !tick_x.is_empty() && tick_x.len() == tick_labels.len() {
        let mut last_x = f32::NEG_INFINITY;
        for (tx, lbl) in tick_x.iter().zip(&tick_labels) {
            if *tx < state.x_min - 1e-9 || *tx > state.x_max + 1e-9 {
                continue;
            }
            let px = to_screen(*tx, state.y_min).x;
            painter.line_segment(
                [Pos2::new(px, plot_rect.bottom()), Pos2::new(px, plot_rect.bottom() + 4.0)],
                Stroke::new(1.0_f32, border_col),
            );
            if px - last_x >= 18.0 {
                let galley = painter.layout_no_wrap(lbl.clone(), FontId::proportional(9.5), text_col);
                let shape = egui::epaint::TextShape::new(
                    Pos2::new(px - 4.0, plot_rect.bottom() + 28.0),
                    galley,
                    text_col,
                )
                .with_angle(-std::f32::consts::FRAC_PI_2);
                painter.add(shape);
                last_x = px;
            }
        }
    } else {
        for tx in nice_ticks(state.x_min, state.x_max, 6) {
            let px = to_screen(tx, state.y_min).x;
            if px < plot_rect.left() - 1.0 || px > plot_rect.right() + 1.0 {
                continue;
            }
            painter.line_segment(
                [Pos2::new(px, plot_rect.bottom()), Pos2::new(px, plot_rect.bottom() + 4.0)],
                Stroke::new(1.0_f32, border_col),
            );
            painter.text(
                Pos2::new(px, plot_rect.bottom() + 6.0),
                Align2::CENTER_TOP,
                format_tick(tx),
                tick_font.clone(),
                text_col,
            );
        }
    }

    // Y ticks
    for ty in &y_ticks {
        let ty = *ty;
        let py = to_screen(state.x_min, ty).y;
        if py < plot_rect.top() - 1.0 || py > plot_rect.bottom() + 1.0 {
            continue;
        }
        painter.line_segment(
            [Pos2::new(plot_rect.left() - 4.0, py), Pos2::new(plot_rect.left(), py)],
            Stroke::new(1.0_f32, border_col),
        );
        painter.text(
            Pos2::new(plot_rect.left() - 6.0, py),
            Align2::RIGHT_CENTER,
            format_tick(ty),
            tick_font.clone(),
            text_col,
        );
    }

    // Optional top plot title
    if has_title {
        if state.editing == EditTarget::Title {
            show_inline_editor(ui, title_rect.shrink2(Vec2::new(4.0, 1.0)), &mut state, false);
        } else {
            painter.text(
                title_rect.center(),
                Align2::CENTER_CENTER,
                &state.title,
                FontId::proportional(12.5),
                text_col,
            );
        }
    }

    // X-axis label (click to edit inline, supports multi-line)
    if state.editing == EditTarget::XLabel {
        show_inline_editor(ui, xlabel_rect.shrink2(Vec2::new(2.0, 1.0)), &mut state, true);
    } else {
        if xlabel_resp.hovered() {
            painter.rect_stroke(
                xlabel_rect.shrink(1.0),
                2.0,
                Stroke::new(0.8_f32, Color32::from_rgb(130, 165, 200)),
                egui::StrokeKind::Inside,
            );
        }
        painter.text(
            xlabel_rect.center(),
            Align2::CENTER_CENTER,
            &state.xlabel,
            FontId::proportional(12.0),
            text_col,
        );
    }

    // Y-axis label (vertical rotated text; clicking opens inline editor)
    if state.editing == EditTarget::YLabel {
        let edit_rect = Rect::from_min_size(
            Pos2::new(outer_rect.left() + 4.0, plot_rect.center().y - 14.0),
            Vec2::new(plot_rect.width().min(220.0), 26.0),
        );
        show_inline_editor(ui, edit_rect, &mut state, false);
    } else {
        if ylabel_resp.hovered() {
            painter.rect_stroke(
                ylabel_rect.shrink(1.0),
                2.0,
                Stroke::new(0.8_f32, Color32::from_rgb(130, 165, 200)),
                egui::StrokeKind::Inside,
            );
        }
        let galley = painter.layout_no_wrap(state.ylabel.clone(), FontId::proportional(12.0), text_col);
        let pos = ylabel_rect.center() - galley.size() * 0.5;
        let shape = egui::epaint::TextShape::new(pos, galley, text_col)
            .with_angle_and_anchor(-std::f32::consts::FRAC_PI_2, Align2::CENTER_CENTER);
        painter.add(shape);
    }

    ui.ctx().data_mut(|d| d.insert_temp(state_id, state));
    true
}

fn show_inline_editor(ui: &mut Ui, rect: Rect, state: &mut PlotState, multiline: bool) {
    let mut commit = false;
    let mut cancel = false;
    let resp = ui.put(
        rect,
        if multiline {
            egui::TextEdit::multiline(&mut state.edit_buf)
                .desired_rows(2)
                .font(FontId::proportional(12.0))
                .frame(true)
        } else {
            egui::TextEdit::singleline(&mut state.edit_buf)
                .font(FontId::proportional(12.0))
                .frame(true)
        },
    );
    if state.focus_edit {
        resp.request_focus();
        state.focus_edit = false;
    }
    let enter_plain = ui.input(|i| i.key_pressed(egui::Key::Enter) && !i.modifiers.shift);
    let esc = ui.input(|i| i.key_pressed(egui::Key::Escape));
    if esc {
        cancel = true;
    } else if enter_plain && resp.has_focus() {
        commit = true;
    } else if resp.lost_focus() {
        commit = true;
    }
    if commit {
        // Trim any stray trailing newline added by plain Enter in multiline TextEdit
        let text = state.edit_buf.trim_end_matches('\n').to_owned();
        match state.editing {
            EditTarget::Title => state.title = text,
            EditTarget::XLabel => state.xlabel = text,
            EditTarget::YLabel => state.ylabel = text,
            EditTarget::None => {}
        }
        state.editing = EditTarget::None;
    } else if cancel {
        state.editing = EditTarget::None;
    }
}

#[allow(dead_code)]
fn _hint_text() -> RichText {
    RichText::new(t("Drag axes to pan/zoom · Click titles to edit", "拖动坐标轴平移/缩放 · 点击标题可编辑"))
}
