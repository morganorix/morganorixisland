//! `content-order`: menu.plm includes each page of `src/View/Page/` once, in the
//! order of `contentHeight = pick(view, pg_…)`.

use crate::common::{Files, code, code_lines, line_of, lower_name, page_names};

const MENU: &str = "menu.plm";
const PAGES: &str = "src/View/Page/";

/// The rule.
pub struct ContentOrder;
crate::compares_files!(ContentOrder);

/// Pages of the files included by menu.plm, with the line of their include.
fn included<'t>(set: &Files<'_, 't>) -> Vec<(usize, &'t str)> {
    let head = format!("include \"{PAGES}");
    code_lines(set.text(MENU), "//")
        .filter_map(|(number, line)| {
            let rest = line.get(line.find(&head)? + head.len()..)?;
            Some((number, rest.get(..rest.find('"')?)?))
        })
        .flat_map(|(number, file)| {
            page_names(set.text(&format!("{PAGES}{file}"))).into_iter().map(move |page| (number, page))
        })
        .collect()
}

/// `night_sky` → `nightSky`.
fn camel_of_snake(name: &str) -> String {
    let mut out = String::new();
    let mut upper = false;
    for character in name.chars() {
        if character == '_' {
            upper = true;
        } else {
            out.push(if upper { character.to_ascii_uppercase() } else { character });
            upper = false;
        }
    }
    out
}

/// Pages of `contentHeight = pick(view, …)`.
fn picked(menu: &str) -> Vec<String> {
    let joined = code(menu, "//").replace('\n', " ");
    let list =
        joined.split("contentHeight = pick(view,").nth(1).and_then(|rest| rest.split(')').next()).unwrap_or_default();
    list.split(',')
        .filter_map(|item| {
            let item = item.trim();
            if let Some(rest) = item.strip_prefix("pg_") {
                return Some(camel_of_snake(lower_name(rest)));
            }
            // `pageThemeHeight`: the height a page tells through its Body file.
            let middle = item.strip_prefix("page")?.strip_suffix("Height")?;
            let mut letters = middle.chars();
            letters.next().map(|first| first.to_ascii_lowercase().to_string() + letters.as_str())
        })
        .collect()
}

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let includes = included(set);
    let picks = picked(set.text(MENU));
    let pick_line = line_of(set.text(MENU), |line| line.contains("contentHeight = pick(view,"));
    let differs = (0..includes.len().max(picks.len()))
        .find(|&at| includes.get(at).map(|(_, page)| *page) != picks.get(at).map(String::as_str));
    if let Some(at) = differs {
        let (line, page) = includes.get(at).copied().unwrap_or((pick_line, "nothing"));
        let pick = picks.get(at).map_or("nothing", String::as_str);
        set.report(
            MENU,
            line,
            format!("page {} of the includes is {page}, of contentHeight (l. {pick_line}) {pick}", at + 1),
        );
    }
    for path in set.in_folder(PAGES, ".plm") {
        for page in page_names(set.text(path)) {
            let count = includes.iter().filter(|(_, included)| *included == page).count();
            if count != 1 {
                set.report(path, 1, format!("page {page} included {count} times in menu.plm (once expected)"));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    fn run(menu: &str) -> Vec<String> {
        run_files(
            &ContentOrder,
            &[
                (MENU, menu),
                ("src/View/Page/Root.plm", "page root \"R\" {\n"),
                ("src/View/Page/Wifi.plm", "page wifi \"W\" {\n"),
            ],
        )
    }

    #[test]
    fn faulty_is_found() {
        let swapped = "let contentHeight = pick(view, pg_wifi.height,\n pg_root.height)\ninclude \"src/View/Page/Root.plm\"\ninclude \"src/View/Page/Wifi.plm\"\n";
        assert_eq!(run(swapped), ["menu.plm:3: page 1 of the includes is root, of contentHeight (l. 1) wifi"]);
        let missing = "let contentHeight = pick(view, pg_root.height)\ninclude \"src/View/Page/Root.plm\"\n";
        assert_eq!(run(missing), ["src/View/Page/Wifi.plm:1: page wifi included 0 times in menu.plm (once expected)"]);
    }

    #[test]
    fn correct_is_silent() {
        assert!(run("let contentHeight = pick(view, pg_root.height,\n pageWifiHeight)\ninclude \"src/View/Page/Root.plm\"\ninclude \"src/View/Page/Wifi.plm\"\n").is_empty());
    }
}
