//! `caps-declared`: every model (or list) with a maximum in menu.plm is in
//! [`CAPS`] (with its copy in Luau) or in [`EXCLUDED`] (with the reason why it has none).

use crate::common::{code_lines, digits, leading};
use crate::rules::caps::CAPS;
use pleamar_lint::project::{LineFinding, Rule};

/// Models without a copy in Luau, and why.
const EXCLUDED: [(&str, &str); 15] = [
    ("captureEditHandles", "the 4 corners of the chosen frame: fixed, no equal constant"),
    (
        "langs",
        "capacity of the list; the logic publishes one row per language (CODES of Language.luau), no equal constant",
    ),
    ("appFolders", "7 fixed folders, counted by FOLDERS of AppIndex, no equal constant"),
    ("appMoveTo", "the 7 fixed folders of AppIndex (FOLDERS), no equal constant"),
    ("defs", "one row per use of a default application: the count comes from the list of uses"),
    ("deviceInfo", "a single card (page of a device)"),
    ("notes", "kept notifications: a maximum of the scene only, the logic does not cut"),
    ("routeOuts", "outputs of the sound routing: as many as devices, no maximum in Luau"),
    ("routeMicrophones", "microphones of the sound routing: as many as devices, no maximum in Luau"),
    ("routeKids", "applications of a node of the sound routing: no maximum in Luau"),
    ("settingsRows", "rows of a Settings menu: the largest menu of SettingsTree, no equal constant"),
    ("settingsNextRows", "the same, second page of the Settings"),
    ("screensResList", "resolutions of the chosen screen: as many as it announces, no constant in Luau"),
    ("screensRateList", "rates of the chosen resolution: as many as the screen announces, no constant in Luau"),
    ("bluetoothAudio", "one row per saved audio device (Links.MAX upstream), no constant of its own"),
];

/// The rule.
pub struct CapsDeclared;
crate::without_options!(CapsDeclared);

/// Names of `(model|list) name max N` in a line.
fn capped(code: &str) -> Vec<&str> {
    ["model ", "list "]
        .iter()
        .flat_map(|kind| code.split(kind).skip(1))
        .filter_map(|rest| {
            let name = leading(rest, |c| c.is_ascii_alphanumeric() || c == '_');
            let maximum = rest.get(name.len()..)?.strip_prefix(" max ")?;
            (!name.is_empty() && !digits(maximum).is_empty()).then_some(name)
        })
        .collect()
}

impl Rule for CapsDeclared {
    fn check(&self, text: &str) -> Vec<LineFinding> {
        let known =
            |name: &str| CAPS.iter().any(|cap| cap.0 == name) || EXCLUDED.iter().any(|(model, _)| *model == name);
        code_lines(text, "//")
            .flat_map(|(number, line)| capped(line).into_iter().map(move |name| (number, name)))
            .filter(|(_, name)| !known(name))
            .map(|(number, name)| {
                LineFinding::new(
                    number,
                    format!("{name} has a maximum, but is neither in CAPS nor in EXCLUDED (.pleamar-lint/rules/)"),
                )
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
        assert_eq!(
            run_one(&CapsDeclared, "model hits max 6 { }\nmodel forgotten max 3 { list other max 2 { } }\n"),
            [2, 2]
        );
    }

    #[test]
    fn correct_is_silent() {
        assert!(
            run_one(
                &CapsDeclared,
                "model hits max 6 { }\nmodel notes max 9 { }\n// model forgotten max 3\nmodel free { }\n"
            )
            .is_empty()
        );
    }
}
