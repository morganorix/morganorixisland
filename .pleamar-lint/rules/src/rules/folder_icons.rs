//! `folder-icons`: the icons of `pick(f.rank, …)` (Apps.plm) follow the order of
//! `AppIndex.FOLDERS`, whose key gives the expected icon.

use crate::common::{Files, code_lines, icons, strings};

const INDEX: &str = "src/Core/Support/AppIndex.luau";
const APPS: &str = "src/View/Page/Apps.plm";
/// Icon of each folder that does not have the name of its key.
const ICONS: [(&str, &str); 7] = [
    ("media", "music"),
    ("network", "globe"),
    ("games", "gamepad"),
    ("productivity", "briefcase"),
    ("development", "code"),
    ("system", "cog"),
    ("other", "folder"),
];

/// The rule.
pub struct FolderIcons;
crate::compares_files!(FolderIcons);

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let wanted: Vec<&str> = code_lines(set.text(INDEX), "--")
        .filter(|(_, line)| line.starts_with("    { key = \""))
        .filter_map(|(_, line)| strings(line).first().copied())
        .map(|key| ICONS.iter().find(|(folder, _)| *folder == key).map_or(key, |(_, icon)| icon))
        .collect();
    let picked = code_lines(set.text(APPS), "//").find_map(|(number, line)| {
        let list = line.split("pick(f.rank, ").nth(1)?.split(')').next()?;
        Some((number, icons(list)))
    });
    let (line, given) = picked.unwrap_or((1, Vec::new()));
    if given.is_empty() || given != wanted {
        set.report(
            APPS,
            line,
            format!(
                "icons of pick(f.rank, …) are {}, but AppIndex.FOLDERS gives {}",
                given.join(", "),
                wanted.join(", ")
            ),
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    const FOLDERS: &str = "local FOLDERS = {\n    { key = \"media\", name = \"Media\" },\n    { key = \"system\", name = \"System\" },\n}\n";

    #[test]
    fn faulty_is_found() {
        let found =
            run_files(&FolderIcons, &[(INDEX, FOLDERS), (APPS, "\nRow(pick(f.rank, Icons.cog, Icons.music),\n")]);
        assert_eq!(
            found,
            [
                "src/View/Page/Apps.plm:2: icons of pick(f.rank, …) are cog, music, but AppIndex.FOLDERS gives music, cog"
            ]
        );
        assert_eq!(run_files(&FolderIcons, &[(INDEX, ""), (APPS, "")]).len(), 1);
    }

    #[test]
    fn correct_is_silent() {
        assert!(
            run_files(&FolderIcons, &[(INDEX, FOLDERS), (APPS, "Row(pick(f.rank, Icons.music, Icons.cog),\n")])
                .is_empty()
        );
    }
}
