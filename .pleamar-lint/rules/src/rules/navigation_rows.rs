//! `navigation-rows`: `NAV_ROOT` (menu.plm) counts the fixed rows of the home page,
//! numbered 0, 1, … by `isSelected: view == root and nav == N` (Root.plm).

use crate::common::{Files, assigned, code_lines, digits, is_word};

const MENU: &str = "menu.plm";
const ROOT: &str = "src/View/Page/Root.plm";
const SELECTED: &str = "isSelected: view == root and nav == ";

/// The rule.
pub struct NavigationRows;
crate::compares_files!(NavigationRows);

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    let count = code_lines(set.text(MENU), "//")
        .find_map(|(number, line)| Some((number, assigned(line, "let NAV_ROOT")?.parse::<usize>().ok()?)));
    let mut rows: Vec<usize> = code_lines(set.text(ROOT), "//")
        .flat_map(|(_, line)| line.split(SELECTED).skip(1))
        .filter_map(|rest| {
            let row = digits(rest);
            (!rest.get(row.len()..)?.starts_with(is_word)).then(|| row.parse().ok()).flatten()
        })
        .collect();
    rows.sort_unstable();
    if count.is_none_or(|(_, count)| rows != (0..count).collect::<Vec<_>>()) {
        let (line, shown) = count.map_or((1, "?".to_owned()), |(line, count)| (line, count.to_string()));
        set.report(MENU, line, format!("NAV_ROOT is {shown}, but the fixed rows of {ROOT} are {rows:?}"));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    const ROWS: &str = "Row(isSelected: view == root and nav == 0, rank: 0)\nRow(isSelected: view == root and nav == 1, rank: 1)\nRow(isSelected: view == root and nav == NAV_ROOT + a.slot)\n";

    #[test]
    fn faulty_is_found() {
        let found = run_files(&NavigationRows, &[(MENU, "\n let NAV_ROOT = 3  // x\n"), (ROOT, ROWS)]);
        assert_eq!(found, ["menu.plm:2: NAV_ROOT is 3, but the fixed rows of src/View/Page/Root.plm are [0, 1]"]);
    }

    #[test]
    fn correct_is_silent() {
        assert!(run_files(&NavigationRows, &[(MENU, " let NAV_ROOT = 2\n"), (ROOT, ROWS)]).is_empty());
    }
}
