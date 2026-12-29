//! `bin-events`: an event or a fact that a script of `bin/` sends (`"emit name …"`, `"fact name …"`) is
//! declared in menu.plm. A built name is not checked.

use crate::common::{Files, code_lines, is_word, leading, spaces};
use std::collections::BTreeSet;

const MENU: &str = "menu.plm";

/// The rule.
pub struct BinEvents;
crate::compares_files!(BinEvents);

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let declared: BTreeSet<(&str, &str)> = code_lines(set.text(MENU), "//")
        .filter_map(|(_, line)| {
            let (kind, rest) = spaces(line).split_once(' ')?;
            Some((kind, leading(spaces(rest), is_word)))
        })
        .collect();
    for path in set.paths().into_iter().filter(|path| *path != MENU) {
        for (number, line) in code_lines(set.text(path), "#") {
            for (head, kind) in [("\"emit ", "event"), ("\"fact ", "fact")] {
                for (at, _) in line.match_indices(head) {
                    let name = leading(line.get(at + head.len()..).unwrap_or_default(), is_word);
                    if !name.is_empty() && !declared.contains(&(kind, name)) {
                        set.report(path, number, format!("{kind} {name} sent, absent from menu.plm"));
                    }
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    fn run(script: &str) -> Vec<String> {
        run_files(&BinEvents, &[(MENU, "    event peek ->\n    fact open = false\n"), ("bin/key", script)])
    }

    #[test]
    fn faulty_is_found() {
        assert_eq!(
            run("say \"emit peak 1\"\nsay \"fact opened true\"\n"),
            ["bin/key:1: event peak sent, absent from menu.plm", "bin/key:2: fact opened sent, absent from menu.plm"]
        );
    }

    #[test]
    fn correct_is_silent() {
        assert!(run("say \"emit peek $N\"\nsay \"fact open true\"\n# \"emit no\"\nsay f\"fact {name} 1\"\n").is_empty());
    }
}
