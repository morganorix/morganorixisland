//! `catalog`: `src/View/CATALOG.md` is what `tests/Lint/catalog.sh` writes from
//! the components of Theme/, Component/ and Widget/ (their signature and the comment ABOVE).

use crate::common::{Files, spaces_all};

const CATALOG: &str = "src/View/CATALOG.md";
const FOLDERS: [&str; 3] = ["src/View/Theme/", "src/View/Component/", "src/View/Widget/"];
const HEAD: &str = "# View catalogue (generated: tests/Lint/catalog.sh --write; do not edit)

Before writing an interface element: search here. A similar need = one more parameter on
what exists, never a copy. Layers: Theme (tokens, Type, Icons, Motion = only
place of springs and effects) → Component (generic) → Widget (specific to a screen) → Page,
Layout (they assemble, the only ones to read the scene state).";

/// The rule.
pub struct Catalog;
crate::compares_files!(Catalog);

/// `text` without a final ` *\{ *$`.
fn without_brace(text: &str) -> &str {
    let trimmed = text.trim_end_matches(' ');
    trimmed.strip_suffix('{').map_or(text, |head| head.trim_end_matches(' '))
}

/// Lines of the catalogue of one file.
fn entries(path: &str, text: &str, out: &mut Vec<String>) {
    let lines: Vec<&str> = text.lines().collect();
    if !lines.iter().any(|line| spaces_all(line).starts_with("component ")) {
        return;
    }
    out.push(String::new());
    out.push(format!("## `{path}`"));
    let first = lines.first().copied().unwrap_or_default();
    let first = first.strip_prefix("//").map_or(first, |rest| rest.trim_start_matches(' '));
    out.push(format!("_{first}_"));
    out.push(String::new());
    let mut comment = String::new();
    let mut index = 0;
    while let Some(line) = lines.get(index) {
        index += 1;
        let trimmed = spaces_all(line);
        if let Some(rest) = trimmed.strip_prefix("// ") {
            let rest = rest.trim_start_matches(' ');
            comment = if comment.is_empty() { rest.to_owned() } else { format!("{comment} {rest}") };
            continue;
        }
        if trimmed.starts_with("let ") || trimmed.is_empty() {
            continue;
        }
        if let Some(rest) = trimmed.strip_prefix("component ") {
            let mut signature = without_brace(rest.trim_start_matches(' ')).to_owned();
            while signature.ends_with(',')
                && let Some(next) = lines.get(index)
            {
                index += 1;
                signature = format!("{signature} {}", without_brace(spaces_all(next)));
            }
            let name_end = signature.find('(').unwrap_or(signature.len());
            let (name, arguments) = signature.split_at(name_end);
            let described = if comment.is_empty() { String::new() } else { format!(" — {comment}") };
            out.push(format!("- **{name}**`{arguments}`{described}"));
        }
        comment.clear();
    }
}

/// The catalogue that `tests/Lint/catalog.sh` writes.
fn generated(set: &Files<'_, '_>) -> Vec<String> {
    let mut out: Vec<String> = HEAD.lines().map(str::to_owned).collect();
    for folder in FOLDERS {
        for path in set.in_folder(folder, ".plm") {
            entries(path, set.text(path), &mut out);
        }
    }
    out
}

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let wanted = generated(set);
    let written: Vec<&str> = set.text(CATALOG).lines().collect();
    let differs =
        (0..wanted.len().max(written.len())).find(|&at| wanted.get(at).map(String::as_str) != written.get(at).copied());
    if let Some(at) = differs {
        let expected = wanted.get(at).map_or("(end of file)", String::as_str);
        let shown: String = expected.chars().take(80).collect();
        set.report(CATALOG, at + 1, format!("out of date (tests/Lint/catalog.sh --write): expected `{shown}`"));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    const WIDGET: &str = "// Widgets.\nlibrary W {\n    // A row.\n    let X = 1\n    component Row(a: number,\n        b: number) {\n    }\n}\n";

    fn catalog(entry: &str) -> String {
        format!("{HEAD}\n\n## `src/View/Widget/Row.plm`\n_Widgets._\n\n{entry}\n")
    }

    #[test]
    fn faulty_is_found() {
        let written = catalog("- **Row**`(a: number)` — A row.");
        assert_eq!(run_files(&Catalog, &[("src/View/Widget/Row.plm", WIDGET), (CATALOG, &written)]).len(), 1);
    }

    #[test]
    fn correct_is_silent() {
        let written = catalog("- **Row**`(a: number, b: number)` — A row.");
        assert!(run_files(&Catalog, &[("src/View/Widget/Row.plm", WIDGET), (CATALOG, &written)]).is_empty());
    }
}
