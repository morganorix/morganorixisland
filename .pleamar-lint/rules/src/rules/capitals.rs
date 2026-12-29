//! `capitals`: the texts shown by the roles Heading and Label are written in
//! capitals at the source: first text of `Page(`, `Button(`, `Heading(`, `Label(`, texts of
//! `ScanSection(` after its title, `act = … tr("…")` and `head = message("…")` in the logic. A key in
//! capitals is translated in capitals.

use crate::common::{Files, code_lines, is_word, plm, strings};
use pleamar_lint::project::numbered_lines;

const TRANSLATIONS: &str = "translations/fr.plm";
const ROLES: [&str; 4] = ["Page(\"", "Button(\"", "Heading(\"", "Label(\""];

/// The rule.
pub struct Capitals;
crate::compares_files!(Capitals);

/// Whether `text` holds a lower-case letter.
fn has_lower(text: &str) -> bool {
    text.chars().any(char::is_lowercase)
}

/// What follows each `word` of `line` that no word character precedes.
fn after<'a>(line: &'a str, word: &str) -> Vec<&'a str> {
    line.match_indices(word)
        .filter(|(at, _)| !line.get(..*at).and_then(|head| head.chars().next_back()).is_some_and(is_word))
        .filter_map(|(at, _)| line.get(at + word.len()..))
        .collect()
}

/// Texts of a line of the scene that must be in capitals.
fn scene_texts(line: &str) -> Vec<&str> {
    let mut texts: Vec<&str> = ROLES
        .iter()
        .flat_map(|role| after(line, role))
        .filter_map(|rest| rest.split_once('"').map(|(text, _)| text))
        .collect();
    if !after(line, "ScanSection(").is_empty() {
        texts.extend(strings(plm(line)).into_iter().skip(1));
    }
    texts
}

/// Texts of a line of the logic that must be in capitals.
fn logic_texts(code: &str) -> Vec<&str> {
    let value = |word: &str| -> Vec<&str> {
        after(code, word).into_iter().filter_map(|rest| rest.trim_start().strip_prefix('=')).collect()
    };
    let buttons = value("act").into_iter().flat_map(|rest| rest.split("tr(\"").skip(1));
    let titles = value("head").into_iter().filter_map(|rest| rest.trim_start().strip_prefix("message(\""));
    buttons.chain(titles).filter_map(|rest| rest.split('"').next()).collect()
}

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    for path in set.paths() {
        let text = set.text(path);
        if path == TRANSLATIONS {
            for (number, line) in numbered_lines(text) {
                let pair = line
                    .trim()
                    .strip_prefix('"')
                    .and_then(|rest| rest.strip_suffix('"'))
                    .and_then(|rest| rest.rsplit_once("\" = \""));
                if let Some((key, value)) = pair
                    && !has_lower(key)
                    && has_lower(value)
                {
                    set.report(path, number, format!("\"{key}\" is in capitals, not its translation \"{value}\""));
                }
            }
            continue;
        }
        let lines: Vec<(usize, Vec<&str>)> = if path.ends_with(".plm") {
            numbered_lines(text).map(|(number, line)| (number, scene_texts(line))).collect()
        } else {
            code_lines(text, "--").map(|(number, line)| (number, logic_texts(line))).collect()
        };
        for (number, texts) in lines {
            for text in texts.into_iter().filter(|text| has_lower(text)) {
                set.report(path, number, format!("\"{text}\" must be written in capitals"));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    fn run(page: &str, logic: &str, translation: &str) -> Vec<String> {
        run_files(
            &Capitals,
            &[("src/View/Page/A.plm", page), ("src/Controller/A.luau", logic), (TRANSLATIONS, translation)],
        )
    }

    #[test]
    fn faulty_is_found() {
        let found = run(
            "Page(\"Été\", navigateBack)\nScanSection(\"Nearby\", a, \"Searching…\")\n",
            "r.act = if x then tr(\"Connect\")\nhead = message(\"Network\")\n",
            "    \"SETTINGS\" = \"Paramètres\"\n",
        );
        assert_eq!(found.len(), 5, "{found:?}");
    }

    #[test]
    fn correct_is_silent() {
        let found = run(
            "Page(\"ÉTÉ\", navigateBack)\nScanSection(\"Nearby\", a, \"SEARCHING…\")   // \"x\"\nMyPage(\"x\")\n",
            "r.act = tr(\"CONNECT\")\nr.name = tr(\"Known\")\nhead = message(\"NETWORK\")\n",
            "    \"SETTINGS\" = \"PARAMÈTRES\"\n    \"Known\" = \"Connu\"\n",
        );
        assert!(found.is_empty(), "{found:?}");
    }
}
