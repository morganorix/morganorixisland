//! `settings-tree`: the icons of `SettingsTree.ICONS` are the one `pick(r.icon, …)` list of the
//! Settings rows (`SettingsRow`, Rows.plm), written once, wherever it is in src/View/ and, after `bell cog`, the `pick(h.icon, …)` of Search.plm; each
//! `view` of the tree is a page, each `live` a text and each `need` a fact of menu.plm.

use crate::common::{Files, code, icons, line_of, page_names, spaces_all, strings};
use crate::rules::page_file::quoted_values;

const TREE: &str = "src/Model/SettingsTree.luau";
const ROWS: &str = "src/View/Component/Rows.plm";
const VIEW_FOLDERS: [&str; 4] =
    ["src/View/Page/", "src/View/Component/", "src/View/Widget/", "src/View/Layout/"];
const SEARCH: &str = "src/View/Widget/Search.plm";
const MENU: &str = "menu.plm";

/// The rule.
pub struct SettingsTree;
crate::compares_files!(SettingsTree);

/// Icons of each `head…)` of `joined` (a text on one line).
fn picks(joined: &str, head: &str) -> Vec<String> {
    joined
        .match_indices(head)
        .map(|(at, _)| {
            let rest = joined.get(at..).unwrap_or_default();
            icons(rest.get(..rest.find(')').unwrap_or(rest.len())).unwrap_or_default()).join(" ")
        })
        .collect()
}

/// Whether the code of `menu` declares `keyword name` (`^\s*keyword name\b`).
fn declares(menu: &str, keyword: &str, name: &str) -> bool {
    let head = format!("{keyword} {name}");
    menu.lines().any(|line| {
        spaces_all(line)
            .strip_prefix(head.as_str())
            .is_some_and(|rest| !rest.starts_with(|c: char| c.is_ascii_alphanumeric() || c == '_'))
    })
}

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let tree = code(set.text(TREE), "--");
    let joined = tree.replace('\n', " ");
    let tree_icons = joined
        .find("ICONS = {")
        .and_then(|at| joined.get(at..))
        .map(|rest| strings(rest.get(..rest.find('}').unwrap_or(rest.len())).unwrap_or_default()).join(" "))
        .unwrap_or_default();
    let mut out: Vec<(&str, usize, String)> = Vec::new();
    // The list is written once, wherever it is in the view (the component, a page…).
    let mut settings_picks: Vec<(&str, String)> = Vec::new();
    for folder in VIEW_FOLDERS {
        for path in set.in_folder(folder, ".plm") {
            let text = code(set.text(path), "//").replace('\n', " ");
            settings_picks.extend(picks(&text, "pick(r.icon,").into_iter().map(|got| (path, got)));
        }
    }
    for (path, got) in &settings_picks {
        if *got != tree_icons {
            out.push((path, 1, format!("pick(r.icon, …) = {got} ≠ SettingsTree.ICONS = {tree_icons}")));
        }
    }
    let search: Vec<String> = picks(&code(set.text(SEARCH), "//").replace('\n', " "), "pick(h.icon,");
    let search = search.join(" ");
    if search != format!("bell cog {tree_icons}") {
        out.push((SEARCH, 1, format!("pick(h.icon, …) = {search} ≠ bell cog + SettingsTree.ICONS")));
    }
    if settings_picks.len() != 1 {
        out.push((ROWS, 1, "one pick(r.icon, …) expected (the list of icons, written once)".to_owned()));
    }
    let menu = code(set.text(MENU), "//");
    let raw_tree = set.text(TREE);
    let line = |value: &str| line_of(raw_tree, |line| line.contains(&format!("\"{value}\"")));
    for name in quoted_values(&tree, "live") {
        if !declares(&menu, "text", name) {
            out.push((TREE, line(name), format!("live = \"{name}\" is not a text of menu.plm")));
        }
    }
    for name in quoted_values(&tree, "need") {
        if !declares(&menu, "fact", name) {
            out.push((TREE, line(name), format!("need = \"{name}\" is not a fact of menu.plm")));
        }
    }
    let pages: Vec<&str> =
        set.in_folder("src/View/Page/", ".plm").into_iter().flat_map(|path| page_names(set.text(path))).collect();
    for view in quoted_values(&tree, "view") {
        if !pages.contains(&view) {
            out.push((TREE, line(view), format!("view = \"{view}\" is not a page of src/View/Page/")));
        }
    }
    for (path, number, message) in out {
        set.report(path, number, message);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    const TREE_TEXT: &str = "SettingsTree.ICONS = { \"wifi\",\n \"cog\" }\nlocal R = { view = \"wifi\", live = \"summary\", need = \"on\" }\n";
    const SETTINGS_TEXT: &str = "page settings \"S\" {\n SettingsRow(r.icon)\n";
    const ROWS_TEXT: &str = "component SettingsRow() {\n pick(r.icon, Icons.wifi,\n Icons.cog)\n";
    const SEARCH_TEXT: &str = "pick(h.icon, Icons.bell, Icons.cog, Icons.wifi, Icons.cog)\n";
    const MENU_TEXT: &str = "    text summary = \"\"\n    fact on = false\n";

    fn run(tree: &str) -> Vec<String> {
        run_with(tree, SETTINGS_TEXT, ROWS_TEXT)
    }

    fn run_with(tree: &str, settings: &str, rows: &str) -> Vec<String> {
        let page = "page wifi \"W\" {\n";
        run_files(
            &SettingsTree,
            &[
                (TREE, tree),
                ("src/View/Page/Settings.plm", settings),
                (ROWS, rows),
                (SEARCH, SEARCH_TEXT),
                (MENU, MENU_TEXT),
                ("src/View/Page/Wifi.plm", page),
            ],
        )
    }

    #[test]
    fn faulty_is_found() {
        assert_eq!(
            run(&TREE_TEXT.replace("\"summary\"", "\"summarym\"")),
            ["src/Model/SettingsTree.luau:3: live = \"summarym\" is not a text of menu.plm"]
        );
        assert_eq!(run(&TREE_TEXT.replace("\"wifi\",\n", "")).len(), 2);
    }

    #[test]
    fn wrong_order_is_found() {
        let rows = ROWS_TEXT.replace("Icons.wifi,\n Icons.cog", "Icons.cog,\n Icons.wifi");
        let found = run_with(TREE_TEXT, SETTINGS_TEXT, &rows);
        assert_eq!(found.len(), 1);
        assert!(found[0].starts_with("src/View/Component/Rows.plm:1: pick(r.icon, …) = cog wifi"), "{found:?}");
    }

    #[test]
    fn missing_list_is_found() {
        assert_eq!(
            run_with(TREE_TEXT, SETTINGS_TEXT, "component SettingsRow() {\n"),
            ["src/View/Component/Rows.plm:1: one pick(r.icon, …) expected (the list of icons, written once)"]
        );
    }

    #[test]
    fn second_list_is_found() {
        let page = "page settings \"S\" {\n pick(r.icon, Icons.wifi, Icons.cog)\n";
        assert_eq!(
            run_with(TREE_TEXT, page, ROWS_TEXT),
            ["src/View/Component/Rows.plm:1: one pick(r.icon, …) expected (the list of icons, written once)"]
        );
    }

    #[test]
    fn correct_is_silent() {
        assert!(run(TREE_TEXT).is_empty());
    }
}
