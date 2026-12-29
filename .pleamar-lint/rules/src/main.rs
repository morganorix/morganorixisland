//! Project rules of the menu, run by `pleamar-lint`.

mod common;
mod rules;

use pleamar_lint::project::{kind, main as run};
use rules::*;
use std::process::ExitCode;

fn main() -> ExitCode {
    run(&[
        kind::<battery_threshold::BatteryThreshold>("battery-threshold"),
        kind::<bounce_return::BounceReturn>("bounce-return"),
        kind::<capitals::Capitals>("capitals"),
        kind::<caps::Caps>("caps"),
        kind::<caps_declared::CapsDeclared>("caps-declared"),
        kind::<catalog::Catalog>("catalog"),
        kind::<content_order::ContentOrder>("content-order"),
        kind::<controller_class::ControllerClass>("controller-class"),
        kind::<folder_icons::FolderIcons>("folder-icons"),
        kind::<key_prefix::KeyPrefix>("key-prefix"),
        kind::<link_fields::LinkFields>("link-fields"),
        kind::<media_peek::MediaPeek>("media-peek"),
        kind::<model_fields::ModelFields>("model-fields"),
        kind::<bin_events::BinEvents>("bin-events"),
        kind::<navigation_rows::NavigationRows>("navigation-rows"),
        kind::<page_file::PageFile>("page-file"),
        kind::<panel_fit::PanelFit>("panel-fit"),
        kind::<player_tick::PlayerTick>("player-tick"),
        kind::<restraint::Restraint>("restraint"),
        kind::<scene_events::SceneEvents>("scene-events"),
        kind::<scene_state::SceneState>("scene-state"),
        kind::<scene_translations::SceneTranslations>("scene-translations"),
        kind::<settings_tree::SettingsTree>("settings-tree"),
        kind::<text_roles::TextRoles>("text-roles"),
    ])
}
