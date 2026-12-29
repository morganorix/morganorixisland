//! `scene-translations`: each text of the scene has its translation, as told by
//! `pleamar --check menu.plm` (the variable `PLEAMAR` gives another program). A scene that does not
//! compile is not the business of this rule: `pleamar --check` tells it.

use crate::common::{Files, line_of};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;

const MENU: &str = "menu.plm";
const HEAD: &str = "translations · ";

/// The rule.
pub struct SceneTranslations;
// Besides its files (every `.plm`, `translations/fr.plm` included), the result depends on what else `pleamar --check
// menu.plm` reads: the shaders and fonts of `assets/` and `menu.luau`, then the program `pleamar` and the variable
// `PLEAMAR`.
crate::compares_files!(SceneTranslations, cache_inputs(&root(std::env::args().skip(1))));

/// Identity (path, size, date in nanoseconds) of a file, or `absent`.
fn identity(path: &Path) -> String {
    std::fs::metadata(path).map_or_else(
        |_| format!("{} absent", path.display()),
        |meta| {
            let nanos = meta
                .modified()
                .ok()
                .and_then(|time| time.duration_since(std::time::UNIX_EPOCH).ok())
                .map_or(0, |duration| duration.as_nanos());
            format!("{} {} {nanos}", path.display(), meta.len())
        },
    )
}

/// Identity of each file under `dir`, recursively, in a stable order.
fn tree_identity(dir: &Path, out: &mut Vec<String>) {
    let mut paths: Vec<PathBuf> =
        std::fs::read_dir(dir).into_iter().flatten().flatten().map(|entry| entry.path()).collect();
    paths.sort();
    for path in paths {
        let is_link = std::fs::symlink_metadata(&path).is_ok_and(|meta| meta.file_type().is_symlink());
        // A link to a folder is not followed (a loop would never end): its own identity is kept.
        if is_link && path.is_dir() {
            let target = std::fs::read_link(&path).map_or_else(|_| "?".to_owned(), |t| t.display().to_string());
            out.push(format!("{} -> {target}", path.display()));
        } else if path.is_dir() {
            tree_identity(&path, out);
        } else {
            out.push(identity(&path));
        }
    }
}

/// What the result depends on besides the `.plm` files: `assets/`, `menu.luau`, the program that `--check` runs
/// (path, size, date) and the variable `PLEAMAR`.
fn cache_inputs(root: &Path) -> Vec<String> {
    let variable = std::env::var_os("PLEAMAR");
    let mut inputs = vec![
        format!("PLEAMAR={}", variable.map_or_else(String::new, |v| v.to_string_lossy().into_owned())),
        format!("program={}", program().map_or_else(|| "absent".to_owned(), |path| identity(&path))),
        format!("luau={}", identity(&root.join("menu.luau"))),
    ];
    tree_identity(&root.join("assets"), &mut inputs);
    inputs
}

/// The program that `--check` runs: `PLEAMAR`, else the first executable `pleamar` of `PATH`.
fn program() -> Option<PathBuf> {
    std::env::var_os("PLEAMAR").map(PathBuf::from).or_else(|| {
        let path = std::env::var_os("PATH")?;
        std::env::split_paths(&path).map(|dir| dir.join("pleamar")).find(|file| is_executable(file))
    })
}

/// A file that someone may run.
fn is_executable(path: &Path) -> bool {
    std::fs::metadata(path).is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0)
}

/// Root of the project: the argument of `pleamar-lint` that is neither an option nor the value of
/// `--config`, else the current folder.
fn root(arguments: impl IntoIterator<Item = String>) -> PathBuf {
    let mut arguments = arguments.into_iter();
    while let Some(argument) = arguments.next() {
        if argument == "--config" {
            arguments.next();
        } else if !argument.starts_with('-') {
            return PathBuf::from(argument);
        }
    }
    PathBuf::from(".")
}

/// What `pleamar --check menu.plm` writes on its error output, in `root`.
fn checked(root: &Path, menu: &str) -> Result<String, String> {
    if !std::fs::read_to_string(root.join(MENU)).is_ok_and(|text| text == menu) {
        return Err(format!("menu.plm not found in {}", root.display()));
    }
    let program = program().ok_or_else(|| "no program pleamar (variable PLEAMAR)".to_owned())?;
    let output = Command::new(&program)
        .args(["--check", MENU])
        .current_dir(root)
        .output()
        .map_err(|error| format!("cannot run {} (variable PLEAMAR): {error}", program.display()))?;
    Ok(String::from_utf8_lossy(&output.stderr).into_owned())
}

/// Reports each text without a translation told by `output`, where it is written.
fn untranslated(set: &mut Files<'_, '_>, output: &str) {
    let mut lines: Vec<&str> = output.lines().filter(|line| line.starts_with(HEAD)).collect();
    lines.dedup();
    let mut told = std::collections::BTreeSet::new();
    for line in lines {
        let texts: Vec<&str> = line.split('«').skip(1).filter_map(|rest| rest.split('»').next()).collect();
        if texts.is_empty() && told.insert(line) {
            set.report(MENU, 1, line);
        }
        for text in texts {
            if !told.insert(text) {
                continue;
            }
            let quoted = format!("\"{text}\"");
            let path = set.paths().into_iter().find(|path| set.text(path).contains(&quoted)).unwrap_or(MENU);
            set.report(
                path,
                line_of(set.text(path), |line| line.contains(&quoted)),
                format!("no translation for \"{text}\""),
            );
        }
    }
}

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    match checked(&root(std::env::args().skip(1)), set.text(MENU)) {
        Ok(output) => untranslated(set, &output),
        Err(message) => set.report(MENU, 1, message),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use pleamar_lint::project::Source;

    const PAGE: &str = "page search \"Search\" {\n    Body(\"Nothing found\")\n}\n";

    fn run(output: &str) -> Vec<(usize, usize)> {
        let files = [Source { path: MENU, text: "scene {\n" }, Source { path: "src/View/Page/Search.plm", text: PAGE }];
        let mut set = Files::new(&files);
        untranslated(&mut set, output);
        set.done().into_iter().map(|(index, finding)| (index, finding.line)).collect()
    }

    #[test]
    fn faulty_is_found() {
        let line = "translations · fr: 1 text without a translation, shown as written: «Nothing found»\n";
        assert_eq!(run(&format!("{line}pages · x\n{line}")), [(1, 2)]);
        assert_eq!(run("translations · fr: unreadable\n"), [(0, 1)]);
    }

    #[test]
    fn link_to_a_folder_is_not_followed() {
        let dir = std::env::temp_dir().join(format!("pleamar-tree-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("sub")).unwrap();
        std::fs::write(dir.join("sub/file"), "x").unwrap();
        std::os::unix::fs::symlink(&dir, dir.join("sub/loop")).unwrap();
        let mut out = Vec::new();
        tree_identity(&dir, &mut out);
        std::fs::remove_dir_all(&dir).unwrap();
        assert_eq!(out.len(), 2, "{out:?}");
        assert!(out.iter().any(|line| line.contains("sub/loop -> ")), "{out:?}");
    }

    #[test]
    fn correct_is_silent() {
        assert!(run("menu.plm: ok · 21690 properties\n").is_empty());
    }

    #[test]
    fn assets_change_changes_inputs() {
        let dir = std::env::temp_dir().join(format!("scene-translations-{}", std::process::id()));
        let shader = dir.join("assets/shaders/a.wgsl");
        std::fs::create_dir_all(shader.parent().unwrap()).unwrap();
        std::fs::write(&shader, "one").unwrap();
        let before = cache_inputs(&dir);
        std::fs::write(&shader, "other text").unwrap();
        let changed = cache_inputs(&dir);
        std::fs::remove_file(&shader).unwrap();
        let removed = cache_inputs(&dir);
        std::fs::remove_dir_all(&dir).unwrap();
        assert_ne!(before, changed);
        assert_ne!(changed, removed);
        assert_ne!(before, removed);
    }

    #[test]
    fn root_is_the_free_argument() {
        let given = ["--config", "c.toml", "--all", "/project"].map(str::to_owned);
        assert_eq!(root(given), PathBuf::from("/project"));
        assert_eq!(root(["--all".to_owned()]), PathBuf::from("."));
    }
}
