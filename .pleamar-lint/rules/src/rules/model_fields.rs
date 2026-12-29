//! `model-fields`: each field of a `model` (or nested `list`) of a `.plm` is named by the logic, as a
//! whole word of a `.luau` outside comments. It finds a field renamed in the scene only. The reverse (a key
//! written by the logic, absent from the model) is not checked: rows are built by many functions and their
//! tables cannot be told apart from the other ones without false alarms.

use crate::common::{Files, code, code_lines, is_word, leading, spaces};
use std::collections::BTreeSet;

/// The rule.
pub struct ModelFields;
crate::compares_files!(ModelFields);

/// Fields `name: kind` of the line of a model, from the braces open on the previous lines.
fn fields<'a>(line: &'a str, depth: &mut usize) -> Vec<&'a str> {
    let mut found = Vec::new();
    let start = spaces(line);
    if *depth == 0 && !(start.starts_with("model ") || start.starts_with("list ")) {
        return found;
    }
    let mut quoted = false;
    for (at, character) in line.char_indices() {
        match character {
            '"' => quoted = !quoted,
            '{' if !quoted => *depth += 1,
            '}' if !quoted => *depth = depth.saturating_sub(1),
            ':' if !quoted && *depth > 0 => {
                let head = line.get(..at).unwrap_or_default().trim_end();
                let begin = head.rfind(|c: char| !is_word(c)).map_or(0, |i| i + 1);
                found.extend(head.get(begin..).filter(|name| !name.is_empty()));
            }
            _ => {}
        }
    }
    found
}

/// Words of the logic.
fn words(text: &str) -> impl Iterator<Item = &str> {
    text.split(|c: char| !is_word(c)).filter(|word| !word.is_empty())
}

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let logic: BTreeSet<String> = set
        .paths()
        .into_iter()
        .filter(|path| path.ends_with(".luau"))
        .flat_map(|path| words(&code(set.text(path), "--")).map(str::to_owned).collect::<Vec<_>>())
        .collect();
    for path in set.paths().into_iter().filter(|path| path.ends_with(".plm")) {
        let mut depth = 0;
        for (number, line) in code_lines(set.text(path), "//") {
            for name in fields(line, &mut depth) {
                if !logic.contains(leading(name, is_word)) {
                    set.report(path, number, format!("field {name} of a model, never named by the logic"));
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    const SCENE: &str = "    model rows max 3 { name: text; isMuted: bool = false\n        list options max 2 { on: bool } }\n    text other: x\n";

    fn run(logic: &str) -> Vec<String> {
        run_files(&ModelFields, &[("menu.plm", SCENE), ("src/Controller/A.luau", logic)])
    }

    #[test]
    fn faulty_is_found() {
        assert_eq!(
            run("t = { name = 1, muted = true, options = { on = 1 } } -- isMuted\n"),
            ["menu.plm:1: field isMuted of a model, never named by the logic"]
        );
    }

    #[test]
    fn correct_is_silent() {
        assert!(run("t = { name = 1, isMuted = true, options = { on = 1 } }\n").is_empty());
    }
}
