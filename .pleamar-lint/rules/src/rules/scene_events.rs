//! `scene-events`: an event the logic listens to is declared `event x ->` in
//! menu.plm (in lock.plm for a controller started by lock.luau, in both for one that both start; without `->` it never
//! leaves the scene). Listened to: `self:bind("x"`, and those of
//! `bindLinks()` (or `watchLinks()`, which calls it), named after the prefix given to `LinkFeature.init`.

use crate::common::{Files, code, code_lines, lower_name, spaces, spaces_all};
use std::collections::{BTreeMap, BTreeSet};

const MENU: &str = "menu.plm";
const LOCK: &str = "lock.plm";
const MENU_ENTRY: &str = "menu.luau";
const LOCK_ENTRY: &str = "lock.luau";
const CONTROLLERS: &str = "src/Controller/";

/// The rule.
pub struct SceneEvents;
crate::compares_files!(SceneEvents);

/// Names (`[A-Za-z0-9_]+`) quoted just after each `head` of `line`.
fn quoted_after<'a>(line: &'a str, head: &str) -> Vec<&'a str> {
    line.match_indices(head)
        .filter_map(|(at, _)| {
            let rest = spaces(line.get(at + head.len()..)?).strip_prefix('"')?;
            let name = lower_name(rest);
            (!name.is_empty() && rest.get(name.len()..)?.starts_with('"')).then_some(name)
        })
        .collect()
}

/// Events listened to, by event and scene, with the first place for that scene.
fn listened<'t>(set: &Files<'_, 't>) -> BTreeMap<(String, &'static str), (&'t str, usize)> {
    let menu = code(set.text(MENU_ENTRY), "--");
    let lock = code(set.text(LOCK_ENTRY), "--");
    let mut events = BTreeMap::new();
    for path in set.in_folder(CONTROLLERS, ".luau") {
        let controller = path.strip_prefix(CONTROLLERS).and_then(|file| file.strip_suffix(".luau")).unwrap_or_default();
        let entry = format!("\"{controller}\"");
        // A controller that lock.luau does not start belongs to the menu, listed there or not.
        let locked = lock.contains(&entry);
        let scenes: Vec<&str> = [(LOCK, locked), (MENU, !locked || menu.contains(&entry))]
            .into_iter()
            .filter_map(|(scene, used)| used.then_some(scene))
            .collect();
        let text = set.text(path);
        let links = code_lines(text, "--").any(|(_, line)| line.contains("bindLinks()") || line.contains("watchLinks("));
        for (number, line) in code_lines(text, "--") {
            let mut names: Vec<String> = quoted_after(line, "self:bind(").into_iter().map(str::to_owned).collect();
            if links {
                for prefix in quoted_after(line, "LinkFeature.init(self, host,") {
                    let capital = capitalised(prefix);
                    names.extend(["Act", "Forget", "Join", "Scan"].map(|end| format!("{prefix}{end}")));
                    names.push(format!("flip{capital}"));
                }
            }
            for name in names {
                for &scene in &scenes {
                    events.entry((name.clone(), scene)).or_insert((path, number));
                }
            }
        }
    }
    events
}

/// Events the scene `text` declares with `->`.
fn declared(text: &str) -> BTreeSet<&str> {
    code_lines(text, "//")
        .filter_map(|(_, line)| {
            let rest = spaces_all(line).strip_prefix("event ")?;
            let name = lower_name(rest);
            rest.get(name.len()..)?.trim_start().starts_with("->").then_some(name)
        })
        .collect()
}

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let menu = declared(set.text(MENU));
    let lock = declared(set.text(LOCK));
    for ((name, scene), (path, line)) in listened(set) {
        let events = if scene == LOCK { &lock } else { &menu };
        if !events.contains(name.as_str()) {
            set.report(path, line, format!("event {name} listened to, but not `event {name} ->` in {scene}"));
        }
    }
}

/// `wifi` -> `Wifi` : the event names built from a link prefix are camelCase (`flipWifi`, `wifiAct`).
fn capitalised(word: &str) -> String {
    let mut letters = word.chars();
    match letters.next() {
        Some(first) => first.to_uppercase().chain(letters).collect(),
        None => String::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    const WIFI: &str = "LinkFeature.init(self, host, \"wifi\")\nself:bindLinks()\nself:bind(\"wifi_more\", f)\n";
    const MENU_TEXT: &str = "event wifiAct ->\nevent wifiForget ->\nevent wifiJoin ->\nevent wifiScan ->\nevent flipWifi ->\nevent wifi_more ->\n";

    fn run(menu: &str) -> Vec<String> {
        run_files(&SceneEvents, &[("src/Controller/Wifi.luau", WIFI), (MENU, menu)])
    }

    #[test]
    fn faulty_is_found() {
        let found = run(&MENU_TEXT.replace("flipWifi ->", "flipWifi").replace("wifi_more ->", "wifi_more"));
        assert_eq!(found.len(), 2);
        assert!(found[0].starts_with("src/Controller/Wifi.luau:1: event flipWifi"));
        assert!(found[1].starts_with("src/Controller/Wifi.luau:3: event wifi_more"));
    }

    #[test]
    fn watch_links_branches_the_link_events() {
        let wifi = WIFI.replace("bindLinks()", "watchLinks(\"network\", \"onNet\", \"Wifi\")");
        let faulty = MENU_TEXT.replace("flipWifi ->", "flipWifi");
        let found = run_files(&SceneEvents, &[("src/Controller/Wifi.luau", &wifi), (MENU, &faulty)]);
        assert_eq!(found.len(), 1);
        assert!(found[0].starts_with("src/Controller/Wifi.luau:1: event flipWifi"));
        assert!(run_files(&SceneEvents, &[("src/Controller/Wifi.luau", &wifi), (MENU, MENU_TEXT)]).is_empty());
    }

    #[test]
    fn a_lock_controller_is_judged_on_lock_plm() {
        let files = |scene: &'static str| {
            run_files(&SceneEvents, &[
                ("src/Controller/Lock.luau", "self:bind(\"lockSubmit\", f)\n"),
                (LOCK_ENTRY, "local FEATURES = { \"Lock\" }\n"),
                (LOCK, scene),
                (MENU, "event lockSubmit ->\n"),
            ])
        };
        assert_eq!(files("event lockSubmit\n").len(), 1);
        assert!(files("event lockSubmit ->\n").is_empty());
    }

    #[test]
    fn an_event_of_both_programs_is_judged_on_both_scenes() {
        let files = |menu: &'static str, lock: &'static str| {
            run_files(&SceneEvents, &[
                ("src/Controller/Clock.luau", "self:bind(\"tick\", f)\n"),
                ("src/Controller/Lock.luau", "self:bind(\"tick\", f)\n"),
                (MENU_ENTRY, "local FEATURES = { \"Clock\" }\n"),
                (LOCK_ENTRY, "local FEATURES = { \"Lock\", \"Clock\" }\n"),
                (MENU, menu),
                (LOCK, lock),
            ])
        };
        let menu_missing = files("event tick\n", "event tick ->\n");
        assert_eq!(menu_missing.len(), 1);
        assert!(menu_missing[0].ends_with("in menu.plm"));
        let lock_missing = files("event tick ->\n", "event tick\n");
        assert_eq!(lock_missing.len(), 1);
        assert!(lock_missing[0].ends_with("in lock.plm"));
        assert_eq!(files("", "").len(), 2);
        assert!(files("event tick ->\n", "event tick ->\n").is_empty());
    }

    #[test]
    fn correct_is_silent() {
        assert!(run(MENU_TEXT).is_empty());
    }
}
