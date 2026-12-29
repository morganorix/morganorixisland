//! `link-fields`: the models of links of menu.plm (`…_saved`, `…_near`, `vpns`) only
//! include `src/Model/Link.plm`, whose fields and defaults are those of `Links.FIELDS` (`DEFAULTS`).

use crate::common::{Files, code_lines, digits, lower_name, spaces, spaces_all};
use std::collections::BTreeMap;

const MENU: &str = "menu.plm";
const SCHEMA: &str = "src/Model/Link.plm";
const LINKS: &str = "src/Core/Support/Links.luau";

/// The rule.
pub struct LinkFields;
crate::compares_files!(LinkFields);

/// Fields: their line and their default.
type Fields = BTreeMap<String, (usize, String)>;

/// Fields of the schema (`name: text|number|bool`, then `= default`).
fn schema_fields(text: &str) -> Fields {
    code_lines(text, "//")
        .filter_map(|(number, line)| {
            let line = spaces_all(line);
            let name = lower_name(line);
            let rest = spaces(line.get(name.len()..)?.strip_prefix(':')?);
            let (kind, default) = [("text", "\"\""), ("number", "0"), ("bool", "false")]
                .into_iter()
                .find(|(kind, _)| rest.starts_with(kind))?;
            let given =
                spaces(rest.get(kind.len()..)?).strip_prefix('=').and_then(|value| value.split_whitespace().next());
            (!name.is_empty()).then(|| (name.to_owned(), (number, given.unwrap_or(default).to_owned())))
        })
        .collect()
}

/// Fields of `local DEFAULTS = …({` up to `})`.
fn logic_fields(text: &str) -> Fields {
    code_lines(text, "--")
        .skip_while(|(_, line)| !line.starts_with("local DEFAULTS = "))
        .skip(1)
        .take_while(|(_, line)| !line.starts_with("})"))
        .flat_map(|(number, line)| line.split(',').map(move |field| (number, field)))
        .filter_map(|(number, field)| {
            let (name, value) = field.split_once('=')?;
            Some((name.trim().to_owned(), (number, value.trim().to_owned())))
        })
        .collect()
}

/// Whether `line` is `model name max N { include "…Link.plm" }`.
fn includes_schema(line: &str, name: &str) -> bool {
    line.trim().strip_prefix(&format!("model {name} max ")).is_some_and(|rest| {
        !digits(rest).is_empty()
            && rest.trim_start_matches(|c: char| c.is_ascii_digit()) == format!(" {{ include \"{SCHEMA}\" }}")
    })
}

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    for (number, line) in code_lines(set.text(MENU), "//") {
        let name = spaces_all(line).strip_prefix("model ").map(lower_name).unwrap_or_default();
        let of_links = name.ends_with("_saved") || name.ends_with("_near") || name == "vpns";
        if of_links && !includes_schema(line, name) {
            set.report(MENU, number, format!("model {name} must be `{{ include \"{SCHEMA}\" }}`"));
        }
    }
    let schema = schema_fields(set.text(SCHEMA));
    let logic = logic_fields(set.text(LINKS));
    if logic.is_empty() {
        set.report(LINKS, 1, "DEFAULTS not found");
    }
    for (name, (line, value)) in &schema {
        match logic.get(name) {
            Some((_, other)) if other == value => {}
            Some((_, other)) => {
                set.report(SCHEMA, *line, format!("field {name} is {value}, but {other} in Links.FIELDS"))
            }
            None => set.report(SCHEMA, *line, format!("field {name} absent from Links.FIELDS")),
        }
    }
    for (name, (line, _)) in logic.iter().filter(|(name, _)| !schema.contains_key(*name)) {
        set.report(LINKS, *line, format!("field {name} absent from {SCHEMA}"));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    const MENU_TEXT: &str =
        "    model vpns max 4 { include \"src/Model/Link.plm\" }\n    model notes max 9 { key: text }\n";
    const SCHEMA_TEXT: &str = "part LinkFields {\n    key: text\n    state: number = -1   // x\n    on: bool\n}\n";
    const LINKS_TEXT: &str = "local DEFAULTS = table.freeze({\n    key = \"\", state = -1,\n    on = false,\n})\n";

    #[test]
    fn faulty_is_found() {
        let menu = MENU_TEXT.replace("{ include \"src/Model/Link.plm\" }", "{ key: text }");
        assert_eq!(
            run_files(&LinkFields, &[(MENU, &menu), (SCHEMA, SCHEMA_TEXT), (LINKS, LINKS_TEXT)]),
            ["menu.plm:1: model vpns must be `{ include \"src/Model/Link.plm\" }`"]
        );
        let schema = SCHEMA_TEXT.replace("-1", "0").replace("    on: bool\n", "");
        assert_eq!(
            run_files(&LinkFields, &[(MENU, MENU_TEXT), (SCHEMA, &schema), (LINKS, LINKS_TEXT)]),
            [
                "src/Model/Link.plm:3: field state is 0, but -1 in Links.FIELDS",
                "src/Core/Support/Links.luau:3: field on absent from src/Model/Link.plm"
            ]
        );
    }

    #[test]
    fn correct_is_silent() {
        assert!(run_files(&LinkFields, &[(MENU, MENU_TEXT), (SCHEMA, SCHEMA_TEXT), (LINKS, LINKS_TEXT)]).is_empty());
    }
}
