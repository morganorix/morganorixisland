//! `player-tick`: `PLAYER_TICK` (seconds) is the period (milliseconds) of the
//! `every Nms while player.playing` that moves the bar of the player (`every` refuses a name).

use crate::common::{assigned, digits, spaces_all};
use pleamar_lint::project::{LineFinding, Rule, numbered_lines};

/// The rule.
pub struct PlayerTick;
crate::without_options!(PlayerTick);

impl Rule for PlayerTick {
    fn check(&self, text: &str) -> Vec<LineFinding> {
        let tick = numbered_lines(text).find_map(|(number, line)| {
            spaces_all(line)
                .starts_with("let PLAYER_TICK = ")
                .then(|| assigned(line, "let PLAYER_TICK"))
                .flatten()
                .map(|value| (number, value))
        });
        let period = numbered_lines(text).find_map(|(_, line)| {
            let rest = spaces_all(line).strip_prefix("every ")?;
            let period = digits(rest);
            rest.get(period.len()..)?.starts_with("ms while player.playing").then_some(period)
        });
        let seconds = tick.and_then(|(_, value)| value.parse::<f64>().ok());
        let milliseconds = period.and_then(|value| value.parse::<f64>().ok());
        let same = seconds
            .zip(milliseconds)
            .is_some_and(|(seconds, milliseconds)| (seconds * 1000.0 - milliseconds).abs() < 1e-6);
        if same {
            return Vec::new();
        }
        let (line, value) = tick.unwrap_or((1, "?"));
        vec![LineFinding::new(
            line,
            format!("PLAYER_TICK is {value} s, but its `every` is {} ms", period.unwrap_or("?")),
        )]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_one;

    #[test]
    fn faulty_is_found() {
        assert_eq!(
            run_one(&PlayerTick, "a\n  let PLAYER_TICK = 0.25   // s\n  every 500ms while player.playing and x { }\n"),
            [2]
        );
        assert_eq!(run_one(&PlayerTick, "a\n"), [1]);
    }

    #[test]
    fn correct_is_silent() {
        assert!(
            run_one(
                &PlayerTick,
                "  let PLAYER_TICK = 0.25\n  every 90ms while open { }\n  every 250ms while player.playing { }\n"
            )
            .is_empty()
        );
    }
}
