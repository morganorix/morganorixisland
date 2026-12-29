//! `panel-fit`: the highest panel, its jelly bounce, its shadow and PANEL_ROOM fit in
//! SURF_HEIGHT. An unreadable value is a finding.

use crate::common::{Files, assigned, code, digits, line_of, plm, spaces};

const SURFACES: &str = "src/View/Component/Surfaces.plm";
const MOTION: &str = "src/View/Theme/Motion.plm";
const NAMES: [&str; 8] =
    ["BAR_WIDE_HEIGHT", "PAGE_MAX_HEIGHT", "PAD", "BAR_HEIGHT", "SURF_HEIGHT", "SHADOW_Y", "SHADOW_BLUR", "PANEL_ROOM"];

/// The rule.
pub struct PanelFit;
crate::compares_files!(PanelFit);

/// Stiffness and damping of `spring jelly = k, c`.
fn jelly(code: &str) -> Option<(f64, f64)> {
    code.lines().find_map(|line| {
        let at = line.find("spring ")?;
        let rest = spaces(line.get(at + 7..)?).strip_prefix("jelly ")?;
        let rest = spaces(rest).strip_prefix('=')?;
        let (stiffness, damping) = spaces(rest).split_once(',')?;
        let damping = crate::common::leading(spaces(damping), |c| c.is_ascii_digit() || c == '.');
        Some((stiffness.trim().parse().ok()?, damping.parse().ok()?))
    })
}

/// N of `let PAGE_Y = BAR_WIDE_HEIGHT + N`.
fn page_y(code: &str) -> Option<i64> {
    code.lines().find_map(|line| {
        let rest = line.get(line.find("let PAGE_Y")? + 10..)?;
        let rest = spaces(spaces(rest).strip_prefix('=')?).strip_prefix("BAR_WIDE_HEIGHT")?;
        digits(spaces(spaces(rest).strip_prefix('+')?)).parse().ok()
    })
}

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let surfaces = code(set.text(SURFACES), "//");
    let values: Option<Vec<i64>> = NAMES
        .iter()
        .map(|name| {
            surfaces.lines().find_map(|line| assigned(line, &format!("let {name}"))).and_then(|v| v.parse().ok())
        })
        .collect();
    let line = line_of(set.text(SURFACES), |line| assigned(plm(line), "let SURF_HEIGHT").is_some());
    let read = (jelly(&code(set.text(MOTION), "//")), page_y(&surfaces), values);
    if let (Some((stiffness, damping)), Some(page_y), Some(values)) = read
        && let [wide, max_height, pad, bar, surface, shadow_y, shadow_blur, room] = values[..]
    {
        let bottom = page_y + wide + 2 + max_height + pad;
        let ratio = damping / (2.0 * stiffness.sqrt());
        let overshoot =
            if ratio >= 1.0 { 0.0 } else { (-ratio * std::f64::consts::PI / (1.0 - ratio * ratio).sqrt()).exp() };
        let bounce = overshoot * (bottom - bar) as f64;
        let need = bottom as f64 + bounce + (shadow_y + shadow_blur + room) as f64;
        if need > surface as f64 {
            set.report(SURFACES, line, format!("panel bottom {bottom} + bounce {bounce:.0} + shadow {} + room {room} = {need:.0} > SURF_HEIGHT {surface}", shadow_y + shadow_blur));
        }
    } else {
        set.report(SURFACES, 1, "unreadable value (jelly spring, PAGE_Y, BAR_WIDE_HEIGHT, PAGE_MAX_HEIGHT, PAD, BAR_HEIGHT, SURF_HEIGHT, SHADOW_Y, SHADOW_BLUR, PANEL_ROOM)");
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    const MOTION_TEXT: &str = "spring jelly = 200, 12\n";

    fn surfaces(surface: u32) -> String {
        format!(
            "let BAR_WIDE_HEIGHT = 50\nlet PAGE_Y = BAR_WIDE_HEIGHT + 10\nlet PAGE_MAX_HEIGHT = 800\nlet PAD = 10\nlet BAR_HEIGHT = 38\nlet SURF_HEIGHT = {surface}\nlet SHADOW_Y = 4\nlet SHADOW_BLUR = 20\nlet PANEL_ROOM = 8\n"
        )
    }

    #[test]
    fn faulty_is_found() {
        let text = surfaces(900);
        assert_eq!(run_files(&PanelFit, &[(SURFACES, &text), (MOTION, MOTION_TEXT)]).len(), 1);
        assert_eq!(run_files(&PanelFit, &[(SURFACES, "let PAD = x\n"), (MOTION, MOTION_TEXT)]).len(), 1);
    }

    #[test]
    fn correct_is_silent() {
        let text = surfaces(2000);
        assert!(run_files(&PanelFit, &[(SURFACES, &text), (MOTION, MOTION_TEXT)]).is_empty());
    }
}
