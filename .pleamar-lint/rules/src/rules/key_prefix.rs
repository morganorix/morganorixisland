//! `key-prefix`: a key built by hand (`"x:" ..`, `"x." ..`) twice in a file needs a
//! key function (`local function x_key(…)`) or a constant.

use crate::common::{code_lines, leading};
use pleamar_lint::project::{LineFinding, Rule};
use std::collections::BTreeMap;

/// The rule.
pub struct KeyPrefix;
crate::without_options!(KeyPrefix);

/// Prefixes of a line: `"[A-Za-z_.:]+[.:]"\s*\.\.`.
fn prefixes(code: &str) -> Vec<&str> {
    code.match_indices('"')
        .filter_map(|(at, _)| {
            let rest = code.get(at + 1..)?;
            let key = leading(rest, |c| c.is_ascii_alphabetic() || matches!(c, '_' | '.' | ':'));
            let after = rest.get(key.len()..)?.strip_prefix('"')?;
            (key.len() > 1 && key.ends_with(['.', ':']) && after.trim_start().starts_with("..")).then_some(key)
        })
        .collect()
}

impl Rule for KeyPrefix {
    fn check(&self, text: &str) -> Vec<LineFinding> {
        let mut lines: BTreeMap<&str, Vec<usize>> = BTreeMap::new();
        for (number, code) in code_lines(text, "--") {
            for key in prefixes(code) {
                lines.entry(key).or_default().push(number);
            }
        }
        lines
            .into_iter()
            .filter(|(_, lines)| lines.len() > 1)
            .filter_map(|(key, lines)| {
                Some(LineFinding::new(
                    *lines.last()?,
                    format!("key prefix \"{key}\" built {} times in this file (a key function)", lines.len()),
                ))
            })
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_one;

    #[test]
    fn faulty_is_found() {
        assert_eq!(run_one(&KeyPrefix, "a = \"connect:\" .. x\nb = 1\nc = \"connect:\"..y\n"), [3]);
    }

    #[test]
    fn correct_is_silent() {
        assert!(
            run_one(
                &KeyPrefix,
                "a = \"connect:\" .. x\nb = \"forget:\" .. x\n-- \"connect:\" .. x\nc = \"connect:\"\n"
            )
            .is_empty()
        );
    }
}
