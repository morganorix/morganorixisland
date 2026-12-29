//! `media-peek`: the numbers of `emit peek n` are the same in `Constants.PEEK`,
//! `bin/media-key` (all of them) and `bin/keyboard-watch` (those it uses).

use crate::common::{Files, code_lines, digits, leading, spaces};
use pleamar_lint::project::numbered_lines;
use std::collections::BTreeMap;

const CONSTANTS: &str = "src/Core/Support/Constants.luau";
const MEDIA: &str = "bin/media-key";
const KEYBOARD: &str = "bin/keyboard-watch";

/// The rule.
pub struct MediaPeek;
crate::compares_files!(MediaPeek);

/// Page names in lower case: their line and their number.
type Peeks = BTreeMap<String, (usize, String)>;

/// `Constants.PEEK = { name = N, … }`.
fn constants(text: &str) -> Peeks {
    code_lines(text, "--")
        .filter_map(|(number, line)| Some((number, line.split("Constants.PEEK = {").nth(1)?.split_once('}')?.0)))
        .flat_map(|(number, inside)| inside.split(',').map(move |pair| (number, pair)))
        .filter_map(|(number, pair)| {
            let (name, value) = pair.split_once('=')?;
            Some((name.trim().to_owned(), (number, value.trim().to_owned())))
        })
        .collect()
}

/// `PEEK_NAME`, `between`, then a number, at the start of a line (after `head`).
fn script(text: &str, head: &str, between: impl Fn(&str) -> &str) -> Peeks {
    numbered_lines(text)
        .filter_map(|(number, line)| {
            let rest = line.strip_prefix(head)?.strip_prefix("PEEK_")?;
            let name = leading(rest, |c| c.is_ascii_uppercase());
            let value = digits(between(rest.get(name.len()..)?));
            (!name.is_empty() && !value.is_empty()).then(|| (name.to_lowercase(), (number, value.to_owned())))
        })
        .collect()
}

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let logic = constants(set.text(CONSTANTS));
    if logic.is_empty() {
        set.report(CONSTANTS, 1, "Constants.PEEK not found");
    }
    let media = script(set.text(MEDIA), "set ", |rest| rest.strip_prefix(' ').unwrap_or_default());
    let keyboard = script(set.text(KEYBOARD), "", |rest| {
        let rest = spaces(spaces(rest).strip_prefix('=').unwrap_or_default());
        rest.strip_prefix('"').unwrap_or(rest)
    });
    if keyboard.is_empty() {
        set.report(KEYBOARD, 1, "PEEK_… not found");
    }
    for (path, peeks) in [(MEDIA, &media), (KEYBOARD, &keyboard)] {
        for (name, (line, value)) in peeks {
            let wanted = logic.get(name).map_or("absent", |(_, value)| value.as_str());
            if wanted != value {
                set.report(path, *line, format!("peek {name} is {value}, but {wanted} in Constants.PEEK"));
            }
        }
    }
    for (name, (line, _)) in logic.iter().filter(|(name, _)| !media.contains_key(*name)) {
        set.report(CONSTANTS, *line, format!("peek {name} absent from {MEDIA}"));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    fn run(constants: &str) -> Vec<String> {
        run_files(
            &MediaPeek,
            &[
                (CONSTANTS, constants),
                (MEDIA, "set PEEK_SOUND 0       # pages\nset PEEK_KEYBOARD 2\n"),
                (KEYBOARD, "PEEK_KEYBOARD = \"2\"\n"),
            ],
        )
    }

    #[test]
    fn faulty_is_found() {
        assert_eq!(
            run("Constants.PEEK = { sound = 0, keyboard = 3 }\n"),
            [
                "bin/media-key:2: peek keyboard is 2, but 3 in Constants.PEEK",
                "bin/keyboard-watch:1: peek keyboard is 2, but 3 in Constants.PEEK"
            ]
        );
        assert_eq!(run("Constants.PEEK = { sound = 0, keyboard = 2, display = 1 }\n").len(), 1);
        assert!(run("").iter().any(|found| found.ends_with("Constants.PEEK not found")));
    }

    #[test]
    fn correct_is_silent() {
        assert!(run("Constants.PEEK = { sound = 0, keyboard = 2 }\n").is_empty());
    }
}
