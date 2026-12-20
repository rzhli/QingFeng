//! Formula Editor: standalone OS window with function catalog, grouped columns,
//! constants, high-precision mathematical tree layout (smooth curved delimiters,
//! full-height radical vinculum, stacked fractions, compact matrix dimension
//! chips, vertical nested lists), and direct source-text editing.
use crate::{i18n::t, model::Snapshot, native, payload::Value};
use eframe::egui::{self, Color32, FontId, Pos2, Rect, RichText, Shape, Stroke, Ui};
use std::collections::HashSet;
use std::ops::Range;

pub struct FormulaEditor {
    pub generation: u64,
    pub column: String,
    pub name: String,
    pub formula: String,
    pub data_type: String,
    pub modeling_type: String,
    pub seed: u32,
    pub source: Value,
    pub preview: Value,
    pub pending: bool,
    pub error: String,
    search: String,
    column_search: String,
    selection: Range<usize>,
    selected_reference: String,
    selected_col_name: String,
    focus_editor: bool,
    focus_window: bool,
    close_after_apply: bool,
    applied: bool,
    structured_view: bool,
    imported_formula: bool,
    preview_open: bool,
    zoom: f32,
    expanded_matrices: HashSet<usize>,
}

fn group_label(group: &str) -> &str {
    match group {
        "Arithmetic" => t("Numeric", "数值"),
        "Mathematical" => t("Transcendental", "超越与数学"),
        "Conditional" => t("Conditional", "条件"),
        "Statistics" => t("Statistical", "统计"),
        "Column" => t("Column", "列"),
        "Row" => t("Row", "行"),
        "Missing" => t("Missing Values", "缺失值"),
        "Character" => t("Character", "字符"),
        "Random" => t("Random", "随机"),
        "Probability" => t("Probability", "概率"),
        "Iteration" => t("Iteration", "迭代"),
        _ => group,
    }
}

fn replace_chars(text: &mut String, range: Range<usize>, insertion: &str) -> Range<usize> {
    let len = text.chars().count();
    let start = range.start.min(len);
    let end = range.end.max(start).min(len);
    let byte = |index| {
        text.char_indices()
            .nth(index)
            .map_or(text.len(), |(i, _)| i)
    };
    let bytes = byte(start)..byte(end);
    text.replace_range(bytes, insertion);
    let cursor = start + insertion.chars().count();
    cursor..cursor
}

// ---------------------------------------------------------------------------
// High-Precision Formula AST Parser (handles multi-word functions, whitespace-
// delimited 2D numeric matrices, nested curly lists, and explicit parens)
// ---------------------------------------------------------------------------

#[derive(Clone, Debug)]
enum FExpr {
    Number(String),
    Text(String),
    Col(String),
    Ident(String),
    Missing,
    Neg(Box<FExpr>),
    Add(Vec<(bool, FExpr)>), // (is_subtracted, term)
    Mul(Vec<FExpr>),
    Div(Box<FExpr>, Box<FExpr>),
    Pow(Box<FExpr>, Box<FExpr>),
    BinOp(String, Box<FExpr>, Box<FExpr>),
    Call(String, Vec<FExpr>),
    Matrix {
        id: usize,
        rows: Vec<Vec<String>>,
    },
    List(Vec<FExpr>),
    Paren(Box<FExpr>),
}

#[derive(Clone, Debug, PartialEq)]
enum FTok {
    Num(String),
    Str(String),
    Col(String),
    Ident(String),
    Op(String),
    LParen,
    RParen,
    LBrack,
    RBrack,
    LBrace,
    RBrace,
    Comma,
    Semi,
    Dot,
    Eof,
}

fn lex_formula(src: &str) -> Vec<FTok> {
    let mut toks = Vec::new();
    let bytes = src.as_bytes();
    let n = bytes.len();
    let mut i = 0;
    while i < n {
        let b = bytes[i];
        if b.is_ascii_whitespace() {
            i += 1;
            continue;
        }
        // Quoted string literal
        if b == b'"' {
            i += 1;
            let mut s = String::new();
            while i < n {
                if bytes[i] == b'\\' && i + 1 < n {
                    s.push(bytes[i + 1] as char);
                    i += 2;
                } else if bytes[i] == b'"' {
                    i += 1;
                    break;
                } else {
                    let ch = src[i..].chars().next().unwrap();
                    s.push(ch);
                    i += ch.len_utf8();
                }
            }
            toks.push(FTok::Str(s));
            continue;
        }
        // Column reference :Name or :"Quoted Name"n
        if b == b':' {
            i += 1;
            if i < n && bytes[i] == b'"' {
                i += 1;
                let mut s = String::new();
                while i < n && bytes[i] != b'"' {
                    let ch = src[i..].chars().next().unwrap();
                    s.push(ch);
                    i += ch.len_utf8();
                }
                if i < n && bytes[i] == b'"' {
                    i += 1;
                }
                if i < n && bytes[i] == b'n' {
                    i += 1;
                }
                toks.push(FTok::Col(s));
            } else {
                let start = i;
                while i < n {
                    let ch = src[i..].chars().next().unwrap();
                    if ch.is_alphanumeric() || ch == '_' || ch == '%' {
                        i += ch.len_utf8();
                    } else {
                        break;
                    }
                }
                toks.push(FTok::Col(src[start..i].to_owned()));
            }
            continue;
        }
        // Number literal
        if b.is_ascii_digit() || (b == b'.' && i + 1 < n && bytes[i + 1].is_ascii_digit()) {
            let start = i;
            while i < n && (bytes[i].is_ascii_digit() || bytes[i] == b'.') {
                i += 1;
            }
            if i < n && (bytes[i] == b'e' || bytes[i] == b'E') {
                i += 1;
                if i < n && (bytes[i] == b'+' || bytes[i] == b'-') {
                    i += 1;
                }
                while i < n && bytes[i].is_ascii_digit() {
                    i += 1;
                }
            }
            toks.push(FTok::Num(src[start..i].to_owned()));
            continue;
        }
        if b == b'.' {
            toks.push(FTok::Dot);
            i += 1;
            continue;
        }
        // Identifier — merge multi-word function names before '('
        // e.g. "As Constant(", "t Quantile(", "Vec Quadratic(", "H Direct Product("
        let ch = src[i..].chars().next().unwrap();
        if ch.is_alphabetic() || ch == '_' {
            let start = i;
            while i < n {
                let c = src[i..].chars().next().unwrap();
                if c.is_alphanumeric() || c == '_' {
                    i += c.len_utf8();
                } else {
                    break;
                }
            }
            let mut end = i;
            loop {
                let mut j = end;
                while j < n && bytes[j] == b' ' {
                    j += 1;
                }
                if j > end && j < n {
                    let c = src[j..].chars().next().unwrap();
                    if c.is_alphabetic() {
                        let mut k = j;
                        while k < n {
                            let c2 = src[k..].chars().next().unwrap();
                            if c2.is_alphanumeric() || c2 == '_' {
                                k += c2.len_utf8();
                            } else {
                                break;
                            }
                        }
                        // Look ahead past words to verify this multi-word phrase terminates at '('
                        let mut probe = k;
                        let mut leads_to_lparen = false;
                        while probe < n {
                            while probe < n && bytes[probe] == b' ' {
                                probe += 1;
                            }
                            if probe < n && bytes[probe] == b'(' {
                                leads_to_lparen = true;
                                break;
                            }
                            if probe < n && src[probe..].chars().next().is_some_and(char::is_alphabetic) {
                                while probe < n {
                                    let c3 = src[probe..].chars().next().unwrap();
                                    if c3.is_alphanumeric() || c3 == '_' {
                                        probe += c3.len_utf8();
                                    } else {
                                        break;
                                    }
                                }
                            } else {
                                break;
                            }
                        }
                        if leads_to_lparen {
                            end = k;
                            continue;
                        }
                    }
                }
                break;
            }
            i = end;
            toks.push(FTok::Ident(src[start..i].to_owned()));
            continue;
        }
        // Multi-character operators
        if i + 1 < n {
            let two = &src[i..i + 2];
            if matches!(two, "==" | "!=" | "<=" | ">=" | "||" | "<<" | "`*") {
                toks.push(FTok::Op(two.to_owned()));
                i += 2;
                continue;
            }
        }
        match b {
            b'(' => toks.push(FTok::LParen),
            b')' => toks.push(FTok::RParen),
            b'[' => toks.push(FTok::LBrack),
            b']' => toks.push(FTok::RBrack),
            b'{' => toks.push(FTok::LBrace),
            b'}' => toks.push(FTok::RBrace),
            b',' => toks.push(FTok::Comma),
            b';' => toks.push(FTok::Semi),
            b'+' | b'-' | b'*' | b'/' | b'^' | b'=' | b'<' | b'>' | b'!' | b'&' | b'|' | b'\'' => {
                toks.push(FTok::Op((b as char).to_string()));
            }
            _ => {}
        }
        i += ch.len_utf8();
    }
    toks.push(FTok::Eof);
    toks
}

struct FParser {
    toks: Vec<FTok>,
    pos: usize,
    next_matrix_id: usize,
}

impl FParser {
    fn peek(&self) -> &FTok {
        self.toks.get(self.pos).unwrap_or(&FTok::Eof)
    }
    fn next(&mut self) -> FTok {
        let t = self.peek().clone();
        if self.pos < self.toks.len() {
            self.pos += 1;
        }
        t
    }
    fn parse_expr(&mut self) -> FExpr {
        self.parse_compare()
    }
    fn parse_compare(&mut self) -> FExpr {
        let mut lhs = self.parse_add();
        while let FTok::Op(op) = self.peek() {
            if matches!(op.as_str(), "==" | "!=" | "<" | "<=" | ">" | ">=" | "=" | "&" | "|" | "||") {
                let op = op.clone();
                self.next();
                let rhs = self.parse_add();
                lhs = FExpr::BinOp(op, Box::new(lhs), Box::new(rhs));
            } else {
                break;
            }
        }
        lhs
    }
    fn parse_add(&mut self) -> FExpr {
        let first = self.parse_mul();
        let mut terms = vec![(false, first)];
        while let FTok::Op(op) = self.peek() {
            if op == "+" || op == "-" {
                let neg = op == "-";
                self.next();
                let rhs = self.parse_mul();
                terms.push((neg, rhs));
            } else {
                break;
            }
        }
        if terms.len() == 1 {
            terms.pop().unwrap().1
        } else {
            FExpr::Add(terms)
        }
    }
    fn parse_mul(&mut self) -> FExpr {
        let mut first = self.parse_pow();
        let mut factors = Vec::new();
        while let FTok::Op(op) = self.peek() {
            if op == "*" {
                self.next();
                if factors.is_empty() {
                    factors.push(first);
                    first = FExpr::Missing;
                }
                factors.push(self.parse_pow());
            } else if op == "/" {
                self.next();
                let rhs = self.parse_pow();
                if !factors.is_empty() {
                    let prev = FExpr::Mul(std::mem::take(&mut factors));
                    first = FExpr::Div(Box::new(prev), Box::new(rhs));
                } else {
                    first = FExpr::Div(Box::new(first), Box::new(rhs));
                }
            } else {
                break;
            }
        }
        if !factors.is_empty() {
            FExpr::Mul(factors)
        } else {
            first
        }
    }
    fn parse_pow(&mut self) -> FExpr {
        let mut base = self.parse_unary();
        while let FTok::Op(op) = self.peek() {
            if op == "^" {
                self.next();
                let exp = self.parse_unary();
                base = FExpr::Pow(Box::new(base), Box::new(exp));
            } else if op == "'" {
                self.next();
                base = FExpr::Call("Transpose".into(), vec![base]);
            } else {
                break;
            }
        }
        base
    }
    fn parse_unary(&mut self) -> FExpr {
        if let FTok::Op(op) = self.peek() {
            if op == "-" {
                self.next();
                let inner = self.parse_unary();
                if let FExpr::Number(n) = inner {
                    return FExpr::Number(format!("-{n}"));
                }
                return FExpr::Neg(Box::new(inner));
            }
            if op == "+" {
                self.next();
                return self.parse_unary();
            }
        }
        self.parse_atom()
    }
    fn parse_matrix_literal(&mut self) -> FExpr {
        // Inside `[ ... ]`, rows are separated by `,` or `;`, and elements
        // within a row are whitespace-separated signed numbers / atoms.
        let mut rows: Vec<Vec<String>> = Vec::new();
        let mut cur: Vec<String> = Vec::new();
        while !matches!(self.peek(), FTok::RBrack | FTok::Eof) {
            match self.peek().clone() {
                FTok::Comma | FTok::Semi => {
                    self.next();
                    if !cur.is_empty() {
                        rows.push(std::mem::take(&mut cur));
                    }
                }
                FTok::Op(ref op) if op == "-" => {
                    self.next();
                    if let FTok::Num(n) = self.peek().clone() {
                        self.next();
                        cur.push(format!("-{n}"));
                    } else if let FTok::Dot = self.peek() {
                        self.next();
                        cur.push(".".into());
                    } else {
                        cur.push("-".into());
                    }
                }
                FTok::Op(ref op) if op == "+" => {
                    self.next();
                    if let FTok::Num(n) = self.peek().clone() {
                        self.next();
                        cur.push(n);
                    }
                }
                FTok::Num(n) => {
                    self.next();
                    cur.push(n);
                }
                FTok::Dot => {
                    self.next();
                    cur.push(".".into());
                }
                FTok::Col(c) => {
                    self.next();
                    cur.push(c);
                }
                FTok::Ident(s) => {
                    self.next();
                    cur.push(s);
                }
                _ => {
                    self.next();
                }
            }
        }
        if !cur.is_empty() {
            rows.push(cur);
        }
        if *self.peek() == FTok::RBrack {
            self.next();
        }
        let id = self.next_matrix_id;
        self.next_matrix_id += 1;
        FExpr::Matrix { id, rows }
    }
    fn parse_atom(&mut self) -> FExpr {
        match self.next() {
            FTok::Num(n) => FExpr::Number(n),
            FTok::Str(s) => FExpr::Text(s),
            FTok::Col(c) => FExpr::Col(c),
            FTok::Dot => FExpr::Missing,
            FTok::Ident(name) => {
                if *self.peek() == FTok::LParen {
                    self.next();
                    let mut args = Vec::new();
                    if *self.peek() != FTok::RParen {
                        loop {
                            args.push(self.parse_expr());
                            if *self.peek() == FTok::Comma {
                                self.next();
                            } else {
                                break;
                            }
                        }
                    }
                    if *self.peek() == FTok::RParen {
                        self.next();
                    }
                    FExpr::Call(name, args)
                } else {
                    FExpr::Ident(name)
                }
            }
            FTok::LParen => {
                let inner = self.parse_expr();
                if *self.peek() == FTok::RParen {
                    self.next();
                }
                // Keep parentheses around negative numbers (e.g. T2 - (-0.0845)) and
                // compound expressions; only unwrap plain positive atoms.
                match inner {
                    FExpr::Number(ref n) if n.starts_with('-') => FExpr::Paren(Box::new(inner)),
                    FExpr::Number(_) | FExpr::Col(_) | FExpr::Ident(_) | FExpr::Missing => inner,
                    other => FExpr::Paren(Box::new(other)),
                }
            }
            FTok::LBrack => self.parse_matrix_literal(),
            FTok::LBrace => {
                let mut items = Vec::new();
                while !matches!(self.peek(), FTok::RBrace | FTok::Eof) {
                    items.push(self.parse_expr());
                    if *self.peek() == FTok::Comma {
                        self.next();
                    } else {
                        break;
                    }
                }
                if *self.peek() == FTok::RBrace {
                    self.next();
                }
                FExpr::List(items)
            }
            _ => FExpr::Missing,
        }
    }
}

fn parse_structured_formula(src: &str) -> Option<FExpr> {
    if src.trim().is_empty() {
        return None;
    }
    let toks = lex_formula(src);
    if toks.len() <= 1 {
        return None;
    }
    let mut parser = FParser {
        toks,
        pos: 0,
        next_matrix_id: 1,
    };
    Some(parser.parse_expr())
}

fn trim_num_display(s: &str) -> String {
    if let Ok(v) = s.parse::<f64>() {
        if s.len() > 13 && !s.contains('e') && !s.contains('E') {
            let formatted = format!("{v:.10}");
            return formatted.trim_end_matches('0').trim_end_matches('.').to_owned();
        }
    }
    s.to_owned()
}

// ---------------------------------------------------------------------------
// High-Precision Vector Math Delimiters & Radical Renderer
// ---------------------------------------------------------------------------

struct MathStyle {
    scale: f32,
    ink: Color32,
    box_stroke: Color32,
    hover_stroke: Color32,
}

impl MathStyle {
    fn new(zoom: f32) -> Self {
        Self {
            scale: zoom.clamp(0.7, 1.6),
            ink: Color32::from_gray(24),
            box_stroke: Color32::from_gray(208),
            hover_stroke: Color32::from_rgb(52, 120, 198),
        }
    }
    fn font(&self) -> FontId {
        FontId::proportional(13.5 * self.scale)
    }
    fn small_font(&self) -> FontId {
        FontId::proportional(11.5 * self.scale)
    }
}

fn cubic_bezier(p0: Pos2, p1: Pos2, p2: Pos2, p3: Pos2, steps: usize) -> Vec<Pos2> {
    let mut pts = Vec::with_capacity(steps + 1);
    for i in 0..=steps {
        let t = i as f32 / steps as f32;
        let u = 1.0 - t;
        let x = u * u * u * p0.x + 3.0 * u * u * t * p1.x + 3.0 * u * t * t * p2.x + t * t * t * p3.x;
        let y = u * u * u * p0.y + 3.0 * u * u * t * p1.y + 3.0 * u * t * t * p2.y + t * t * t * p3.y;
        pts.push(Pos2::new(x, y));
    }
    pts
}

fn paint_curved_paren(painter: &egui::Painter, rect: Rect, left: bool, stroke: Stroke) {
    let top = rect.top() + 1.0;
    let bot = rect.bottom() - 1.0;
    let h = (bot - top).max(14.0);
    let curve_h = (h * 0.22).clamp(5.0, 26.0);
    let w = (rect.width() - 2.0).max(4.0);
    if h <= 44.0 {
        // Single smooth cubic arc for short/medium parentheses
        let (x_tip, x_bow) = if left {
            (rect.right() - 1.0, rect.left() + 1.5)
        } else {
            (rect.left() + 1.0, rect.right() - 1.5)
        };
        let pts = cubic_bezier(
            Pos2::new(x_tip, top),
            Pos2::new(x_bow, top + h * 0.25),
            Pos2::new(x_bow, bot - h * 0.25),
            Pos2::new(x_tip, bot),
            12,
        );
        painter.add(Shape::line(pts, stroke));
    } else {
        // Tall extensible parenthesis: curved top cap + crisp vertical stem + curved bottom cap
        let (x_tip, x_stem) = if left {
            (rect.right() - 1.0, rect.left() + (w * 0.22).max(1.5))
        } else {
            (rect.left() + 1.0, rect.right() - (w * 0.22).max(1.5))
        };
        let mut pts = cubic_bezier(
            Pos2::new(x_tip, top),
            Pos2::new(x_stem, top + curve_h * 0.25),
            Pos2::new(x_stem, top + curve_h * 0.72),
            Pos2::new(x_stem, top + curve_h),
            7,
        );
        pts.push(Pos2::new(x_stem, bot - curve_h));
        let bot_arc = cubic_bezier(
            Pos2::new(x_stem, bot - curve_h),
            Pos2::new(x_stem, bot - curve_h * 0.72),
            Pos2::new(x_stem, bot - curve_h * 0.25),
            Pos2::new(x_tip, bot),
            7,
        );
        pts.extend_from_slice(&bot_arc[1..]);
        painter.add(Shape::line(pts, stroke));
    }
}

fn paint_tall_brace(painter: &egui::Painter, rect: Rect, left: bool, stroke: Stroke) {
    let top = rect.top() + 1.0;
    let bot = rect.bottom() - 1.0;
    let mid = 0.5 * (top + bot);
    let h = (bot - top).max(18.0);
    let cap = (h * 0.14).clamp(4.0, 14.0);
    let (x_in, x_stem, x_cusp) = if left {
        (rect.right() - 1.0, rect.center().x, rect.left() + 1.0)
    } else {
        (rect.left() + 1.0, rect.center().x, rect.right() - 1.0)
    };
    let mut pts = cubic_bezier(
        Pos2::new(x_in, top),
        Pos2::new(x_stem, top),
        Pos2::new(x_stem, top + cap * 0.55),
        Pos2::new(x_stem, top + cap),
        6,
    );
    pts.push(Pos2::new(x_stem, mid - cap));
    let mid_top = cubic_bezier(
        Pos2::new(x_stem, mid - cap),
        Pos2::new(x_stem, mid - cap * 0.3),
        Pos2::new(x_cusp, mid - cap * 0.15),
        Pos2::new(x_cusp, mid),
        6,
    );
    pts.extend_from_slice(&mid_top[1..]);
    let mid_bot = cubic_bezier(
        Pos2::new(x_cusp, mid),
        Pos2::new(x_cusp, mid + cap * 0.15),
        Pos2::new(x_stem, mid + cap * 0.3),
        Pos2::new(x_stem, mid + cap),
        6,
    );
    pts.extend_from_slice(&mid_bot[1..]);
    pts.push(Pos2::new(x_stem, bot - cap));
    let bot_arc = cubic_bezier(
        Pos2::new(x_stem, bot - cap),
        Pos2::new(x_stem, bot - cap * 0.55),
        Pos2::new(x_stem, bot),
        Pos2::new(x_in, bot),
        6,
    );
    pts.extend_from_slice(&bot_arc[1..]);
    painter.add(Shape::line(pts, stroke));
}

fn render_tall_parens(ui: &mut Ui, st: &MathStyle, add_contents: impl FnOnce(&mut Ui)) {
    let paren_w = 9.0 * st.scale;
    let resp = ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 2.0 * st.scale;
        let left_slot = ui.allocate_space(egui::vec2(paren_w, 1.0)).1;
        let inner = ui.vertical(|ui| add_contents(ui)).response.rect;
        let right_slot = ui.allocate_space(egui::vec2(paren_w, 1.0)).1;
        (left_slot, inner, right_slot)
    });
    let (left_slot, inner, right_slot) = resp.inner;
    let stroke = Stroke::new((1.55 * st.scale).clamp(1.2, 2.2), st.ink);
    let lrect = Rect::from_min_max(Pos2::new(left_slot.left(), inner.top()), Pos2::new(left_slot.right(), inner.bottom()));
    let rrect = Rect::from_min_max(Pos2::new(right_slot.left(), inner.top()), Pos2::new(right_slot.right(), inner.bottom()));
    paint_curved_paren(ui.painter(), lrect, true, stroke);
    paint_curved_paren(ui.painter(), rrect, false, stroke);
}

fn render_tall_braces(ui: &mut Ui, st: &MathStyle, add_contents: impl FnOnce(&mut Ui)) {
    let brace_w = 10.0 * st.scale;
    let resp = ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 2.0 * st.scale;
        let left_slot = ui.allocate_space(egui::vec2(brace_w, 1.0)).1;
        let inner = ui.vertical(|ui| add_contents(ui)).response.rect;
        let right_slot = ui.allocate_space(egui::vec2(brace_w, 1.0)).1;
        (left_slot, inner, right_slot)
    });
    let (left_slot, inner, right_slot) = resp.inner;
    let stroke = Stroke::new((1.45 * st.scale).clamp(1.1, 2.0), st.ink);
    let lrect = Rect::from_min_max(Pos2::new(left_slot.left(), inner.top()), Pos2::new(left_slot.right(), inner.bottom()));
    let rrect = Rect::from_min_max(Pos2::new(right_slot.left(), inner.top()), Pos2::new(right_slot.right(), inner.bottom()));
    paint_tall_brace(ui.painter(), lrect, true, stroke);
    paint_tall_brace(ui.painter(), rrect, false, stroke);
}

fn render_radical(ui: &mut Ui, st: &MathStyle, add_contents: impl FnOnce(&mut Ui)) {
    let hook_w = 14.0 * st.scale;
    let top_pad = 5.0 * st.scale;
    let resp = ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 2.0 * st.scale;
        let left_slot = ui.allocate_space(egui::vec2(hook_w, 1.0)).1;
        let inner = ui
            .vertical(|ui| {
                ui.add_space(top_pad);
                add_contents(ui);
            })
            .response
            .rect;
        (left_slot, inner)
    });
    let (left_slot, inner) = resp.inner;
    let stroke = Stroke::new((1.5 * st.scale).clamp(1.2, 2.2), st.ink);
    let top_y = inner.top() + 1.5;
    let bot_y = inner.bottom() - 1.5;
    let mid_y = (top_y + (bot_y - top_y) * 0.72).max(bot_y - 18.0 * st.scale);
    let x0 = left_slot.left() + 1.0;
    let x1 = left_slot.left() + hook_w * 0.28;
    let x2 = left_slot.left() + hook_w * 0.56;
    let x3 = left_slot.right();
    let x_end = inner.right() + 2.0;
    let pts = vec![
        Pos2::new(x0, mid_y + 3.0 * st.scale),
        Pos2::new(x1, mid_y),
        Pos2::new(x2, bot_y),
        Pos2::new(x3, top_y),
        Pos2::new(x_end, top_y),
    ];
    ui.painter().add(Shape::line(pts, stroke));
}

fn expr_box(ui: &mut Ui, st: &MathStyle, add_contents: impl FnOnce(&mut Ui)) {
    let resp = egui::Frame::new()
        .fill(Color32::WHITE)
        .stroke(Stroke::new(0.85_f32, st.box_stroke))
        .corner_radius(1.5)
        .inner_margin(egui::Margin::symmetric((4.0 * st.scale) as i8, (2.0 * st.scale) as i8))
        .show(ui, add_contents)
        .response;
    if resp.hovered() {
        ui.painter()
            .rect_stroke(resp.rect, 1.5, Stroke::new(1.0_f32, st.hover_stroke), egui::StrokeKind::Inside);
    }
}

fn render_fexpr(
    ui: &mut Ui,
    expr: &FExpr,
    st: &MathStyle,
    expanded_matrices: &mut HashSet<usize>,
    depth: usize,
    top_level: bool,
) {
    if depth > 28 {
        ui.weak("…");
        return;
    }
    match expr {
        FExpr::Number(n) => {
            ui.label(RichText::new(trim_num_display(n)).font(st.font()).color(st.ink));
        }
        FExpr::Text(s) => {
            ui.label(
                RichText::new(format!("\"{s}\""))
                    .font(st.font())
                    .color(Color32::from_rgb(152, 52, 42)),
            );
        }
        FExpr::Col(c) => {
            ui.label(RichText::new(c).font(st.font()).italics().color(st.ink));
        }
        FExpr::Ident(id) => {
            ui.label(RichText::new(id).font(st.font()).color(st.ink));
        }
        FExpr::Missing => {
            ui.label(RichText::new(".").font(st.font()).strong().color(st.ink));
        }
        FExpr::Neg(inner) => {
            ui.horizontal(|ui| {
                ui.spacing_mut().item_spacing.x = 2.0 * st.scale;
                ui.label(RichText::new("−").font(st.font()).color(st.ink));
                render_fexpr(ui, inner, st, expanded_matrices, depth + 1, false);
            });
        }
        FExpr::Paren(inner) => {
            if matches!(inner.as_ref(), FExpr::Add(t) if t.len() >= 3) {
                render_tall_parens(ui, st, |ui| render_fexpr(ui, inner, st, expanded_matrices, depth + 1, true));
            } else {
                render_tall_parens(ui, st, |ui| render_fexpr(ui, inner, st, expanded_matrices, depth + 1, false));
            }
        }
        FExpr::Add(terms) => {
            // Top-level sums or multi-term sums (>= 3 terms) stack vertically in boxed rows
            let has_large_term = terms.iter().any(|(_, t)| {
                matches!(t, FExpr::Mul(fs) if fs.iter().any(|f| matches!(f, FExpr::Call(nm, _) if nm.eq_ignore_ascii_case("sqrt") || nm.eq_ignore_ascii_case("as constant"))))
            });
            if top_level || terms.len() >= 3 || has_large_term {
                ui.vertical(|ui| {
                    ui.spacing_mut().item_spacing.y = 4.0 * st.scale;
                    for (idx, (neg, term)) in terms.iter().enumerate() {
                        ui.horizontal(|ui| {
                            ui.spacing_mut().item_spacing.x = 4.0 * st.scale;
                            if idx > 0 {
                                ui.label(RichText::new(if *neg { "−" } else { "+" }).font(st.font()).strong().color(st.ink));
                            } else if *neg {
                                ui.label(RichText::new("−").font(st.font()).strong().color(st.ink));
                            }
                            expr_box(ui, st, |ui| {
                                render_fexpr(ui, term, st, expanded_matrices, depth + 1, false);
                            });
                        });
                    }
                });
            } else {
                ui.horizontal(|ui| {
                    ui.spacing_mut().item_spacing.x = 3.0 * st.scale;
                    for (idx, (neg, term)) in terms.iter().enumerate() {
                        if idx > 0 {
                            ui.label(RichText::new(if *neg { "−" } else { "+" }).font(st.font()).color(st.ink));
                        } else if *neg {
                            ui.label(RichText::new("−").font(st.font()).color(st.ink));
                        }
                        render_fexpr(ui, term, st, expanded_matrices, depth + 1, false);
                    }
                });
            }
        }
        FExpr::Mul(factors) => {
            // If multiplying a scalar/As Constant term with a tall Sqrt(...) block, stack neatly
            // with the dot operator beside the tall radical just like Screenshot 2!
            let has_tall = factors.iter().any(|f| matches!(f, FExpr::Call(nm, _) if nm.eq_ignore_ascii_case("sqrt")));
            if has_tall && factors.len() == 2 {
                ui.vertical(|ui| {
                    ui.spacing_mut().item_spacing.y = 4.0 * st.scale;
                    expr_box(ui, st, |ui| render_fexpr(ui, &factors[0], st, expanded_matrices, depth + 1, false));
                    ui.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = 4.0 * st.scale;
                        ui.label(RichText::new("·").font(st.font()).strong().color(st.ink));
                        expr_box(ui, st, |ui| render_fexpr(ui, &factors[1], st, expanded_matrices, depth + 1, false));
                    });
                });
                return;
            }
            ui.horizontal(|ui| {
                ui.spacing_mut().item_spacing.x = 3.5 * st.scale;
                for (idx, fac) in factors.iter().enumerate() {
                    if idx > 0 {
                        ui.label(RichText::new("·").font(st.font()).strong().color(st.ink));
                    }
                    if matches!(fac, FExpr::Paren(_) | FExpr::Call(_, _) | FExpr::Div(_, _)) {
                        expr_box(ui, st, |ui| render_fexpr(ui, fac, st, expanded_matrices, depth + 1, false));
                    } else {
                        render_fexpr(ui, fac, st, expanded_matrices, depth + 1, false);
                    }
                }
            });
        }
        FExpr::Div(num, den) => {
            // True centered stacked fraction with dynamic horizontal bar width
            expr_box(ui, st, |ui| {
                let mut bar_w = 24.0 * st.scale;
                let resp = ui.vertical_centered(|ui| {
                    ui.spacing_mut().item_spacing.y = 1.5 * st.scale;
                    let nr = ui.horizontal(|ui| render_fexpr(ui, num, st, expanded_matrices, depth + 1, false)).response.rect;
                    let (bar_slot, _) = ui.allocate_exact_size(egui::vec2(nr.width().max(24.0 * st.scale), 3.0 * st.scale), egui::Sense::hover());
                    let dr = ui.horizontal(|ui| render_fexpr(ui, den, st, expanded_matrices, depth + 1, false)).response.rect;
                    bar_w = nr.width().max(dr.width()) + 4.0 * st.scale;
                    bar_slot
                });
                let bar_slot = resp.inner;
                let cx = resp.response.rect.center().x;
                let y = bar_slot.center().y;
                ui.painter().line_segment(
                    [Pos2::new(cx - bar_w * 0.5, y), Pos2::new(cx + bar_w * 0.5, y)],
                    Stroke::new((1.2 * st.scale).clamp(1.0, 1.8), st.ink),
                );
            });
        }
        FExpr::Pow(base, exp) => {
            ui.horizontal(|ui| {
                ui.spacing_mut().item_spacing.x = 2.0 * st.scale;
                render_fexpr(ui, base, st, expanded_matrices, depth + 1, false);
                ui.label(RichText::new("^").font(st.small_font()).color(st.ink));
                render_fexpr(ui, exp, st, expanded_matrices, depth + 1, false);
            });
        }
        FExpr::BinOp(op, lhs, rhs) => {
            ui.horizontal(|ui| {
                ui.spacing_mut().item_spacing.x = 4.0 * st.scale;
                render_fexpr(ui, lhs, st, expanded_matrices, depth + 1, false);
                ui.label(RichText::new(op).font(st.font()).strong().color(st.ink));
                render_fexpr(ui, rhs, st, expanded_matrices, depth + 1, false);
            });
        }
        FExpr::Call(name, args) => {
            let lower = name.to_lowercase();
            if lower == "transpose" && args.len() == 1 {
                ui.horizontal(|ui| {
                    render_fexpr(ui, &args[0], st, expanded_matrices, depth + 1, false);
                    ui.label(RichText::new("′").font(st.font()).strong().color(st.ink));
                });
                return;
            }
            if lower == "sqrt" && args.len() == 1 {
                render_radical(ui, st, |ui| {
                    expr_box(ui, st, |ui| render_fexpr(ui, &args[0], st, expanded_matrices, depth + 1, false));
                });
                return;
            }
            let tall_arg = args.len() == 1 && matches!(&args[0], FExpr::Add(t) if t.len() >= 3);
            ui.horizontal(|ui| {
                ui.spacing_mut().item_spacing.x = 4.0 * st.scale;
                ui.label(RichText::new(name).font(st.font()).color(st.ink));
                if tall_arg {
                    render_tall_parens(ui, st, |ui| render_fexpr(ui, &args[0], st, expanded_matrices, depth + 1, true));
                } else {
                    render_tall_parens(ui, st, |ui| {
                        ui.horizontal(|ui| {
                            ui.spacing_mut().item_spacing.x = 4.0 * st.scale;
                            for (i, a) in args.iter().enumerate() {
                                if i > 0 {
                                    ui.label(RichText::new(",").font(st.font()).color(st.ink));
                                }
                                expr_box(ui, st, |ui| render_fexpr(ui, a, st, expanded_matrices, depth + 1, false));
                            }
                        });
                    });
                }
            });
        }
        FExpr::Matrix { id, rows } => {
            let nr = rows.len();
            let nc = rows.first().map_or(0, Vec::len);
            let total = nr * nc;
            let is_expanded = expanded_matrices.contains(id);
            if total >= 4 && !is_expanded {
                // Compact "[rows × cols]" matrix chip with bottom-corner square bracket feet
                let dim_text = format!("{nr} × {nc}");
                let galley = ui.painter().layout_no_wrap(dim_text.clone(), st.font(), st.ink);
                let size = galley.size() + egui::vec2(14.0 * st.scale, 8.0 * st.scale);
                let (rect, resp) = ui.allocate_exact_size(size, egui::Sense::click());
                let resp = resp
                    .on_hover_cursor(egui::CursorIcon::PointingHand)
                    .on_hover_text(format!(
                        "{} ({nr} × {nc}) — {}",
                        t("Matrix literal", "矩阵常量"),
                        t("click to inspect values", "点击展开查看矩阵元素")
                    ));
                let bg = if resp.hovered() {
                    Color32::from_rgb(236, 244, 253)
                } else {
                    Color32::WHITE
                };
                let p = ui.painter();
                p.rect_filled(rect, 1.5, bg);
                p.rect_stroke(
                    rect,
                    1.5,
                    Stroke::new(0.8_f32, if resp.hovered() { st.hover_stroke } else { st.box_stroke }),
                    egui::StrokeKind::Inside,
                );
                // Bottom-corner matrix feet: ⌊ 20 × 20 ⌋
                let bs = Stroke::new((1.25 * st.scale).clamp(1.0, 1.8), st.ink);
                let pad = 3.0 * st.scale;
                let foot_h = 6.0 * st.scale;
                let foot_w = 4.5 * st.scale;
                let lx = rect.left() + pad;
                let rx = rect.right() - pad;
                let by = rect.bottom() - pad;
                p.line_segment([Pos2::new(lx, by - foot_h), Pos2::new(lx, by)], bs);
                p.line_segment([Pos2::new(lx, by), Pos2::new(lx + foot_w, by)], bs);
                p.line_segment([Pos2::new(rx, by - foot_h), Pos2::new(rx, by)], bs);
                p.line_segment([Pos2::new(rx, by), Pos2::new(rx - foot_w, by)], bs);
                p.galley(rect.center() - galley.size() * 0.5, galley, st.ink);
                if resp.clicked() {
                    expanded_matrices.insert(*id);
                }
            } else {
                ui.vertical(|ui| {
                    if total >= 4 {
                        if ui
                            .small_button(format!("▾ [{nr} × {nc}] ({})", t("Collapse", "折叠")))
                            .clicked()
                        {
                            expanded_matrices.remove(id);
                        }
                    }
                    expr_box(ui, st, |ui| {
                        egui::ScrollArea::both()
                            .id_salt(("fe_mat_preview", *id))
                            .max_width(420.0)
                            .max_height(220.0)
                            .show(ui, |ui| {
                                egui::Grid::new(("fe_mat_grid", *id)).spacing([8.0, 2.0]).show(ui, |ui| {
                                    for row in rows.iter().take(30) {
                                        for cell in row.iter().take(30) {
                                            ui.label(RichText::new(trim_num_display(cell)).font(st.small_font()).color(st.ink));
                                        }
                                        ui.end_row();
                                    }
                                });
                            });
                    });
                });
            }
        }
        FExpr::List(items) => {
            // Stack vertically for nested lists (e.g. Matrix({{1, :T1, ...}})) or >= 3 elements
            let vertical = items.len() >= 3
                || items.iter().any(|it| matches!(it, FExpr::List(_) | FExpr::Call(_, _)));
            render_tall_braces(ui, st, |ui| {
                if vertical {
                    ui.vertical(|ui| {
                        ui.spacing_mut().item_spacing.y = 3.0 * st.scale;
                        for (i, it) in items.iter().enumerate() {
                            ui.horizontal(|ui| {
                                ui.spacing_mut().item_spacing.x = 2.0 * st.scale;
                                render_fexpr(ui, it, st, expanded_matrices, depth + 1, false);
                                if i + 1 < items.len() {
                                    ui.label(RichText::new(",").font(st.font()).color(st.ink));
                                }
                            });
                        }
                    });
                } else {
                    ui.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = 3.0 * st.scale;
                        for (i, it) in items.iter().enumerate() {
                            if i > 0 {
                                ui.label(RichText::new(",").font(st.font()).color(st.ink));
                            }
                            render_fexpr(ui, it, st, expanded_matrices, depth + 1, false);
                        }
                    });
                }
            });
        }
    }
}

fn draw_modeling_icon(ui: &mut Ui, modeling: &str) {
    let (rect, _) = ui.allocate_exact_size(egui::vec2(12.0, 12.0), egui::Sense::hover());
    let p = ui.painter();
    match modeling {
        "Continuous" => {
            p.add(Shape::convex_polygon(
                vec![
                    Pos2::new(rect.left() + 1.0, rect.bottom() - 1.5),
                    Pos2::new(rect.right() - 1.0, rect.bottom() - 1.5),
                    Pos2::new(rect.right() - 1.0, rect.top() + 2.0),
                ],
                Color32::from_rgb(43, 123, 198),
                Stroke::NONE,
            ));
        }
        "Ordinal" => {
            let c = Color32::from_rgb(56, 152, 64);
            for (k, h) in [(0, 4.0), (1, 7.0), (2, 10.0)] {
                let x = rect.left() + 1.0 + k as f32 * 3.5;
                p.rect_filled(
                    Rect::from_min_max(Pos2::new(x, rect.bottom() - 1.0 - h), Pos2::new(x + 2.5, rect.bottom() - 1.0)),
                    0.0,
                    c,
                );
            }
        }
        _ => {
            let c = Color32::from_rgb(198, 63, 56);
            for (k, h) in [(0, 9.0), (1, 6.0), (2, 4.0)] {
                let x = rect.left() + 1.0 + k as f32 * 3.5;
                p.rect_filled(
                    Rect::from_min_max(Pos2::new(x, rect.bottom() - 1.0 - h), Pos2::new(x + 2.5, rect.bottom() - 1.0)),
                    0.0,
                    c,
                );
            }
        }
    }
}

impl FormulaEditor {
    pub fn new(snapshot: &Snapshot, column: Option<&str>) -> Self {
        Self {
            generation: snapshot.table_generation,
            column: column.unwrap_or("").into(),
            name: column.unwrap_or("").into(),
            formula: String::new(),
            data_type: "Numeric".into(),
            modeling_type: "Continuous".into(),
            seed: 1,
            source: Value::Null,
            preview: Value::Null,
            pending: true,
            error: String::new(),
            search: String::new(),
            column_search: String::new(),
            selection: 0..0,
            selected_reference: String::new(),
            selected_col_name: String::new(),
            focus_editor: false,
            focus_window: true,
            close_after_apply: false,
            applied: false,
            structured_view: false,
            imported_formula: false,
            preview_open: false,
            zoom: 1.0,
            expanded_matrices: HashSet::new(),
        }
    }

    pub fn window_title(&self) -> String {
        if self.name.is_empty() {
            format!("{} - QingFeng", t("Formula Editor", "公式编辑器"))
        } else {
            format!("{} - QingFeng", self.name)
        }
    }

    pub fn take_focus_window(&mut self) -> bool {
        std::mem::take(&mut self.focus_window)
    }

    pub fn source_request(&self) -> Value {
        native!({"op":"formula_source", "table_generation":self.generation, "column":self.column})
    }

    pub fn receive_source(&mut self, data: &Value) -> bool {
        if data["table_generation"].as_u64() != Some(self.generation)
            || data["column"] != self.column
        {
            return false;
        }
        for (target, key) in [
            (&mut self.name, "name"),
            (&mut self.formula, "formula"),
            (&mut self.data_type, "data_type"),
            (&mut self.modeling_type, "modeling_type"),
        ] {
            *target = data[key].as_str().unwrap_or("").into();
        }
        self.imported_formula = data["imported_formula"] == true;
        self.structured_view = !self.formula.trim().is_empty();
        self.expanded_matrices.clear();
        self.source = data.clone();
        self.pending = false;
        self.error.clear();
        self.selection = self.formula.chars().count()..self.formula.chars().count();
        self.selected_reference = data["columns"]
            .as_array()
            .into_iter()
            .flatten()
            .find(|col| col["type"] == "Numeric" && col["name"] != self.column)
            .or_else(|| {
                data["columns"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .find(|col| col["name"] != self.column)
            })
            .and_then(|col| col["reference"].as_str())
            .unwrap_or(".")
            .into();
        self.focus_editor = !self.structured_view;
        true
    }

    pub fn request(&mut self, apply: bool) -> Value {
        self.pending = true;
        self.error.clear();
        self.applied = false;
        native!({"op":if apply {"formula_apply"} else {"formula_preview"},
            "table_generation":self.generation,"column":self.column,"name":self.name.trim(),
            "formula":self.formula,"data_type":self.data_type,"modeling_type":self.modeling_type,"seed":self.seed})
    }

    /// Return true only when a successful OK request should close the editor.
    pub fn receive(&mut self, data: &Value) -> bool {
        if data["table_generation"].as_u64() != Some(self.generation)
            || data["column"] != self.column
            || data["formula"] != self.formula
            || data["name"] != self.name.trim()
            || data["data_type"] != self.data_type
            || data["modeling_type"] != self.modeling_type
        {
            return false;
        }
        self.pending = false;
        self.error.clear();
        self.preview = data.clone();
        self.preview_open = true;
        self.applied = data["applied"] == true;
        if self.applied {
            self.column = self.name.trim().into();
            self.name = self.column.clone();
            self.imported_formula = false;
        }
        self.applied && self.close_after_apply
    }

    pub fn fail(&mut self, error: &str) {
        self.pending = false;
        self.close_after_apply = false;
        self.error = error.into();
    }

    fn changed(&mut self) {
        self.preview = Value::Null;
        self.error.clear();
        self.applied = false;
    }

    fn insert(&mut self, template: &str) {
        self.structured_view = false;
        let selected: String = self
            .formula
            .chars()
            .skip(self.selection.start)
            .take(self.selection.end.saturating_sub(self.selection.start))
            .collect();
        let value = if selected.is_empty() {
            self.selected_reference.as_str()
        } else {
            selected.as_str()
        };
        let expression = template.replace("«x»", if value.is_empty() { "." } else { value });
        self.selection = replace_chars(&mut self.formula, self.selection.clone(), &expression);
        self.focus_editor = true;
        self.changed();
    }

    /// Headless test wrapper (in production the Formula Editor renders in its
    /// own native OS window inside `Workbench::tool_viewports`).
    pub fn show(
        &mut self,
        ctx: &egui::Context,
        snapshot: &Snapshot,
        busy: bool,
    ) -> (Option<Value>, bool) {
        let mut open = true;
        let mut out = (None, true);
        let title = self.window_title();
        egui::Window::new(title)
            .id(egui::Id::new("formula_editor"))
            .open(&mut open)
            .default_size([1140.0, 720.0])
            .min_size([720.0, 500.0])
            .resizable(true)
            .show(ctx, |ui| {
                out = self.show_ui(ui, ctx, snapshot, busy);
            });
        (out.0, open && out.1)
    }

    /// Full-window Formula Editor contents — expands cleanly when the native OS
    /// window is resized or maximized.
    pub fn show_ui(
        &mut self,
        ui: &mut Ui,
        ctx: &egui::Context,
        snapshot: &Snapshot,
        busy: bool,
    ) -> (Option<Value>, bool) {
        let mut close = false;
        let mut action = None;
        let stale = snapshot.table_generation != self.generation;

        // Bottom bar anchored cleanly to the bottom of the OS window (Preview + OK / Cancel / Apply)
        let preview_panel_h = if self.preview_open && !self.preview.is_null() { 118.0 } else { 0.0 };
        let footer_h = 34.0 + preview_panel_h;

        ui.add_enabled_ui(!busy && !self.pending && !stale && !self.source.is_null(), |ui| {
            // Top bar: Column name / data type / modeling type / Math View vs Source Text
            let mut changed = false;
            ui.horizontal_wrapped(|ui| {
                ui.label(t("Column", "列"));
                changed |= ui
                    .add_enabled(
                        self.column.is_empty(),
                        egui::TextEdit::singleline(&mut self.name).desired_width(220.0),
                    )
                    .changed();
                let old_kind = self.data_type.clone();
                egui::ComboBox::from_id_salt("formula_type")
                    .selected_text(if self.data_type == "Numeric" {
                        t("Numeric", "数值")
                    } else {
                        t("Character", "字符")
                    })
                    .show_ui(ui, |ui| {
                        ui.selectable_value(&mut self.data_type, "Numeric".into(), t("Numeric", "数值"));
                        ui.selectable_value(&mut self.data_type, "Character".into(), t("Character", "字符"));
                    });
                if old_kind != self.data_type {
                    self.modeling_type = if self.data_type == "Character" {
                        "Nominal"
                    } else {
                        "Continuous"
                    }
                    .into();
                    changed = true;
                }
                let old_model = self.modeling_type.clone();
                egui::ComboBox::from_id_salt("formula_modeling")
                    .selected_text(match self.modeling_type.as_str() {
                        "Continuous" => t("Continuous", "连续"),
                        "Ordinal" => t("Ordinal", "有序"),
                        _ => t("Nominal", "名义"),
                    })
                    .show_ui(ui, |ui| {
                        if self.data_type == "Numeric" {
                            ui.selectable_value(&mut self.modeling_type, "Continuous".into(), t("Continuous", "连续"));
                        }
                        ui.selectable_value(&mut self.modeling_type, "Nominal".into(), t("Nominal", "名义"));
                        ui.selectable_value(&mut self.modeling_type, "Ordinal".into(), t("Ordinal", "有序"));
                    });
                changed |= old_model != self.modeling_type;
                ui.separator();
                if ui.selectable_label(self.structured_view, t("Math View", "公式树视图")).clicked() {
                    self.structured_view = true;
                }
                if ui.selectable_label(!self.structured_view, t("Source Text", "表达式源码")).clicked() {
                    self.structured_view = false;
                    self.focus_editor = true;
                }
                if self.structured_view {
                    ui.separator();
                    if ui.small_button("−").on_hover_text(t("Zoom Out", "缩小")).clicked() {
                        self.zoom = (self.zoom - 0.1).max(0.7);
                    }
                    ui.small(format!("{:.0}%", self.zoom * 100.0));
                    if ui.small_button("+").on_hover_text(t("Zoom In", "放大")).clicked() {
                        self.zoom = (self.zoom + 0.1).min(1.6);
                    }
                }
                ui.separator();
                if ui.small_button(t("Copy", "复制")).clicked() {
                    ctx.copy_text(self.formula.clone());
                }
            });
            if changed {
                self.changed();
            }
            ui.separator();

            let status_h = if stale || self.pending || !self.error.is_empty() || self.source["suppressed"] == true {
                22.0
            } else {
                0.0
            };
            let body_h = (ui.available_height() - footer_h - status_h - 14.0).max(240.0);
            let total_w = ui.available_width();
            let func_w = (total_w * 0.17).clamp(145.0, 220.0);
            let cols_w = (total_w * 0.21).clamp(165.0, 260.0);
            let expr_w = (total_w - func_w - cols_w - 30.0).max(200.0);

            let catalog = self.source["catalog"].as_array().cloned().unwrap_or_default();
            let columns = self.source["columns"].as_array().cloned().unwrap_or_default();

            ui.horizontal_top(|ui| {
                ui.spacing_mut().item_spacing.x = 4.0;
                // Pane 1: Function categories
                ui.allocate_ui_with_layout(
                    egui::vec2(func_w, body_h),
                    egui::Layout::top_down(egui::Align::Min),
                    |ui| {
                        ui.add(
                            egui::TextEdit::singleline(&mut self.search)
                                .hint_text(t("Filter", "搜索函数"))
                                .desired_width(f32::INFINITY),
                        );
                        let query = self.search.to_lowercase();
                        egui::ScrollArea::vertical()
                            .id_salt("formula_functions")
                            .max_height((body_h - 28.0).max(120.0))
                            .show(ui, |ui| {
                                for group in [
                                    "Row",
                                    "Arithmetic",
                                    "Mathematical",
                                    "Character",
                                    "Conditional",
                                    "Probability",
                                    "Statistics",
                                    "Random",
                                    "Column",
                                    "Missing",
                                    "Iteration",
                                ] {
                                    let matches: Vec<_> = catalog
                                        .iter()
                                        .filter(|entry| {
                                            entry["group"] == group
                                                && (query.is_empty()
                                                    || entry["name"]
                                                        .as_str()
                                                        .unwrap_or("")
                                                        .to_lowercase()
                                                        .contains(&query)
                                                    || group_label(group).to_lowercase().contains(&query))
                                        })
                                        .collect();
                                    if matches.is_empty() {
                                        continue;
                                    }
                                    egui::CollapsingHeader::new(group_label(group))
                                        .id_salt(("formula_group", group, !query.is_empty()))
                                        .default_open(!query.is_empty())
                                        .show(ui, |ui| {
                                            for entry in matches {
                                                if ui
                                                    .selectable_label(false, entry["name"].as_str().unwrap_or(""))
                                                    .on_hover_text(entry["help"].as_str().unwrap_or(""))
                                                    .clicked()
                                                {
                                                    self.insert(entry["template"].as_str().unwrap_or(""));
                                                }
                                            }
                                        });
                                }
                            });
                    },
                );
                let (divider, _) = ui.allocate_exact_size(egui::vec2(6.0, body_h), egui::Sense::hover());
                ui.painter().vline(divider.center().x, divider.y_range(), ui.visuals().widgets.noninteractive.bg_stroke);

                // Pane 2: Grouped Columns + Constants
                ui.allocate_ui_with_layout(
                    egui::vec2(cols_w, body_h),
                    egui::Layout::top_down(egui::Align::Min),
                    |ui| {
                        ui.strong(format!("{} {}", columns.len(), t("Columns", "列")));
                        ui.add(
                            egui::TextEdit::singleline(&mut self.column_search)
                                .hint_text(t("Enter column name", "输入列名"))
                                .desired_width(f32::INFINITY),
                        );
                        let query = self.column_search.to_lowercase();
                        let cols_h = (body_h * 0.68).max(150.0);
                        let mut insert_ref: Option<(String, String)> = None;
                        egui::ScrollArea::vertical()
                            .id_salt("formula_columns")
                            .max_height(cols_h)
                            .show(ui, |ui| {
                                let mut emitted_groups: HashSet<String> = HashSet::new();
                                let mut draw_col_entry = |ui: &mut Ui, col: &Value| {
                                    let name = col["name"].as_str().unwrap_or("");
                                    let reference = col["reference"].as_str().unwrap_or("");
                                    let modeling = col["modeling_type"].as_str().unwrap_or("Continuous");
                                    let is_sel = self.selected_col_name == name;
                                    ui.horizontal(|ui| {
                                        ui.spacing_mut().item_spacing.x = 4.0;
                                        draw_modeling_icon(ui, modeling);
                                        let resp = ui
                                            .add_enabled(
                                                name != self.column,
                                                egui::Button::new(
                                                    RichText::new(name).color(if is_sel {
                                                        Color32::WHITE
                                                    } else {
                                                        Color32::from_gray(30)
                                                    }),
                                                )
                                                .fill(if is_sel {
                                                    Color32::from_rgb(130, 138, 146)
                                                } else {
                                                    Color32::TRANSPARENT
                                                })
                                                .frame(is_sel)
                                                .truncate(),
                                            )
                                            .on_hover_text(reference);
                                        if resp.clicked() {
                                            insert_ref = Some((name.to_owned(), reference.to_owned()));
                                        }
                                    });
                                };
                                for col in &columns {
                                    let grp = col["group"].as_str().unwrap_or("");
                                    if !grp.is_empty() {
                                        if emitted_groups.insert(grp.to_owned()) {
                                            let members: Vec<&Value> = columns
                                                .iter()
                                                .filter(|c| c["group"].as_str() == Some(grp))
                                                .collect();
                                            let matched: Vec<&Value> = members
                                                .iter()
                                                .copied()
                                                .filter(|c| {
                                                    query.is_empty()
                                                        || c["name"].as_str().unwrap_or("").to_lowercase().contains(&query)
                                                })
                                                .collect();
                                            if matched.is_empty() && !grp.to_lowercase().contains(&query) {
                                                continue;
                                            }
                                            let sel_cnt = members
                                                .iter()
                                                .filter(|c| c["name"].as_str() == Some(self.selected_col_name.as_str()))
                                                .count();
                                            let hdr = format!("{grp} ({}/{sel_cnt})", members.len());
                                            egui::CollapsingHeader::new(hdr)
                                                .id_salt(("fe_col_grp", grp, !query.is_empty()))
                                                .default_open(!query.is_empty() || members.len() <= 20)
                                                .show(ui, |ui| {
                                                    let list = if matched.is_empty() { members } else { matched };
                                                    for c in list {
                                                        draw_col_entry(ui, c);
                                                    }
                                                });
                                        }
                                        continue;
                                    }
                                    let name = col["name"].as_str().unwrap_or("");
                                    if !query.is_empty() && !name.to_lowercase().contains(&query) {
                                        continue;
                                    }
                                    draw_col_entry(ui, col);
                                }
                            });
                        if let Some((cname, reference)) = insert_ref {
                            self.selected_col_name = cname;
                            self.selected_reference = reference.clone();
                            self.insert(&reference);
                        }
                        ui.separator();
                        ui.strong(t("Constants", "常量"));
                        egui::ScrollArea::vertical()
                            .id_salt("formula_constants")
                            .max_height((body_h - cols_h - 68.0).max(60.0))
                            .show(ui, |ui| {
                                for (label, template) in [
                                    ("pi", "Pi()"),
                                    ("e", "Exp(1)"),
                                    (".", "."),
                                    ("-1", "-1"),
                                    ("0", "0"),
                                    ("1", "1"),
                                    ("2", "2"),
                                ] {
                                    if ui.selectable_label(false, label).clicked() {
                                        self.insert(template);
                                    }
                                }
                            });
                    },
                );
                let (divider, _) = ui.allocate_exact_size(egui::vec2(6.0, body_h), egui::Sense::hover());
                ui.painter().vline(divider.center().x, divider.y_range(), ui.visuals().widgets.noninteractive.bg_stroke);

                // Pane 3: Operator toolbar + Full-height Math Canvas / Source Editor
                ui.allocate_ui_with_layout(
                    egui::vec2(expr_w, body_h),
                    egui::Layout::top_down(egui::Align::Min),
                    |ui| {
                        ui.horizontal_wrapped(|ui| {
                            ui.spacing_mut().item_spacing.x = 3.0;
                            for (label, tip, template) in [
                                ("+", "Add", "(«x» + 1)"),
                                ("−", "Subtract", "(«x» - 1)"),
                                ("×", "Multiply", "(«x» * 1)"),
                                ("÷", "Divide", "(«x» / 1)"),
                                ("xʸ", "Power", "(«x» ^ 2)"),
                                ("√", "Square Root", "Sqrt(«x»)"),
                                ("±", "Negate", "(-«x»)"),
                                ("( )", "Parentheses", "(«x»)"),
                                ("π", "Pi", "Pi()"),
                                (".", "Missing", "."),
                            ] {
                                if ui.button(label).on_hover_text(tip).clicked() {
                                    self.insert(template);
                                }
                            }
                        });
                        ui.add_space(4.0);
                        let canvas_h = (body_h - 46.0).max(180.0);
                        if self.structured_view {
                            egui::Frame::new()
                                .fill(Color32::WHITE)
                                .stroke(Stroke::new(1.0_f32, Color32::from_gray(185)))
                                .inner_margin(egui::Margin::same(10))
                                .show(ui, |ui| {
                                    let inner_w = (expr_w - 22.0).max(160.0);
                                    ui.set_max_width(inner_w);
                                    egui::ScrollArea::both()
                                        .id_salt("formula_structured_canvas")
                                        .max_width(inner_w)
                                        .min_scrolled_height(canvas_h - 20.0)
                                        .max_height(canvas_h - 20.0)
                                        .auto_shrink([false, false])
                                        .show(ui, |ui| {
                                            if let Some(tree) = parse_structured_formula(&self.formula) {
                                                let st = MathStyle::new(self.zoom);
                                                render_fexpr(ui, &tree, &st, &mut self.expanded_matrices, 0, true);
                                            } else {
                                                ui.weak(t(
                                                    "Empty formula — click Source Text or a column/function to begin.",
                                                    "空公式 — 点击“表达式源码”或左侧列/函数开始编辑。",
                                                ));
                                            }
                                        });
                                });
                            if self.imported_formula {
                                ui.add(
                                    egui::Label::new(
                                        RichText::new(t(
                                            "Imported cached formula (click [m × n] matrix chips to inspect; switch to Source Text to edit).",
                                            "导入的缓存公式（点击 [m × n] 矩阵块可展开查看；切换至“表达式源码”可编辑）。",
                                        ))
                                        .weak(),
                                    )
                                    .wrap(),
                                );
                            }
                        } else {
                            let id = ui.id().with("formula_expression");
                            if self.focus_editor {
                                let mut state = egui::TextEdit::load_state(ctx, id).unwrap_or_default();
                                state.cursor.set_char_range(Some(egui::text::CCursorRange::two(
                                    egui::text::CCursor::new(self.selection.start),
                                    egui::text::CCursor::new(self.selection.end),
                                )));
                                state.store(ctx, id);
                                ctx.memory_mut(|m| m.request_focus(id));
                                self.focus_editor = false;
                            }
                            egui::ScrollArea::vertical()
                                .id_salt("formula_raw_scroll")
                                .max_height(canvas_h - 18.0)
                                .show(ui, |ui| {
                                    let output = egui::TextEdit::multiline(&mut self.formula)
                                        .id(id)
                                        .code_editor()
                                        .desired_rows(((canvas_h / 18.0) as usize).max(10))
                                        .desired_width(f32::INFINITY)
                                        .hint_text(t("Example: Log(:x) + :y", "示例：Log(:x) + :y"))
                                        .show(ui);
                                    if let Some(range) = output.cursor_range {
                                        self.selection = range.as_sorted_char_range();
                                    }
                                    if output.response.changed() {
                                        self.changed();
                                    }
                                });
                            ui.weak(t(
                                "Select text before inserting a function to wrap the selection.",
                                "选中表达式后插入函数，可将该表达式作为参数。",
                            ));
                        }
                    },
                );
            });

            if self.preview_open && !self.preview.is_null() {
                ui.separator();
                ui.horizontal(|ui| {
                    ui.strong(t("Preview", "预览"));
                    ui.label(format!(
                        "{}: {}  ·  {}: {}",
                        t("Rows", "行数"),
                        self.preview["rows"],
                        t("Missing", "缺失"),
                        self.preview["missing"]
                    ));
                });
                egui::ScrollArea::vertical()
                    .id_salt("formula_preview")
                    .max_height(88.0)
                    .show(ui, |ui| {
                        egui::Grid::new("formula_preview_values").striped(true).show(ui, |ui| {
                            for row in self.preview["preview"].as_array().into_iter().flatten() {
                                ui.label(row["row"].to_string());
                                ui.label(crate::table_statistics::number(&row["value"], false));
                                ui.end_row();
                            }
                        });
                    });
            }

            ui.separator();
            ui.allocate_ui_with_layout(
                egui::vec2(total_w, 26.0),
                egui::Layout::left_to_right(egui::Align::Center),
                |ui| {
                    let valid = !self.name.trim().is_empty() && !self.formula.trim().is_empty();
                    if ui.add_enabled(valid, egui::Button::new(t("Preview", "预览"))).clicked() {
                        self.close_after_apply = false;
                        self.preview_open = true;
                        action = Some(false);
                    }
                    ui.label(t("Random seed", "随机种子"));
                    if ui.add(egui::DragValue::new(&mut self.seed).range(0..=i32::MAX as u32)).changed() {
                        self.changed();
                    }
                    if self.applied {
                        ui.label(t("Formula saved.", "公式已保存。"));
                    }
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if ui.add_enabled(valid, egui::Button::new(t("Apply", "应用"))).clicked() {
                            self.close_after_apply = false;
                            action = Some(true);
                        }
                        if ui.button(t("Cancel", "取消")).clicked() {
                            close = true;
                        }
                        if ui.add_enabled(valid, egui::Button::new(t("OK", "确定"))).clicked() {
                            self.close_after_apply = true;
                            action = Some(true);
                        }
                    });
                },
            );
        });

        if stale {
            ui.colored_label(
                Color32::DARK_RED,
                t(
                    "The source table has changed. Reopen the Formula Editor.",
                    "源数据表已更换，请重新打开公式编辑器。",
                ),
            );
        }
        if self.source["suppressed"] == true {
            ui.label(t(
                "Formula evaluation is suppressed. Apply saves the formula; use Rerun Formulas to update cells.",
                "当前已禁止公式计算。应用会保存公式；使用“重新计算公式”更新单元格。",
            ));
        }
        if self.pending {
            ui.label(t("Calculating…", "正在计算…"));
        }
        if !self.error.is_empty() {
            ui.colored_label(Color32::DARK_RED, &self.error);
        }

        (action.map(|apply| self.request(apply)), !close)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unicode_insertion_wraps_selection_and_keeps_valid_character_offsets() {
        let mut text = "Log(:温度) + 1".to_string();
        let range = replace_chars(&mut text, 4..7, ":Name( \"细胞 数\" )");
        assert_eq!(text, "Log(:Name( \"细胞 数\" )) + 1");
        assert_eq!(range.start, 19); // 4-character prefix + 15 inserted characters
        let mut editor = FormulaEditor::new(&Snapshot::default(), None);
        editor.formula = ":温度 + :时间".into();
        editor.selection = 0..3;
        editor.insert("Log(«x»)");
        assert_eq!(editor.formula, "Log(:温度) + :时间");
    }

    #[test]
    fn parses_complex_ci_formula_with_whitespace_matrix_and_vec_quadratic() {
        let f = "0.3338 + 1.9199 * :T1 - As Constant(t Quantile(1 - 0.05 / 2, 51)) * Sqrt(Vec Quadratic([0.044 -0.001 0.005, -0.001 0.032 0.002, 0.005 0.002 0.051], Matrix({{1, :T1, H Direct Product(:T1 - 0.169, :T2 - (-0.084))}})) * 0.58 + 0.58)";
        let tree = parse_structured_formula(f).expect("parsed CI formula");
        let FExpr::Add(terms) = tree else {
            panic!("expected top-level Add, got {tree:?}");
        };
        assert_eq!(terms.len(), 3);
        assert!(terms[2].0, "third term should be subtracted");
        let FExpr::Mul(ref mul_terms) = terms[2].1 else {
            panic!("expected Mul for CI half-width");
        };
        assert!(matches!(&mul_terms[0], FExpr::Call(nm, _) if nm == "As Constant"));
        let FExpr::Call(ref sq_name, ref sq_args) = mul_terms[1] else {
            panic!("expected Sqrt call");
        };
        assert_eq!(sq_name, "Sqrt");
        let FExpr::Add(ref inner_add) = sq_args[0] else {
            panic!("expected Add inside Sqrt");
        };
        let FExpr::Mul(ref vq_mul) = inner_add[0].1 else {
            panic!("expected Mul inside Sqrt");
        };
        let FExpr::Call(ref vq_name, ref vq_args) = vq_mul[0] else {
            panic!("expected Vec Quadratic call");
        };
        assert_eq!(vq_name, "Vec Quadratic");
        match &vq_args[0] {
            FExpr::Matrix { rows, .. } => {
                assert_eq!(rows.len(), 3);
                assert_eq!(rows[0], vec!["0.044", "-0.001", "0.005"]);
                assert_eq!(rows[1], vec!["-0.001", "0.032", "0.002"]);
            }
            other => panic!("expected 3x3 Matrix, got {other:?}"),
        }
        assert!(matches!(&vq_args[1], FExpr::Call(nm, _) if nm == "Matrix"));
    }

    #[test]
    fn stale_replies_do_not_install_preview_or_replace_the_editor() {
        let snapshot = Snapshot {
            table_generation: 7,
            ..Default::default()
        };
        let mut editor = FormulaEditor::new(&snapshot, None);
        let source = native!({"table_generation":7,"column":"","name":"Result","formula":"",
            "data_type":"Numeric","modeling_type":"Continuous","columns":[],"catalog":[]});
        assert!(editor.receive_source(&source));
        editor.formula = "Row()".into();
        let mut request = editor.request(false);
        assert_eq!(request["formula"], "Row()");
        request["formula"] = native!("N Row()");
        assert!(!editor.receive(&request));
        assert!(editor.preview.is_null());
        request["formula"] = native!("Row()");
        request["applied"] = native!(true);
        editor.close_after_apply = true;
        assert!(editor.receive(&request));
        assert_eq!(editor.column, "Result");
        assert!(!editor.pending);
    }
}
