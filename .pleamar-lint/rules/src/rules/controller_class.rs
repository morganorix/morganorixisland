//! `controller-class`: `src/Controller/X.luau` holds the class `X`
//! (`Feature:extend("X")` or `LinkFeature`), with `X:start()`, ends with `return X` and is started by
//! menu.luau or lock.luau.

use crate::common::{Files, code, code_lines, line_of};

const CONTROLLERS: &str = "src/Controller/";
const MENU: &str = "menu.luau";
const LOCK: &str = "lock.luau";

/// The rule.
pub struct ControllerClass;
crate::compares_files!(ControllerClass);

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let entries = [MENU, LOCK].map(|entry| code(set.text(entry), "--"));
    for path in set.in_folder(CONTROLLERS, ".luau") {
        let name = path.strip_prefix(CONTROLLERS).and_then(|file| file.strip_suffix(".luau")).unwrap_or_default();
        let text = set.text(path);
        let heads = ["Feature", "LinkFeature"].map(|parent| format!("local {name} = {parent}:extend(\"{name}\")"));
        let declares = |line: &str| heads.iter().any(|head| line.starts_with(head));
        if !code_lines(text, "--").any(|(_, line)| declares(line)) {
            let line = line_of(text, |line| line.contains(":extend("));
            set.report(path, line, format!("`{}` (or LinkFeature) missing", heads[0]));
            continue;
        }
        let declared = line_of(text, declares);
        if !code_lines(text, "--").any(|(_, line)| line.starts_with(&format!("function {name}:start()"))) {
            set.report(path, declared, format!("{name}:start() missing"));
        }
        let last = code_lines(text, "--").filter(|(_, line)| !line.trim().is_empty()).last();
        if last.is_none_or(|(_, line)| line != format!("return {name}")) {
            set.report(path, last.map_or(1, |(number, _)| number), format!("must end with `return {name}`"));
        }
        if !entries.iter().any(|entry| entry.contains(&format!("\"{name}\""))) {
            set.report(path, declared, "absent from FEATURES in menu.luau or lock.luau");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    const CLOCK: &str = "local Clock = Feature:extend(\"Clock\")\nfunction Clock:start()\nend\nreturn Clock\n";

    fn run(clock: &str, menu: &str) -> Vec<String> {
        run_files(&ControllerClass, &[("src/Controller/Clock.luau", clock), (MENU, menu)])
    }

    #[test]
    fn faulty_is_found() {
        let path = "src/Controller/Clock.luau";
        assert_eq!(run(CLOCK, "local FEATURES = {}\n"), [format!("{path}:1: absent from FEATURES in menu.luau or lock.luau")]);
        assert_eq!(
            run(&CLOCK.replace("return Clock", "return {}"), "\"Clock\""),
            [format!("{path}:4: must end with `return Clock`")]
        );
        assert_eq!(run(&CLOCK.replace("(\"Clock\")", "(\"X\")"), "\"Clock\"").len(), 1);
        assert_eq!(run(&CLOCK.replace(":start", ":stop"), "\"Clock\""), [format!("{path}:1: Clock:start() missing")]);
    }

    #[test]
    fn started_by_lock_is_silent() {
        let files = [("src/Controller/Clock.luau", CLOCK), (LOCK, "local FEATURES = { \"Clock\" }\n")];
        assert!(run_files(&ControllerClass, &files).is_empty());
    }

    #[test]
    fn correct_is_silent() {
        assert!(run(CLOCK, "local FEATURES = { \"Clock\" }\n").is_empty());
    }
}
