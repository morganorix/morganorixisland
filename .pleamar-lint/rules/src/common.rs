//! Reading helpers shared by the rules of the menu (no regex: small hand-written scanners).

use pleamar_lint::project::{LineFinding, Source};

/// Implements `Configurable` for a rule without options.
#[macro_export]
macro_rules! without_options {
    ($rule:ident) => {
        impl pleamar_lint::project::Configurable for $rule {
            type Options = pleamar_lint::project::NoOptions;

            fn configured(_: Self::Options) -> Result<Self, String> {
                Ok(Self)
            }
        }
    };
}

/// Implements `Configurable` and `Rule` for a rule that compares several files with its function
/// `compare(&mut Files)`. It reads nothing else than its files, unless `$inputs` (what it reads besides, for the
/// cache) is given.
#[macro_export]
macro_rules! compares_files {
    ($rule:ident) => {
        $crate::compares_files!($rule, Vec::new());
    };
    ($rule:ident, $inputs:expr) => {
        $crate::without_options!($rule);

        impl pleamar_lint::project::Rule for $rule {
            fn several_files(&self) -> bool {
                true
            }

            fn cache_inputs(&self) -> Option<Vec<String>> {
                Some($inputs)
            }

            fn check(&self, _: &str) -> Vec<pleamar_lint::project::LineFinding> {
                Vec::new()
            }

            fn check_files(
                &self,
                files: &[pleamar_lint::project::Source<'_>],
            ) -> Vec<(usize, pleamar_lint::project::LineFinding)> {
                let mut set = $crate::common::Files::new(files);
                compare(&mut set);
                set.done()
            }
        }
    };
}

/// `line` cut before the first `token` (a comment), like `sed 's@//.*$@@'`.
pub fn before<'a>(line: &'a str, token: &str) -> &'a str {
    line.find(token).map_or(line, |at| line.get(..at).unwrap_or(line))
}

/// A `.plm` line without its comment.
pub fn plm(line: &str) -> &str {
    before(line, "//")
}

/// A `.luau` line without its comment.
pub fn luau(line: &str) -> &str {
    before(line, "--")
}

/// Lines of `text` without their comments (`token`), numbered from 1.
pub fn code_lines<'a>(text: &'a str, token: &'a str) -> impl Iterator<Item = (usize, &'a str)> {
    pleamar_lint::project::numbered_lines(text).map(move |(number, line)| (number, before(line, token)))
}

/// `text` without its comments, as one string.
pub fn code(text: &str, token: &str) -> String {
    code_lines(text, token).map(|(_, line)| line).collect::<Vec<_>>().join("\n")
}

/// A letter, a digit or `_`.
pub fn is_word(character: char) -> bool {
    character.is_ascii_alphanumeric() || character == '_'
}

/// The longest start of `text` whose characters satisfy `keep`.
pub fn leading(text: &str, keep: impl Fn(char) -> bool) -> &str {
    let end = text.char_indices().find(|(_, character)| !keep(*character)).map_or(text.len(), |(at, _)| at);
    text.get(..end).unwrap_or_default()
}

/// Leading ASCII digits of `text`.
pub fn digits(text: &str) -> &str {
    leading(text, |character| character.is_ascii_digit())
}

/// `text` without its leading spaces and tabs.
pub fn spaces(text: &str) -> &str {
    text.trim_start_matches([' ', '\t'])
}

/// Value of `name = 12.5` in `line` (spaces free around `=`): `name` not glued to a word or `.`
/// before it, a number (`[0-9.]+`) after.
pub fn assigned<'a>(line: &'a str, name: &str) -> Option<&'a str> {
    for (at, _) in line.match_indices(name) {
        let glued = line.get(..at).and_then(|head| head.chars().next_back()).is_some_and(|c| is_word(c) || c == '.');
        if glued {
            continue;
        }
        let Some(rest) = line.get(at + name.len()..).map(spaces).and_then(|rest| rest.strip_prefix('=')) else {
            continue;
        };
        if rest.starts_with('=') {
            continue;
        }
        let value = leading(spaces(rest), |character| character.is_ascii_digit() || character == '.');
        if !value.is_empty() {
            return Some(value);
        }
    }
    None
}

/// Contents of the `"…"` of `line`, taken by pairs of quotes (no escapes), like `"[^"]*"`.
pub fn strings(line: &str) -> Vec<&str> {
    let parts: Vec<&str> = line.split('"').collect();
    let closed = parts.len().saturating_sub(1) / 2;
    parts.iter().skip(1).step_by(2).take(closed).copied().collect()
}

/// `line` with each string (escapes included) replaced by `""`.
pub fn blank_strings(line: &str) -> String {
    let mut out = String::with_capacity(line.len());
    let mut inside = false;
    let mut escaped = false;
    for character in line.chars() {
        if inside {
            if escaped {
                escaped = false;
            } else if character == '\\' {
                escaped = true;
            } else if character == '"' {
                inside = false;
                out.push('"');
            }
        } else {
            out.push(character);
            inside = character == '"';
        }
    }
    if inside {
        // An unclosed quote is not a string (like the regex): keep the rest as it was.
        let start = out.len() - 1;
        out.truncate(start);
        out.push_str(line.get(line.rfind('"').unwrap_or(0)..).unwrap_or_default());
    }
    out
}

/// Number of the first line of the code of `text` (comments `token`) holding `head` followed by digits,
/// and these digits.
pub fn number_after<'a>(text: &'a str, token: &'a str, head: &str) -> Option<(usize, &'a str)> {
    code_lines(text, token).find_map(|(number, line)| {
        line.match_indices(head)
            .map(|(at, _)| digits(line.get(at + head.len()..).unwrap_or_default()))
            .find(|value| !value.is_empty())
            .map(|value| (number, value))
    })
}

/// The longest start of `text` made of `[A-Za-z0-9_]`.
pub fn lower_name(text: &str) -> &str {
    leading(text, |character| character.is_ascii_alphanumeric() || character == '_')
}

/// Number of the first line of `text` that satisfies `found`, else 1.
pub fn line_of(text: &str, found: impl Fn(&str) -> bool) -> usize {
    pleamar_lint::project::numbered_lines(text).find(|(_, line)| found(line)).map_or(1, |(number, _)| number)
}

/// Names of the pages (`page name `) of the code of a `.plm` text, in order.
pub fn page_names(text: &str) -> Vec<&str> {
    code_lines(text, "//")
        .filter_map(|(_, line)| {
            let rest = spaces_all(line).strip_prefix("page ")?;
            let name = leading(rest, |c| c.is_ascii_alphanumeric() || c == '_');
            (!name.is_empty() && rest.get(name.len()..).is_some_and(|after| after.starts_with(' '))).then_some(name)
        })
        .collect()
}

/// `text` without any leading white space (`\s*`).
pub fn spaces_all(text: &str) -> &str {
    text.trim_start()
}

/// Words `Icons.name` of `text`, in order (`Icons\.[A-Za-z0-9_]+`).
pub fn icons(text: &str) -> Vec<&str> {
    text.match_indices("Icons.")
        .filter_map(|(at, found)| {
            let name = leading(text.get(at + found.len()..)?, |c| c.is_ascii_alphanumeric() || c == '_');
            (!name.is_empty()).then_some(name)
        })
        .collect()
}

/// The files given to a rule that reads several, and its findings.
pub struct Files<'s, 't> {
    files: &'s [Source<'t>],
    found: Vec<(usize, LineFinding)>,
}

impl<'s, 't> Files<'s, 't> {
    /// The `files` of one run.
    pub fn new(files: &'s [Source<'t>]) -> Self {
        Self { files, found: Vec::new() }
    }

    /// Text of `path`, empty when it is not given.
    pub fn text(&self, path: &str) -> &'t str {
        self.files.iter().find(|source| source.path == path).map_or("", |source| source.text)
    }

    /// Whether `path` is given.
    pub fn has(&self, path: &str) -> bool {
        self.files.iter().any(|source| source.path == path)
    }

    /// Paths directly in `folder` (ending with `/`) that end with `suffix`, sorted.
    pub fn in_folder(&self, folder: &str, suffix: &str) -> Vec<&'t str> {
        let mut paths: Vec<&'t str> = self
            .files
            .iter()
            .map(|source| source.path)
            .filter(|path| path.strip_prefix(folder).is_some_and(|rest| !rest.contains('/') && rest.ends_with(suffix)))
            .collect();
        paths.sort_unstable();
        paths
    }

    /// Every path given, sorted.
    pub fn paths(&self) -> Vec<&'t str> {
        let mut paths: Vec<&'t str> = self.files.iter().map(|source| source.path).collect();
        paths.sort_unstable();
        paths
    }

    /// A finding on `line` of `path` (on the first file given when `path` is absent).
    pub fn report(&mut self, path: &str, line: usize, message: impl Into<String>) {
        let index = self.files.iter().position(|source| source.path == path).unwrap_or(0);
        self.found.push((index, LineFinding::new(line.max(1), message)));
    }

    /// The findings.
    pub fn done(self) -> Vec<(usize, LineFinding)> {
        self.found
    }
}

/// Findings of a rule of several files, as `path:line: message`, for the tests.
#[cfg(test)]
pub fn run_files(rule: &impl pleamar_lint::project::Rule, files: &[(&str, &str)]) -> Vec<String> {
    let sources: Vec<Source<'_>> = files.iter().map(|(path, text)| Source { path, text }).collect();
    rule.check_files(&sources)
        .into_iter()
        .map(|(index, finding)| format!("{}:{}: {}", sources[index].path, finding.line, finding.message))
        .collect()
}

/// Lines of the findings of a rule of one file, for the tests.
#[cfg(test)]
pub fn run_one(rule: &impl pleamar_lint::project::Rule, text: &str) -> Vec<usize> {
    rule.check(text).into_iter().map(|finding| finding.line).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn helpers_read_like_the_old_lint() {
        assert_eq!(assigned("let BAR_HEIGHT   = 38", "let BAR_HEIGHT"), Some("38"));
        assert_eq!(assigned("let BAR_H_X = 38", "let BAR_HEIGHT"), None);
        assert_eq!(strings(r#"a "b" c "d" "e"#), ["b", "d"]);
        assert_eq!(blank_strings(r#"x "a\"b" y"#), r#"x "" y"#);
        assert_eq!(page_names("page wifi \"x\" {\n// page no\n"), ["wifi"]);
        assert_eq!(icons("pick(r.icon, Icons.cog, Icons.bell)"), ["cog", "bell"]);
    }
}
