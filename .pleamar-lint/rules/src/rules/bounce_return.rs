//! `bounce-return`: what closes goes on `~settle`. A prop on a bouncy spring
//! (`gum`, `jelly`, `pop`, `release`, `feel`) has its `Back ~settle` double when it is followed,
//! is never posed to 0, and no opacity reads it; `settle` itself is damped (c² ≥ 4k). A faulty prop
//! gives one finding, on the line of its `prop`; a wanted bounce is excepted by `pleamar-lint` itself
//! (`// pleamar-lint: allow bounce-return -- <reason>` on that line).

use crate::common::{is_word, leading, plm};
use pleamar_lint::project::{LineFinding, Rule, numbered_lines};
use std::collections::{BTreeMap, BTreeSet};

const BOUNCY: [&str; 5] = ["gum", "jelly", "pop", "release", "feel"];

/// The rule.
pub struct BounceReturn;
crate::without_options!(BounceReturn);

/// Name declared by `prop name = …` (`^ *prop [A-Za-z_]+ = `), with the rest after `=`.
fn declared<'a>(code: &'a str, keyword: &str) -> Option<(&'a str, &'a str)> {
    let rest = code.trim_start_matches(' ').strip_prefix(keyword)?;
    let name = leading(rest, |c| c.is_ascii_alphabetic() || c == '_');
    let after = rest.get(name.len()..)?;
    (!name.is_empty()).then_some((name, after))
}

/// Names posed to 0 on a line: `[A-Za-z_]+: 0( after [0-9]+ms)?( *[;}]| *$)`.
fn poses(code: &str) -> Vec<&str> {
    code.match_indices(": 0")
        .filter_map(|(at, found)| {
            let mut rest = code.get(at + found.len()..)?;
            if let Some(after) = rest.strip_prefix(" after ") {
                let number = crate::common::digits(after);
                if let Some(tail) =
                    after.get(number.len()..).and_then(|t| t.strip_prefix("ms")).filter(|_| !number.is_empty())
                {
                    rest = tail;
                }
            }
            let rest = rest.trim_start_matches(' ');
            if !(rest.is_empty() || rest.starts_with(';') || rest.starts_with('}')) {
                return None;
            }
            let head = code.get(..at)?;
            let start = head.char_indices().rev().take_while(|(_, c)| c.is_ascii_alphabetic() || *c == '_').last()?.0;
            head.get(start..)
        })
        .collect()
}

/// Whether `rest` (after a `~`) is the spring `name` (`\\>` after it).
fn starts_spring(rest: &str, name: &str) -> bool {
    rest.strip_prefix(name).is_some_and(|tail| !tail.chars().next().is_some_and(is_word))
}

/// Whether `text` names `name` (`(^|[^A-Za-z0-9_.])name([^A-Za-z0-9_]|$)`).
fn names(text: &str, name: &str) -> bool {
    text.match_indices(name).any(|(at, _)| {
        let before = text.get(..at).and_then(|head| head.chars().next_back());
        let after = text.get(at + name.len()..).and_then(|tail| tail.chars().next());
        !before.is_some_and(|c| is_word(c) || c == '.') && !after.is_some_and(is_word)
    })
}

impl Rule for BounceReturn {
    fn check(&self, text: &str) -> Vec<LineFinding> {
        let mut found = Vec::new();
        let mut scope = String::new();
        let mut bouncy: BTreeMap<(String, String), usize> = BTreeMap::new();
        let mut backs: BTreeSet<(String, String)> = BTreeSet::new();
        let mut follows: BTreeMap<(String, String), usize> = BTreeMap::new();
        let mut opacities: Vec<(String, usize, String)> = Vec::new();
        let mut posed: BTreeMap<(String, String), Vec<usize>> = BTreeMap::new();
        for (number, raw) in numbered_lines(text) {
            if let Some(rest) = raw.trim_start_matches(' ').strip_prefix("component ") {
                scope = rest.split_whitespace().next().unwrap_or_default().to_owned();
            }
            let code = plm(raw);
            if let Some((stiffness, damping)) =
                code.trim_start_matches(' ').strip_prefix("spring settle = ").and_then(|r| r.split_once(','))
            {
                let damping = leading(damping.trim_start(), |c| c.is_ascii_digit() || c == '.');
                if let (Ok(k), Ok(c)) = (stiffness.parse::<f64>(), damping.parse::<f64>())
                    && c * c < 4.0 * k
                {
                    found.push(LineFinding::new(number, "settle bounces (c² < 4k)"));
                }
            }
            if let Some((name, rest)) = declared(code, "prop ")
                && let Some(value) = rest.strip_prefix(" = ")
            {
                let spring = value.split_once('~').map(|(_, s)| s);
                if spring.is_some_and(|s| BOUNCY.iter().any(|b| starts_spring(s, b))) {
                    bouncy.insert((scope.clone(), name.to_owned()), number);
                }
                if let Some(base) = name.strip_suffix("Back")
                    && spring.is_some_and(|s| starts_spring(s, "settle"))
                {
                    backs.insert((scope.clone(), base.to_owned()));
                }
            }
            if let Some((name, rest)) = declared(code, "follow ")
                && rest.starts_with(" =")
            {
                follows.insert((scope.clone(), name.to_owned()), number);
            }
            if let Some(at) = code.find("opacity: ") {
                let value = code.get(at + 9..).unwrap_or_default();
                let value = value.split([';', '}']).next().unwrap_or_default();
                opacities.push((scope.clone(), number, value.to_owned()));
            }
            for name in poses(code) {
                posed.entry((scope.clone(), name.to_owned())).or_default().push(number);
            }
        }
        for (key, prop_line) in &bouncy {
            let mut missing = Vec::new();
            if let Some(line) = follows.get(key)
                && !backs.contains(key)
            {
                missing.push(format!("{}Back ~settle missing (follow line {line})", key.1));
            }
            for line in posed.get(key).into_iter().flatten() {
                missing.push(format!("posed to 0 on line {line} (~settle)"));
            }
            for (scope, line, value) in &opacities {
                if *scope == key.0 && names(value, &key.1) {
                    missing.push(format!("opacity on line {line} must read {}Back", key.1));
                }
            }
            if !missing.is_empty() {
                found.push(LineFinding::new(*prop_line, format!("{} on a bouncy spring: {}", key.1, missing.join("; "))));
            }
        }
        found
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_one;

    fn lines(text: &str) -> Vec<usize> {
        run_one(&BounceReturn, text)
    }

    const HEAD: &str = "spring settle = 300, 35\ncomponent A() {\n  prop t = 0 ~gum\n";

    #[test]
    fn settle_that_bounces_is_found_on_its_line() {
        assert_eq!(lines("spring settle = 300, 20\n"), [1]);
    }

    #[test]
    fn follow_without_back_is_found_on_the_prop() {
        assert_eq!(lines(&format!("{HEAD}  follow t = x\n}}\n")), [3]);
    }

    #[test]
    fn pose_to_zero_is_found_on_the_prop() {
        assert_eq!(lines(&format!("{HEAD}  on y {{ t: 0 }}\n}}\n")), [3]);
    }

    #[test]
    fn opacity_is_found_on_the_prop() {
        assert_eq!(lines(&format!("{HEAD}  r {{ opacity: t }}\n}}\n")), [3]);
    }

    #[test]
    fn several_faults_give_one_finding() {
        let text = format!("{HEAD}  follow t = x\n  on y {{ t: 0 }}\n  r {{ opacity: t }}\n}}\n");
        assert_eq!(lines(&text), [3]);
    }

    #[test]
    fn exception_marker_is_not_read_by_the_rule() {
        let text = "prop p = 0 ~gum  // pleamar-lint: allow bounce-return -- hover\non z { p: 0 }\n";
        assert_eq!(lines(text), [1]);
    }

    #[test]
    fn correct_is_silent() {
        let text = "spring settle = 300, 35\ncomponent A() {\n  prop t = 0 ~gum\n  prop tBack = 0 ~settle\n  follow t = x\n  on y { t: 0 ~settle }\n  r { opacity: tBack }\n}\n";
        assert!(lines(text).is_empty());
    }
}
