//! `page-file`: one page per file of `src/View/Page/`, on the skeleton
//! (`part Page…`, `page <name>`, `column pg_<name> { at: PAGE_X, PAGE_Y`, `Page(`), without state or
//! rule, and its way back in `menu.plm`. Two pages that take turns in one file: the fault is on the line of
//! the first page, where `pleamar-lint` reads the exception `// pleamar-lint: allow page-file -- <reason>`.

use crate::common::{Files, code, code_lines, leading, luau, page_names, spaces_all};

const PAGES: &str = "src/View/Page/";
const MENU: &str = "menu.plm";
const TREE: &str = "src/Model/SettingsTree.luau";

/// The rule.
pub struct PageFile;
crate::compares_files!(PageFile);

/// `NightSky` → `night_sky` (name of the column `pg_…`).
pub fn snake(name: &str) -> String {
    let mut out = String::new();
    let mut previous = ' ';
    for character in name.chars() {
        if previous.is_ascii_lowercase() && character.is_ascii_uppercase() {
            out.push('_');
        }
        out.push(character.to_ascii_lowercase());
        previous = character;
    }
    out
}

/// `NightSky` → `nightSky` (name of the page).
pub fn camel(name: &str) -> String {
    let mut letters = name.chars();
    letters.next().map(|first| first.to_ascii_lowercase().to_string() + letters.as_str()).unwrap_or_default()
}

/// `nightSky` → `NightSky`.
fn capital(name: &str) -> String {
    let mut letters = name.chars();
    letters.next().map(|first| first.to_ascii_uppercase().to_string() + letters.as_str()).unwrap_or_default()
}

/// Values of `key = "x"` (`[A-Za-z0-9_]+`) in the code of a `.luau` text.
pub fn quoted_values<'a>(text: &'a str, key: &str) -> Vec<&'a str> {
    let wanted = format!("{key} = \"");
    let wanted = wanted.as_str();
    let mut values: Vec<&str> = text
        .lines()
        .map(luau)
        .flat_map(|line| {
            line.match_indices(wanted).map(move |(at, _)| line.get(at + wanted.len()..).unwrap_or_default())
        })
        .filter_map(|rest| {
            let value = leading(rest, |c| c.is_ascii_alphanumeric() || c == '_');
            (!value.is_empty() && rest.get(value.len()..)?.starts_with('"')).then_some(value)
        })
        .collect();
    values.sort_unstable();
    values.dedup();
    values
}

/// Whether a line of `menu` has `on navigateBack while <condition>` followed by `{` and `then`.
fn back_rule(menu: &str, condition: &str, extra: impl Fn(&str) -> &str, then: impl Fn(&str) -> bool) -> bool {
    let head = format!("on navigateBack while {condition}");
    menu.lines().any(|line| {
        line.match_indices(head.as_str()).any(|(at, _)| {
            let rest = extra(line.get(at + head.len()..).unwrap_or_default());
            let after = rest.trim_start_matches(' ');
            after.len() < rest.len() && after.strip_prefix('{').is_some_and(&then)
        })
    })
}

/// `( and not isBatDirect)*` and `( and not isNotifDirect)*` skipped.
fn skip_directs(mut rest: &str) -> &str {
    while let Some(next) =
        rest.strip_prefix(" and not isBatDirect").or_else(|| rest.strip_prefix(" and not isNotifDirect"))
    {
        rest = next;
    }
    rest
}

/// `( and not [A-Za-z0-9_]+Direct)?` skipped.
fn skip_one_direct(rest: &str) -> &str {
    rest.strip_prefix(" and not ")
        .and_then(|tail| {
            let name = leading(tail, |c| c.is_ascii_alphanumeric() || c == '_');
            name.ends_with("Direct").then(|| tail.get(name.len()..)).flatten()
        })
        .unwrap_or(rest)
}

/// Place (file, line) of each `page` of a file and of its `…Body.plm`, in that order.
fn page_places(path: &str, text: &str, body_path: &str, body_text: &str) -> Vec<(String, usize)> {
    let places = |file: &str, text: &str| -> Vec<(String, usize)> {
        code_lines(text, "//")
            .filter(|(_, line)| !page_names(line).is_empty())
            .map(|(number, _)| (file.to_owned(), number))
            .collect()
    };
    let mut all = places(path, text);
    all.extend(places(body_path, body_text));
    all
}

/// Faults of the page file `path`.
fn faults(set: &Files<'_, '_>, path: &str, tree_views: &[&str]) -> Vec<(String, usize, String)> {
    let text = set.text(path);
    let base = path.strip_prefix(PAGES).and_then(|file| file.strip_suffix(".plm")).unwrap_or_default();
    let snake_name = snake(base);
    let name = camel(base);
    let body_path = format!("{PAGES}{base}Body.plm");
    let body_text = set.text(&body_path);
    let height = format!("on change pg_{snake_name}.height {{ page{}Height = pg_{snake_name}.height }}", capital(&name));
    let mut all = code(text, "//");
    let mut out = Vec::new();
    if !all.lines().any(|line| {
        line.strip_prefix("part Page").is_some_and(|rest| rest.starts_with(|c: char| c.is_ascii_uppercase()))
    }) {
        out.push((path.to_owned(), 1, "must be `part Page…`".to_owned()));
    }
    for line in code(body_text, "//").lines().filter(|line| line.trim() != height) {
        all.push('\n');
        all.push_str(line);
    }
    let pages = page_places(path, text, &body_path, body_text);
    let relayed = pages.len() == 2;
    if pages.len() < 3 && pages.len() != 1 {
        let first = text.lines().position(|line| spaces_all(line).starts_with("page ")).map_or(1, |at| at + 1);
        let mut note = "one page per file (two that take turns: `// pleamar-lint: allow page-file -- …`)".to_owned();
        if let Some((second_path, second_line)) = pages.get(1) {
            note.push_str(&format!("; second page at {second_path}:{second_line}"));
        }
        out.push((path.to_owned(), first, note));
    } else if pages.len() > 2 {
        // Three or more: on the line of the third page, which the exception of the first one does not cover.
        let (third_path, third_line) = &pages[2];
        out.push((third_path.clone(), *third_line, "three pages or more in one file: no exception".to_owned()));
    }
    if !page_names(&all).contains(&name.as_str()) {
        out.push((path.to_owned(), 1, format!("the page must be called `{name}`")));
    }
    if !all.contains(&format!("column pg_{snake_name} {{ at: PAGE_X, PAGE_Y")) {
        out.push((path.to_owned(), 1, format!("column pg_{snake_name} at PAGE_X, PAGE_Y")));
    }
    if !all.lines().any(|line| spaces_all(line).starts_with("Page(")) {
        out.push((path.to_owned(), 1, "must use the skeleton Page(…)".to_owned()));
    }
    if all.lines().any(|line| ["on ", "fact ", "event ", "model "].iter().any(|k| spaces_all(line).starts_with(k))) {
        out.push((path.to_owned(), 1, "no state nor rule in a page".to_owned()));
    }
    let menu = code(set.text(MENU), "//");
    if relayed || tree_views.contains(&name.as_str()) {
        if !back_rule(&menu, "isInTree", skip_directs, |rest| rest.starts_with(" emit settingsBack }")) {
            out.push((
                path.to_owned(),
                1,
                "way back missing in menu.plm (on navigateBack while isInTree { emit settingsBack })".to_owned(),
            ));
        }
        if back_rule(
            &menu,
            &format!("view == {name}"),
            |rest| rest,
            |rest| rest.split('}').next().is_some_and(|inside| inside.contains("view =")),
        ) {
            out.push((
                path.to_owned(),
                1,
                format!("way back twice (the page is in {TREE}: its navigateBack rule does not change view)"),
            ));
        }
    } else if name != "root" && !back_rule(&menu, &format!("view == {name}"), skip_one_direct, |_| true) {
        out.push((path.to_owned(), 1, format!("way back missing in menu.plm (on navigateBack while view == {name})")));
    }
    out
}

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let tree_views = quoted_values(set.text(TREE), "view");
    let mut found = Vec::new();
    for path in set.in_folder(PAGES, ".plm") {
        let page = path.strip_suffix("Body.plm").map(|head| format!("{head}.plm"));
        if page.is_some_and(|page| set.has(&page)) {
            continue;
        }
        found.extend(faults(set, path, &tree_views));
    }
    for (path, line, message) in found {
        set.report(&path, line, message);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    const PAGE: &str = "part PageWifi {\n    page wifi \"Wifi\" {\n        column pg_wifi { at: PAGE_X, PAGE_Y\n        Page(\"WIFI\", navigateBack)\n    }\n}\n";
    const MENU_TEXT: &str = "    on navigateBack while view == wifi { view = root }\n";

    #[test]
    fn faulty_is_found() {
        let page = PAGE.replace("Page(\"WIFI\", navigateBack)", "group");
        let found = run_files(&PageFile, &[("src/View/Page/Wifi.plm", &page), (MENU, MENU_TEXT), (TREE, "")]);
        assert_eq!(found, ["src/View/Page/Wifi.plm:1: must use the skeleton Page(…)"]);
        let found = run_files(&PageFile, &[("src/View/Page/Wifi.plm", PAGE), (MENU, ""), (TREE, "")]);
        assert_eq!(found, ["src/View/Page/Wifi.plm:1: way back missing in menu.plm (on navigateBack while view == wifi)"]);
    }

    #[test]
    fn two_pages_are_found_on_the_first_one() {
        let two = format!("{PAGE}    page wifi_next \"Wifi\" {{\n    }}\n");
        let found = run_files(&PageFile, &[("src/View/Page/Wifi.plm", &two), (MENU, MENU_TEXT), (TREE, "")]);
        assert!(found.iter().any(|f| f.starts_with("src/View/Page/Wifi.plm:2: one page per file")), "{found:?}");
    }

    #[test]
    fn second_page_in_body_is_named() {
        let body = "part PageWifiBody {\n    page wifi_next \"Wifi\" {\n    }\n}\n";
        let found = run_files(
            &PageFile,
            &[("src/View/Page/Wifi.plm", PAGE), ("src/View/Page/WifiBody.plm", body), (MENU, MENU_TEXT), (TREE, "")],
        );
        assert!(found.iter().any(|f| f.contains("second page at src/View/Page/WifiBody.plm:2")), "{found:?}");
    }

    #[test]
    fn three_pages_are_found_even_with_the_exception() {
        let three = format!(
            "// pleamar-lint: allow page-file -- two\n{PAGE}    page wifi_next \"Wifi\" {{\n    }}\n    page wifi_last \"Wifi\" {{\n    }}\n"
        );
        let found = run_files(&PageFile, &[("src/View/Page/Wifi.plm", &three), (MENU, MENU_TEXT), (TREE, "")]);
        assert!(found.iter().any(|f| f.contains(":10: three pages or more")), "{found:?}");
        let found = run_files(
            &PageFile,
            &[("src/View/Page/Wifi.plm", &three.replace("wifi_last", "wifi_next")), (MENU, MENU_TEXT), (TREE, "")],
        );
        assert!(found.iter().any(|f| f.contains("three pages or more")), "{found:?}");
    }

    #[test]
    fn correct_is_silent() {
        assert!(run_files(&PageFile, &[("src/View/Page/Wifi.plm", PAGE), (MENU, MENU_TEXT), (TREE, "")]).is_empty());
    }
}
