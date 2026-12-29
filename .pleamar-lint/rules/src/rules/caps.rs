//! `caps`: the maximum of a model (or list) of menu.plm is its copy in Luau: else the
//! logic publishes rows the scene ignores, or keeps empty places. The pairs are in [`CAPS`].

use crate::common::{Files, code_lines, number_after};
use Count::{Items, Number, Rows};

const MENU: &str = "menu.plm";

/// How the copy in Luau is counted, from the text that starts it.
#[derive(Clone, Copy)]
pub enum Count {
    /// The number after it.
    Number,
    /// The items between it (up to `{`) and the `}` of the same line.
    Items,
    /// The lines starting with `{` after its line (which it starts), up to the closing one.
    Rows,
}

/// Model of the scene, Luau file, text that starts the copy, way of counting.
pub const CAPS: [(&str, &str, &str, Count); 47] = [
    ("captureEditPts", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_PTS = ", Number),
    ("captureEditBlurs", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_BLURS = ", Number),
    ("captureEditShapes", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_SHAPES = ", Number),
    ("captureEditTexts", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_TEXTS = ", Number),
    ("captureEditHoles", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_HOLES = ", Number),
    ("captureEditStroke1", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_PTS = ", Number),
    ("captureEditStroke2", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_PTS = ", Number),
    ("captureEditStroke3", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_PTS = ", Number),
    ("captureEditStroke4", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_PTS = ", Number),
    ("captureEditStroke5", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_PTS = ", Number),
    ("captureEditStroke6", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_PTS = ", Number),
    ("captureEditStroke7", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_PTS = ", Number),
    ("captureEditStroke8", "src/Service/CaptureEdit.luau", "CaptureEdit.MAX_PTS = ", Number),
    ("appFavorites", "src/Core/Support/AppIndex.luau", "AppIndex.MAX = { favorites = ", Number),
    ("appFolder", "src/Core/Support/AppIndex.luau", "AppIndex.WINDOW = ", Number),
    ("wifiSaved", "src/Core/Support/Links.luau", "Links.MAX = ", Number),
    ("wifiNear", "src/Core/Support/Links.luau", "Links.MAX = ", Number),
    ("vpns", "src/Core/Support/Links.luau", "Links.MAX = ", Number),
    ("routes", "src/Core/Support/Links.luau", "Links.MAX = ", Number),
    ("bluetoothSaved", "src/Core/Support/Links.luau", "Links.MAX = ", Number),
    ("bluetoothNear", "src/Core/Support/Links.luau", "Links.MAX = ", Number),
    ("streams", "src/Service/SoundMixer.luau", "local MAX_ROWS = ", Number),
    ("soundDevices", "src/Service/SoundDevices.luau", "SoundDevices.MAX_CARDS = ", Number),
    ("keyboardLayoutList", "src/Service/KeyboardInput.luau", "local PLACES = ", Number),
    ("keyboardVariantList", "src/Service/KeyboardInput.luau", "local PLACES = ", Number),
    ("keyboardRepeatDelayList", "src/Service/KeyboardInput.luau", "KeyboardInput.DELAYS = table.freeze({", Items),
    ("portholeViews", "src/Controller/Porthole.luau", "local SLOTS = ", Number),
    ("slots", "src/Controller/Workspaces.luau", "local SLOTS = ", Number),
    ("options", "src/Controller/DefaultApps.luau", "local OPTIONS_MAX = ", Number),
    ("fontList", "src/Controller/Fonts.luau", "local FONTS_MAX = ", Number),
    ("hits", "src/Controller/Search.luau", "local MAX_HITS = ", Number),
    ("sizeList", "src/Controller/Fonts.luau", "local SIZES = {", Rows),
    ("keyboardCapsLockList", "src/Service/KeyboardInput.luau", "KeyboardInput.CAPS = ", Rows),
    ("keyboardComposeList", "src/Service/KeyboardInput.luau", "KeyboardInput.COMPOSE = ", Rows),
    ("keyboardBacklightTimeoutList", "src/Service/KeyboardBacklight.luau", "KeyboardBacklight.TIMEOUTS = ", Rows),
    ("idleList", "src/Controller/Idle.luau", "local DELAYS = {", Items),
    ("chgList", "src/Controller/Battery.luau", "local LIMITS = {", Items),
    ("playerList", "src/Controller/Player.luau", "Player.MAX = ", Number),
    ("equalizerList", "src/Model/EqualizerPresets.luau", "EqualizerPresets.LIST = ", Rows),
    ("equalizerBands", "src/Model/EqualizerPresets.luau", "EqualizerPresets.FREQS = {", Items),
    ("screensSpots", "src/Core/Support/ScreenLayout.luau", "ScreenLayout.PLACES = ", Number),
    ("screensList", "src/Controller/Screens.luau", "local MAX_ROWS = ", Number),
    ("screensScaleList", "src/Core/Support/ScreenLayout.luau", "ScreenLayout.SCALES = table.freeze({", Items),
    ("screensTurnList", "src/Controller/Screens.luau", "local TURN_NAMES = table.freeze({", Items),
    ("toastSecsList", "src/Core/Support/Constants.luau", "Constants.TOAST_SECONDS = {", Items),
    ("themeImages", "src/Service/ThemeLibrary.luau", "ThemeLibrary.PER_PAGE = ", Number),
    ("themeSwatches", "src/Controller/Theme.luau", "local SWATCHES = ", Number),
];

/// The rule.
pub struct Caps;
crate::compares_files!(Caps);

/// The maximum copied in `text`, after `head`.
fn copied(text: &str, head: &str, count: Count) -> Option<usize> {
    match count {
        Number => number_after(text, "--", head)?.1.parse().ok(),
        Items => code_lines(text, "--").find_map(|(_, line)| {
            let inside = line.split_once(head)?.1.split_once('}')?.0;
            Some(inside.split(',').filter(|item| !item.trim().is_empty()).count())
        }),
        Rows => {
            let rows = code_lines(text, "--")
                .skip_while(|(_, line)| !line.starts_with(head))
                .skip(1)
                .take_while(|(_, line)| !line.starts_with(['}', ')']))
                .filter(|(_, line)| line.trim_start_matches(' ').starts_with('{'))
                .count();
            (rows > 0).then_some(rows)
        }
    }
}

/// The maximum of `model` (or list) in the scene `menu`, with its line.
fn declared(menu: &str, model: &str) -> Option<(usize, usize)> {
    ["model", "list"]
        .iter()
        .filter_map(|kind| number_after(menu, "//", &format!("{kind} {model} max ")))
        .min()
        .and_then(|(line, value)| Some((line, value.parse().ok()?)))
}

/// Reports the faults of the files.
fn compare(set: &mut Files<'_, '_>) {
    for (model, file, head, count) in CAPS {
        let scene = declared(set.text(MENU), model);
        let logic = copied(set.text(file), head, count);
        if scene.is_none() || scene.map(|(_, value)| value) != logic {
            let shown = |value: Option<usize>| value.map_or_else(|| "?".to_owned(), |value| value.to_string());
            let (line, value) = scene.map_or((1, None), |(line, value)| (line, Some(value)));
            set.report(MENU, line, format!("{model}: max {}, but {} in {file}", shown(value), shown(logic)));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::common::run_files;

    #[test]
    fn faulty_is_found() {
        let menu = "\n    model hits max 7 { }\n";
        let found = run_files(&Caps, &[(MENU, menu), ("src/Controller/Search.luau", "local MAX_HITS = 6\n")]);
        assert!(
            found.contains(&"menu.plm:2: hits: max 7, but 6 in src/Controller/Search.luau".to_owned()),
            "{found:?}"
        );
        assert!(
            found.contains(&"menu.plm:1: slots: max ?, but ? in src/Controller/Workspaces.luau".to_owned()),
            "{found:?}"
        );
    }

    #[test]
    fn correct_is_silent() {
        let menu = "    model hits max 6 { }\n    model idleList max 3 { }\n    model sizeList max 2 { }\n";
        let files = [
            (MENU, menu),
            ("src/Controller/Search.luau", "local MAX_HITS = 6   -- 7\n"),
            ("src/Controller/Idle.luau", "local DELAYS = { 1, 2, 5, }\n"),
            (
                "src/Controller/Fonts.luau",
                "local SIZES = {\n    { scale = 1 },\n    { scale = 2 },\n}\n    { scale = 3 }\n",
            ),
        ];
        let found = run_files(&Caps, &files);
        for model in ["hits", "idleList", "sizeList"] {
            assert!(!found.iter().any(|line| line.contains(&format!(" {model}:"))), "{found:?}");
        }
    }
}
