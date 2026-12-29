//! `text-roles`: outside `src/View/Theme/Type.plm`, no `text … {` and no `family:`
//! (but inside an `input`): texts go through the roles of Type.plm.

use crate::common::{blank_strings, leading, plm, spaces};
use pleamar_lint::project::{LineFinding, Rule, numbered_lines};

/// The rule.
pub struct TextRoles;
crate::without_options!(TextRoles);

/// Whether `code` opens an input: `(^|[^a-z_])input [A-Za-z0-9_]+ *\{`.
fn opens_input(code: &str) -> bool {
    code.match_indices("input ").any(|(at, found)| {
        let glued = code
            .get(..at)
            .and_then(|head| head.chars().next_back())
            .is_some_and(|c| c.is_ascii_alphanumeric() || c == '_');
        let rest = code.get(at + found.len()..).unwrap_or_default();
        let name = leading(rest, |c| c.is_ascii_alphanumeric() || c == '_');
        !glued
            && !name.is_empty()
            && rest.get(name.len()..).is_some_and(|after| after.trim_start_matches(' ').starts_with('{'))
    })
}

impl Rule for TextRoles {
    fn check(&self, text: &str) -> Vec<LineFinding> {
        let mut input = false;
        let mut found = Vec::new();
        for (number, raw) in numbered_lines(text) {
            let blanked = blank_strings(raw);
            let code = plm(&blanked);
            if opens_input(code) {
                input = true;
            }
            let text_block = spaces(code)
                .strip_prefix("text ")
                .is_some_and(|rest| rest.find(['=', '{']).is_some_and(|at| rest.as_bytes().get(at) == Some(&b'{')));
            if text_block || (code.contains("family:") && !input) {
                found.push(LineFinding::new(
                    number,
                    "text outside the roles of src/View/Theme/Type.plm (text … { or family:)",
                ));
            }
            if input && code.contains('}') {
                input = false;
            }
        }
        found
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_one;

    #[test]
    fn faulty_is_found() {
        assert_eq!(run_one(&TextRoles, "a\n  text \"x\" { size: fontSizeMedium }\n  b { family: Theme.font }\n"), [2, 3]);
    }

    #[test]
    fn correct_is_silent() {
        assert!(run_one(&TextRoles, "  Body(\"x\")\n  input pw {\n family: Theme.font }\n  text = \"{\"\n").is_empty());
    }
}
