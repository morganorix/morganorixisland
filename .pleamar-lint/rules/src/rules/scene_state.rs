//! `scene-state`: Component/, Widget/ and Theme/ read no state of the scene (the
//! facts, texts, events, models and services of `menu.plm`, and `view go open slots notes bat`).
//! The default of an event parameter (`: event = x`) may name an event of menu.plm marked
//! `// default of`.

use crate::common::{code_lines, is_word, leading, plm, spaces_all};
use pleamar_lint::project::{LineFinding, Rule, Source, numbered_lines};
use std::collections::BTreeSet;

const MENU: &str = "menu.plm";
const BUILT_IN: [&str; 6] = ["view", "go", "open", "slots", "notes", "bat"];

/// The rule.
pub struct SceneState;
crate::without_options!(SceneState);

/// State names of the scene, and its inert events.
fn scene(menu: &str) -> (BTreeSet<String>, BTreeSet<String>) {
    let mut state: BTreeSet<String> = BUILT_IN.iter().map(|name| (*name).to_owned()).collect();
    for (_, line) in code_lines(menu, "//") {
        let line = spaces_all(line);
        let rest = ["fact ", "text ", "event ", "model "]
            .iter()
            .find_map(|keyword| line.strip_prefix(keyword))
            .or_else(|| {
                let rest = line.strip_prefix("service ")?;
                let kind = leading(rest, |c| c.is_ascii_lowercase());
                rest.get(kind.len()..)?.strip_prefix(" as ").filter(|_| !kind.is_empty())
            });
        let name =
            rest.map(|rest| leading(rest, |c| c.is_ascii_alphabetic() || c == '_' || c == '.')).unwrap_or_default();
        if let Some(name) = name.split('.').next().filter(|name| !name.is_empty()) {
            state.insert(name.to_owned());
        }
    }
    let inert = numbered_lines(menu)
        .filter_map(|(_, line)| {
            let rest = spaces_all(line).strip_prefix("event ")?;
            let name = leading(rest, |c| c.is_ascii_alphabetic() || c == '_');
            let after = rest.get(name.len()..)?;
            (after.starts_with(char::is_whitespace) && after.trim_start().starts_with("// default of"))
                .then(|| name.to_owned())
        })
        .collect();
    (state, inert)
}

/// The line with the words of its quoted texts blanked out, except those inside `{…}` (they read the scene).
fn without_text(line: &str) -> String {
    let mut quoted = false;
    let mut braced = false;
    line.chars()
        .map(|character| match character {
            '"' => {
                quoted = !quoted;
                braced = false;
                character
            }
            '{' if quoted => {
                braced = true;
                character
            }
            '}' if quoted => {
                braced = false;
                character
            }
            _ if quoted && !braced => ' ',
            _ => character,
        })
        .collect()
}

impl Rule for SceneState {
    fn needs_references(&self) -> bool {
        true
    }

    fn check(&self, _: &str) -> Vec<LineFinding> {
        Vec::new()
    }

    fn check_with(&self, text: &str, references: &[Source<'_>]) -> Vec<LineFinding> {
        let menu = references.iter().find(|source| source.path == MENU).map_or("", |source| source.text);
        let (state, inert) = scene(menu);
        let mut found = Vec::new();
        for (number, raw) in numbered_lines(text) {
            let masked = without_text(plm(raw));
            let code = masked.as_str();
            let mut start = None;
            for (at, character) in code.char_indices().chain([(code.len(), ' ')]) {
                match (is_word(character), start) {
                    (true, None) => start = Some(at),
                    (false, Some(from)) => {
                        start = None;
                        let word = code.get(from..at).unwrap_or_default();
                        let before = code.get(..from).unwrap_or_default();
                        let read = state.contains(word)
                            && !before.ends_with('.')
                            && character != ':'
                            && !(inert.contains(word) && before.ends_with(": event = "));
                        if read {
                            found.push(LineFinding::new(
                                number,
                                format!("`{word}` is a state of the scene (pass it as a parameter)"),
                            ));
                            break;
                        }
                    }
                    _ => {}
                }
            }
        }
        found
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const MENU_TEXT: &str =
        "    fact isDoNotDisturb = false\n    event sliderRelease   // default of Slider\n    event navigateBack ->\n";

    fn lines(text: &str) -> Vec<usize> {
        let menu = [Source { path: MENU, text: MENU_TEXT }];
        SceneState.check_with(text, &menu).into_iter().map(|finding| finding.line).collect()
    }

    #[test]
    fn faulty_is_found() {
        assert_eq!(lines("a { show: head and isDoNotDisturb }\nb(done: event = navigateBack)\nc { show: view == x }\n"), [1, 2, 3]);
    }

    #[test]
    fn words_of_a_quoted_text_are_not_read() {
        assert!(lines("Txt(\"isDoNotDisturb is on\")\n").is_empty());
        assert_eq!(lines("Txt(\"is {isDoNotDisturb}\")\n"), [1]);
    }

    #[test]
    fn correct_is_silent() {
        assert!(lines("b(done: event = sliderRelease)\nc { isDoNotDisturb: 1; x: p.dnd }  // isDoNotDisturb\n").is_empty());
    }
}
