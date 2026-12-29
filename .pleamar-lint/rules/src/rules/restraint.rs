//! `restraint`: `~stretch` and `~release` only in Goo and Vanish; every other
//! restraint (`~stretch` or `~tug`) breaks after the same delay as Goo, whose break follows its clock
//! (`let HELD_SECONDS`), not an `after` step.

use crate::common::{digits, is_word, plm};
use pleamar_lint::project::{LineFinding, Rule, numbered_lines};
use std::collections::BTreeMap;

/// The rule.
pub struct Restraint;
crate::without_options!(Restraint);

/// Whether `code` uses the spring `~name` (`\>` after it).
pub fn uses_spring(code: &str, name: &str) -> bool {
    let wanted = format!("~{name}");
    code.match_indices(&wanted)
        .any(|(at, _)| !code.get(at + wanted.len()..).and_then(|rest| rest.chars().next()).is_some_and(is_word))
}

/// `let HELD_SECONDS = X` of `code`, written as the matching `after Nms`.
fn held_after(code: &str) -> Option<String> {
    let value = code.trim_start().strip_prefix("let HELD_SECONDS = ")?.split_whitespace().next()?;
    let seconds: f64 = value.parse().ok()?;
    Some(format!("after {:.0}ms", seconds * 1000.0))
}

/// First `after Nms` of `code`.
pub fn after_ms(code: &str) -> Option<String> {
    code.match_indices("after ").find_map(|(at, _)| {
        let rest = code.get(at + 6..)?;
        let number = digits(rest);
        (!number.is_empty() && rest.get(number.len()..)?.starts_with("ms")).then(|| format!("after {number}ms"))
    })
}

impl Rule for Restraint {
    fn check(&self, text: &str) -> Vec<LineFinding> {
        let mut found = Vec::new();
        let mut component = String::new();
        let mut pending: Option<String> = None;
        let mut reference: Option<String> = None;
        let mut breaks: BTreeMap<String, (String, usize)> = BTreeMap::new();
        for (number, raw) in numbered_lines(text) {
            let code = plm(raw);
            if let Some(rest) = code.trim_start_matches(' ').strip_prefix("component ") {
                let field = rest.split_whitespace().next().unwrap_or_default();
                component = field.split('(').next().unwrap_or_default().to_owned();
            }
            if component == "Goo"
                && let Some(delay) = held_after(code)
            {
                reference = Some(delay);
            }
            let held = uses_spring(code, "stretch");
            if (held || uses_spring(code, "release")) && component != "Goo" && component != "Vanish" {
                found.push(LineFinding::new(number, format!("restraint spring outside Goo (in {component})")));
            }
            if held || uses_spring(code, "tug") {
                pending = Some(component.clone());
                continue;
            }
            if let Some(owner) = pending.as_ref()
                && let Some(delay) = after_ms(code)
            {
                if owner != "Goo" {
                    breaks.insert(owner.clone(), (delay, number));
                }
                pending = None;
            }
        }
        let reference = reference.unwrap_or_default();
        for (owner, (delay, number)) in breaks {
            if delay != reference {
                found.push(LineFinding::new(number, format!("{owner} breaks {delay}, Goo {reference}")));
            }
        }
        found
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_one;

    const GOO: &str = "component Goo(p) {\n prop k = 0 ~stretch\n let HELD_SECONDS = 0.42\n}\ncomponent Droplet() {\n grow: 1 after 600ms\n}\n";

    #[test]
    fn faulty_is_found() {
        let text = format!(
            "{GOO}component Vanish() {{\n prop t = 0 ~tug\n t: 0 after 300ms\n}}\ncomponent X() {{\n prop r = 0 ~release\n}}\n"
        );
        assert_eq!(run_one(&Restraint, &text), [13, 10]);
    }

    #[test]
    fn correct_is_silent() {
        let text = format!("{GOO}component Vanish() {{\n prop t = 0 ~tug\n t: 0 after 420ms\n}}\n");
        assert!(run_one(&Restraint, &text).is_empty());
    }
}
