//! `battery-threshold`: `BAT_LOW` of Battery.plm (the button turns red) is the highest
//! of the `LEVELS` of PowerWatch (the first warning).

use crate::common::{Files, code_lines, number_after};

const BATTERY: &str = "src/View/Widget/Battery.plm";
const WATCH: &str = "src/Core/Support/PowerWatch.luau";

/// The rule.
pub struct BatteryThreshold;
crate::compares_files!(BatteryThreshold);

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let low = number_after(set.text(BATTERY), "//", "let BAT_LOW = ");
    let highest = code_lines(set.text(WATCH), "--").find_map(|(_, line)| {
        line.split("local LEVELS = {")
            .nth(1)?
            .split_once('}')?
            .0
            .split(',')
            .filter_map(|level| level.trim().parse::<u32>().ok())
            .max()
    });
    let value = low.and_then(|(_, value)| value.parse::<u32>().ok());
    if value.is_none() || value != highest {
        let shown = |value: Option<u32>| value.map_or_else(|| "?".to_owned(), |value| value.to_string());
        set.report(
            BATTERY,
            low.map_or(1, |(line, _)| line),
            format!("BAT_LOW is {}, but the highest of LEVELS in {WATCH} is {}", shown(value), shown(highest)),
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    fn run(battery: &str, watch: &str) -> Vec<String> {
        run_files(&BatteryThreshold, &[(BATTERY, battery), (WATCH, watch)])
    }

    #[test]
    fn faulty_is_found() {
        let found = run("\n    let BAT_LOW = 25\n", "local LEVELS = { 10, 20 }\n");
        assert_eq!(found, [format!("{BATTERY}:2: BAT_LOW is 25, but the highest of LEVELS in {WATCH} is 20")]);
        assert_eq!(run("", "").len(), 1);
    }

    #[test]
    fn correct_is_silent() {
        assert!(run("    let BAT_LOW = 20   // red\n", "local LEVELS = { 10, 20 }   -- levels\n").is_empty());
    }
}
