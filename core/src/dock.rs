//! Cross-platform floating Dock 4-edge 12-slot state & drag-snap geometry.
//!
//! Mirrors `BNDockView.h` & `BNRootViewController.m` (`resolveSnapForPoint:` /
//! `targetFrameForPosition:`) so iOS, Android, and future clients share the
//! exact same slot layout, deadzone hysteresis, and capsule dimensions.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(i32)]
pub enum DockPosition {
    Left = 0,
    Right = 1,
    Top = 2,
    Bottom = 3,
}

impl DockPosition {
    pub fn from_i32(v: i32) -> Self {
        match v {
            1 => Self::Right,
            2 => Self::Top,
            3 => Self::Bottom,
            _ => Self::Left,
        }
    }

    pub fn is_horizontal(self) -> bool {
        matches!(self, Self::Top | Self::Bottom)
    }

    pub fn title(self) -> &'static str {
        match self {
            Self::Left => "左侧",
            Self::Right => "右侧",
            Self::Top => "顶部",
            Self::Bottom => "底部",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(i32)]
pub enum DockAlignment {
    Start = 0,
    Center = 1,
    End = 2,
}

impl DockAlignment {
    pub fn from_i32(v: i32) -> Self {
        match v {
            0 => Self::Start,
            2 => Self::End,
            _ => Self::Center,
        }
    }

    pub fn title(self, pos: DockPosition) -> &'static str {
        if pos.is_horizontal() {
            match self {
                Self::Start => "偏左",
                Self::Center => "中间",
                Self::End => "偏右",
            }
        } else {
            match self {
                Self::Start => "偏上",
                Self::Center => "偏中",
                Self::End => "偏下",
            }
        }
    }
}

pub fn snap_drag(
    x: f64,
    y: f64,
    width: f64,
    height: f64,
    cur_pos: i32,
    cur_align: i32,
) -> (DockPosition, DockAlignment, bool) {
    let w = width.max(1.0);
    let h = height.max(1.0);
    let nx = (x / w).clamp(0.0, 1.0);
    let ny = (y / h).clamp(0.0, 1.0);

    let current_pos = DockPosition::from_i32(cur_pos);
    let current_align = DockAlignment::from_i32(cur_align);
    let allow_rails = true;

    let mut pos = current_pos;
    let in_snap_zone: bool;
    if !allow_rails {
        if ny <= 0.26 {
            pos = DockPosition::Top;
            in_snap_zone = true;
        } else if ny >= 0.74 {
            pos = DockPosition::Bottom;
            in_snap_zone = true;
        } else {
            in_snap_zone = false;
        }
    } else {
        let in_left = nx <= 0.22;
        let in_right = nx >= 0.78;
        let in_top = ny <= 0.24;
        let in_bottom = ny >= 0.76;
        in_snap_zone = in_left || in_right || in_top || in_bottom;
        if in_snap_zone {
            let mut best = 2.0_f64;
            if in_left && nx < best {
                best = nx;
                pos = DockPosition::Left;
            }
            if in_right && (1.0 - nx) < best {
                best = 1.0 - nx;
                pos = DockPosition::Right;
            }
            if in_top && ny < best {
                best = ny;
                pos = DockPosition::Top;
            }
            if in_bottom && (1.0 - ny) < best {
                pos = DockPosition::Bottom;
            }
        }
    }

    if !in_snap_zone {
        return (current_pos, current_align, false);
    }

    let t = if pos.is_horizontal() { nx } else { ny };
    let align = if t < 0.33 {
        DockAlignment::Start
    } else if t > 0.67 {
        DockAlignment::End
    } else if (0.37..=0.63).contains(&t) {
        DockAlignment::Center
    } else if pos == current_pos {
        current_align
    } else {
        DockAlignment::Center
    };

    (pos, align, true)
}

pub fn snap_drag_json(
    x: f64,
    y: f64,
    width: f64,
    height: f64,
    cur_pos: i32,
    cur_align: i32,
) -> String {
    let (pos, align, in_snap_zone) = snap_drag(x, y, width, height, cur_pos, cur_align);
    let label = format!("{} · {}", pos.title(), align.title(pos));
    format!(
        "{{\"position\":{},\"alignment\":{},\"horizontal\":{},\"in_snap_zone\":{},\"label\":\"{}\"}}",
        pos as i32,
        align as i32,
        pos.is_horizontal(),
        in_snap_zone,
        label
    )
}

pub fn resolve_metrics_json(
    width_dp: f64,
    height_dp: f64,
    pos_raw: i32,
    align_raw: i32,
    expanded: bool,
    capsule: bool,
    edge_hidden: bool,
) -> String {
    let w_total = width_dp.max(240.0);
    let h_total = height_dp.max(240.0);
    let mut pos = DockPosition::from_i32(pos_raw);
    let align = DockAlignment::from_i32(align_raw);

    let allow_rails = true;
    if !allow_rails && !pos.is_horizontal() {
        pos = DockPosition::Bottom;
    }

    let corner_radius = 25.0_f64;
    let (dock_w, dock_h, edge_margin, corner) = if pos.is_horizontal() {
        let narrow_phone_bar = !capsule && w_total < 500.0;
        let hw = if capsule {
            224.0
        } else if narrow_phone_bar {
            (w_total - 16.0).clamp(240.0, 476.0)
        } else {
            (w_total - 24.0).clamp(240.0, 600.0)
        };
        let hh = if capsule {
            52.0
        } else if narrow_phone_bar {
            54.0
        } else {
            58.0
        };
        let margin = if edge_hidden {
            -(hh - 10.0)
        } else if narrow_phone_bar {
            if pos == DockPosition::Top { 10.0 } else { 12.0 }
        } else if pos == DockPosition::Top {
            12.0
        } else {
            14.0
        };
        let horiz_corner = if narrow_phone_bar { 24.0 } else { corner_radius };
        (hw, hh, margin, horiz_corner)
    } else {
        let compact_rail = h_total < 460.0;
        let rw = if capsule {
            52.0
        } else if expanded {
            88.0
        } else {
            60.0
        };
        let pref_h: f64 = if capsule {
            216.0
        } else if compact_rail {
            284.0
        } else {
            400.0
        };
        let rh = pref_h.min((h_total - 28.0).max(120.0));
        // Left/Right semi-hidden keeps full Dock width/height and r=25dp, tucking off-screen
        // via negative edge_margin_dp = -(width - 10.0) so a slim 10dp strip peeks on-screen.
        let margin = if edge_hidden { -(rw - 10.0) } else { 12.0 };
        (rw, rh, margin, corner_radius)
    };

    format!(
        "{{\"position\":{},\"alignment\":{},\"horizontal\":{},\"allow_rails\":{},\"width_dp\":{:.1},\"height_dp\":{:.1},\"edge_margin_dp\":{:.1},\"corner_radius_dp\":{:.1}}}",
        pos as i32,
        align as i32,
        pos.is_horizontal(),
        allow_rails,
        dock_w,
        dock_h,
        edge_margin,
        corner
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn snaps_all_12_slots_on_tablet_landscape() {
        let cases = [
            (0.08, 0.15, 0, 0),
            (0.08, 0.50, 0, 1),
            (0.08, 0.85, 0, 2),
            (0.92, 0.15, 1, 0),
            (0.92, 0.50, 1, 1),
            (0.92, 0.85, 1, 2),
            (0.15, 0.10, 2, 0),
            (0.50, 0.10, 2, 1),
            (0.85, 0.10, 2, 2),
            (0.15, 0.90, 3, 0),
            (0.50, 0.90, 3, 1),
            (0.85, 0.90, 3, 2),
        ];
        for (nx, ny, exp_p, exp_a) in cases {
            let (p, a, in_zone) = snap_drag(nx * 1000.0, ny * 600.0, 1000.0, 600.0, 0, 1);
            assert!(in_zone);
            assert_eq!((p as i32, a as i32), (exp_p, exp_a));
        }
    }

    #[test]
    fn holds_current_edge_in_center_deadzone() {
        for edge in 0..=3 {
            let (p, a, in_zone) = snap_drag(500.0, 300.0, 1000.0, 600.0, edge, 2);
            assert!(!in_zone);
            assert_eq!(p as i32, edge);
            assert_eq!(a as i32, 2);
        }
        let json = snap_drag_json(500.0, 300.0, 1000.0, 600.0, 1, 0);
        assert!(json.contains("\"in_snap_zone\":false"));
    }

    #[test]
    fn allows_rails_on_portrait_narrow_width() {
        let json = resolve_metrics_json(412.0, 915.0, 0, 1, true, true, false);
        assert!(json.contains("\"allow_rails\":true"));
        assert!(json.contains("\"position\":0"));
        assert!(json.contains("\"width_dp\":52.0"));
        assert!(json.contains("\"height_dp\":216.0"));
    }

    #[test]
    fn snaps_all_4_edges_on_portrait_phone() {
        let cases = [
            (0.08, 0.15, 0, 0),
            (0.08, 0.50, 0, 1),
            (0.08, 0.85, 0, 2),
            (0.92, 0.15, 1, 0),
            (0.92, 0.50, 1, 1),
            (0.92, 0.85, 1, 2),
            (0.15, 0.10, 2, 0),
            (0.50, 0.10, 2, 1),
            (0.85, 0.10, 2, 2),
            (0.15, 0.90, 3, 0),
            (0.50, 0.90, 3, 1),
            (0.85, 0.90, 3, 2),
        ];
        for (nx, ny, exp_p, exp_a) in cases {
            let (p, a, in_zone) = snap_drag(nx * 411.0, ny * 731.0, 411.0, 731.0, 3, 1);
            assert!(in_zone);
            assert_eq!((p as i32, a as i32), (exp_p, exp_a));
        }

        let (p_hold, a_hold, in_center) = snap_drag(205.5, 365.5, 411.0, 731.0, 0, 2);
        assert!(!in_center);
        assert_eq!(p_hold, DockPosition::Left);
        assert_eq!(a_hold, DockAlignment::End);
    }

    #[test]
    fn edge_hidden_horizontal_dock_leaves_10dp_peek_margin() {
        let top_narrow = resolve_metrics_json(411.0, 731.0, 2, 1, false, false, true);
        assert!(top_narrow.contains("\"position\":2"));
        assert!(top_narrow.contains("\"horizontal\":true"));
        assert!(top_narrow.contains("\"width_dp\":395.0"));
        assert!(top_narrow.contains("\"height_dp\":54.0"));
        assert!(top_narrow.contains("\"edge_margin_dp\":-44.0"));
        assert!(top_narrow.contains("\"corner_radius_dp\":24.0"));

        let top_tablet = resolve_metrics_json(834.0, 1112.0, 2, 1, false, false, true);
        assert!(top_tablet.contains("\"width_dp\":600.0"));
        assert!(top_tablet.contains("\"height_dp\":58.0"));
        assert!(top_tablet.contains("\"edge_margin_dp\":-48.0"));
        assert!(top_tablet.contains("\"corner_radius_dp\":25.0"));

        let bottom_capsule = resolve_metrics_json(411.0, 731.0, 3, 1, false, true, true);
        assert!(bottom_capsule.contains("\"position\":3"));
        assert!(bottom_capsule.contains("\"horizontal\":true"));
        assert!(bottom_capsule.contains("\"width_dp\":224.0"));
        assert!(bottom_capsule.contains("\"height_dp\":52.0"));
        assert!(bottom_capsule.contains("\"edge_margin_dp\":-42.0"));
        assert!(bottom_capsule.contains("\"corner_radius_dp\":25.0"));
    }

    #[test]
    fn narrow_phone_vs_tablet_horizontal_dock_geometry() {
        let phone = resolve_metrics_json(411.0, 731.0, 3, 1, false, false, false);
        assert!(phone.contains("\"width_dp\":395.0"));
        assert!(phone.contains("\"height_dp\":54.0"));
        assert!(phone.contains("\"corner_radius_dp\":24.0"));
        assert!(phone.contains("\"edge_margin_dp\":12.0"));

        let tablet = resolve_metrics_json(600.0, 960.0, 3, 1, false, false, false);
        assert!(tablet.contains("\"width_dp\":576.0"));
        assert!(tablet.contains("\"height_dp\":58.0"));
        assert!(tablet.contains("\"corner_radius_dp\":25.0"));
        assert!(tablet.contains("\"edge_margin_dp\":14.0"));
    }

    #[test]
    fn edge_hidden_rails_preserve_full_dimensions_with_10dp_peek_margin() {
        let expanded_hidden = resolve_metrics_json(1280.0, 800.0, 0, 1, true, false, true);
        assert!(expanded_hidden.contains("\"width_dp\":88.0"));
        assert!(expanded_hidden.contains("\"height_dp\":400.0"));
        assert!(expanded_hidden.contains("\"edge_margin_dp\":-78.0"));
        assert!(expanded_hidden.contains("\"corner_radius_dp\":25.0"));

        let collapsed_hidden = resolve_metrics_json(1280.0, 800.0, 1, 1, false, false, true);
        assert!(collapsed_hidden.contains("\"width_dp\":60.0"));
        assert!(collapsed_hidden.contains("\"height_dp\":400.0"));
        assert!(collapsed_hidden.contains("\"edge_margin_dp\":-50.0"));
        assert!(collapsed_hidden.contains("\"corner_radius_dp\":25.0"));

        let capsule_hidden = resolve_metrics_json(1280.0, 800.0, 0, 1, false, true, true);
        assert!(capsule_hidden.contains("\"width_dp\":52.0"));
        assert!(capsule_hidden.contains("\"height_dp\":216.0"));
        assert!(capsule_hidden.contains("\"edge_margin_dp\":-42.0"));
        assert!(capsule_hidden.contains("\"corner_radius_dp\":25.0"));
    }

    #[test]
    fn allows_four_edges_on_phone_landscape_with_compact_rail_height() {
        let (p_left, _, in_left) = snap_drag(40.0, 200.0, 731.0, 411.0, 3, 1);
        assert!(in_left);
        assert_eq!(p_left, DockPosition::Left);

        let (p_right, _, in_right) = snap_drag(690.0, 200.0, 731.0, 411.0, 3, 1);
        assert!(in_right);
        assert_eq!(p_right, DockPosition::Right);

        let json = resolve_metrics_json(731.0, 411.0, 1, 1, false, false, false);
        assert!(json.contains("\"allow_rails\":true"));
        assert!(json.contains("\"position\":1"));
        assert!(json.contains("\"height_dp\":284.0"));
    }
}
