use crate::interactive_plot::{format_tick, nice_ticks, read_f64_vec};
use crate::{i18n::t, model::ReportNode, payload::Value};
use eframe::egui::{self, Align2, Color32, FontId, Rect, Sense, Shape, Stroke, Ui, pos2, vec2};

pub(super) fn table(ui: &mut Ui, node: &ReportNode) {
    let summary = node.meta["presentation"] == "control_summary" && node.columns.len() == 2;
    let background = if ui.visuals().dark_mode { Color32::from_gray(53) } else { Color32::from_gray(235) };
    let ink = ui.visuals().text_color();
    let font = egui::TextStyle::Body.resolve(ui.style());
    let row_height = font.size + 5.0;
    let width = |text: &str| ui.painter().layout_no_wrap(text.to_owned(), font.clone(), ink).size().x.ceil() + 10.0;
    let headers: Vec<_> = node.columns.iter().map(|name| match name.as_str() {
        "Points plotted" => "Points\nplotted",
        "Subgroup Size" => "Subgroup\nSize",
        "Expected Within %" => "Expected\nWithin %",
        "Expected Overall %" => "Expected\nOverall %",
        _ => name.as_str(),
    }).collect();
    let mut widths: Vec<_> = headers.iter().map(|header| if summary { 0.0 } else { width(header) }).collect();
    for row in &node.rows {
        for (space, cell) in widths.iter_mut().zip(row) { *space = (*space).max(width(cell)); }
    }
    let header_height = if summary { 0.0 } else if headers.iter().any(|label| label.contains('\n')) { row_height * 2.0 } else { row_height };
    let size = vec2(widths.iter().sum(), header_height + row_height * node.rows.len() as f32);
    let (area, _) = ui.allocate_exact_size(size, Sense::hover());
    if !ui.is_rect_visible(area) { return; }
    let painter = ui.painter_at(area);
    let mut left = area.left();
    for (index, (&space, header)) in widths.iter().zip(headers).enumerate() {
        let numeric = index != 0 && node.rows.iter().any(|row| row.get(index).is_some_and(|cell| cell.parse::<f64>().is_ok()));
        let anchor = if numeric { Align2::RIGHT_CENTER } else { Align2::LEFT_CENTER };
        let position = if numeric { left + space - 4.0 } else { left + 4.0 };
        if !summary {
            let cell = Rect::from_min_size(pos2(left, area.top()), vec2(space - 1.0, header_height));
            painter.rect_filled(cell, 0, background);
            painter.text(pos2(position, cell.center().y), anchor, header, font.clone(), ui.visuals().strong_text_color());
        }
        for (row_index, row) in node.rows.iter().enumerate() {
            let Some(value) = row.get(index) else { continue; };
            let top = area.top() + header_height + row_height * row_index as f32;
            if index == 0 { painter.rect_filled(Rect::from_min_size(pos2(left, top), vec2(space, row_height)), 0, background); }
            painter.text(pos2(position, top + row_height * 0.5), anchor, value, font.clone(), ink);
        }
        left += space;
    }
}

pub(super) fn histogram(ui: &mut Ui, meta: &Value) {
    let data = &meta["control_histogram"];
    let counts = read_f64_vec(&data["counts"]);
    let total: f64 = counts.iter().sum();
    let (Some(low), Some(width), Some(mean)) = (data["low"].as_f64(), data["width"].as_f64(), data["mean"].as_f64()) else { return; };
    let (Some(within), Some(overall)) = (meta["within_sigma"].as_f64(), meta["overall_sigma"].as_f64()) else { return; };
    if total <= 0.0 || width <= 0.0 || within <= 0.0 || overall <= 0.0 { return; }
    let limits = [("lsl", "LSL", super::RED), ("target", t("Target", "目标值"), Color32::DARK_GREEN), ("usl", "USL", super::RED)];
    let mut minimum = low.min(mean - 3.0 * overall.max(within));
    let mut maximum = (low + width * counts.len() as f64).max(mean + 3.0 * overall.max(within));
    for (key, _, _) in limits {
        if let Some(limit) = meta[key].as_f64() {
            minimum = minimum.min(limit);
            maximum = maximum.max(limit);
        }
    }
    let normal = |value: f64, sigma: f64| (-0.5 * ((value - mean) / sigma).powi(2)).exp() / (sigma * std::f64::consts::TAU.sqrt());
    let density = |count: f64| count / (width * total);
    let peak = counts.iter().copied().map(density).fold(normal(mean, overall.min(within)), f64::max) * 1.12;
    let (area, response) = ui.allocate_exact_size(vec2(ui.available_width().clamp(224.0, 405.0), 197.0), Sense::hover());
    if !ui.is_rect_visible(area) { return; }
    let plot = Rect::from_min_max(area.min + vec2(10.0, 22.0), area.max - vec2(81.0, 38.0));
    let painter = ui.painter_at(area);
    let ink = ui.visuals().text_color();
    let font = FontId::proportional(12.0);
    let x_pos = |value: f64| plot.left() + plot.width() * ((value - minimum) / (maximum - minimum)) as f32;
    let y_pos = |value: f64| plot.bottom() - plot.height() * (value / peak) as f32;
    painter.rect_filled(plot, 0, Color32::WHITE);
    for (index, &count) in counts.iter().enumerate() {
        let left = low + width * index as f64;
        let bar = Rect::from_min_max(pos2(x_pos(left), y_pos(density(count))), pos2(x_pos(left + width), plot.bottom()));
        painter.rect_filled(bar, 0, Color32::from_rgb(188, 207, 188));
        painter.rect_stroke(bar, 0, (0.7_f32, Color32::GRAY), egui::StrokeKind::Inside);
        if response.hover_pos().is_some_and(|point| bar.contains(point)) {
            response.clone().on_hover_text_at_pointer(format!("{} – {}: {count}", format_tick(left), format_tick(left + width)));
        }
    }
    painter.rect_stroke(plot, 0, (1.0_f32, Color32::LIGHT_GRAY), egui::StrokeKind::Inside);
    for tick in nice_ticks(minimum, maximum, 4) {
        painter.text(pos2(x_pos(tick), plot.bottom() + 2.0), Align2::CENTER_TOP, format_tick(tick), font.clone(), ink);
    }
    painter.text(area.center_bottom() - vec2(35.0, 0.0), Align2::CENTER_BOTTOM, meta["column"].as_str().unwrap_or_default(), font.clone(), ink);
    for (key, label, color) in limits {
        if let Some(limit) = meta[key].as_f64() {
            painter.vline(x_pos(limit), plot.y_range(), (1.5_f32, color));
            painter.text(pos2(x_pos(limit), plot.top() - 2.0), Align2::CENTER_BOTTOM, label, font.clone(), ink);
        }
    }
    let legend = plot.right_top() + vec2(8.0, 0.0);
    painter.text(legend, Align2::LEFT_TOP, t("Density", "密度"), font.clone(), ink);
    for (sigma, dashed, label, offset) in [(overall, true, t("Overall", "总体"), 28.0), (within, false, t("Within", "组内"), 49.0)] {
        let curve: Vec<_> = (0..=160).map(|step| {
            let value = minimum + (maximum - minimum) * f64::from(step) / 160.0;
            pos2(x_pos(value), y_pos(normal(value, sigma)))
        }).collect();
        let start = legend + vec2(0.0, offset);
        let sample = [start, start + vec2(15.0, 0.0)];
        if dashed {
            painter.extend(Shape::dashed_line(&curve, (1.5_f32, Color32::BLACK), 3.0, 2.0));
            painter.extend(Shape::dashed_line(&sample, (1.5_f32, ink), 3.0, 2.0));
        } else {
            let stroke = Stroke::new(1.4_f32, Color32::from_rgb(55, 137, 231));
            painter.add(Shape::line(curve, stroke));
            painter.line_segment(sample, stroke);
        }
        painter.text(start + vec2(18.0, 0.0), Align2::LEFT_CENTER, label, font.clone(), ink);
    }
}
