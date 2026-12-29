-- What the pleamar menu needs from Hyprland. Load it from hyprland.lua, by its absolute path:
--   dofile(os.getenv("HOME") .. "/path/to/menu/share/hypr/pleamar.lua")
-- No hl.timer at load time: `Hyprland --verify-config` crashes on it.

-- One shell word holding `text` as is.
local function quote(text)
    return "'" .. text:gsub("'", "'\\''") .. "'"
end

-- Folder of the menu holding `path`, a path of this file (with its final "/"), or nil.
local function menuFolder(path)
    local folder = path:match("^(.*)share/hypr/pleamar%.lua$")
    if folder == "" then folder = "./" end
    local engineScript = folder and io.open(folder .. "bin/engine")
    if not engineScript then return nil end
    engineScript:close()
    return folder
end

-- Path of this file as loaded; only a link to it under another name asks for the real file.
local SOURCE = debug.getinfo(1, "S").source:sub(2)
local MENU_DIR = menuFolder(SOURCE)
if not MENU_DIR then
    local pipe = io.popen("readlink -f -- " .. quote(SOURCE))
    if pipe then
        MENU_DIR = menuFolder((pipe:read("a"):gsub("\n$", "")))
        pipe:close()
    end
end
if not MENU_DIR then
    error("pleamar.lua: menu folder not found from " .. SOURCE
        .. " — in hyprland.lua, load <menu>/share/hypr/pleamar.lua by its absolute path (a link to it works, a copy does not)", 0)
end

local exec = hl.dsp.exec_cmd

-- Binds every { key, dispatcher } of a list with the same options.
local function bindAll(binds, options)
    for _, bind in ipairs(binds) do
        hl.bind(bind[1], bind[2], options)
    end
end

-- Path of the engine, asked to bin/engine each time a command runs.
local engine = '"$(' .. quote(MENU_DIR .. "bin/engine") .. ')"'

-- Shell command that sends `arguments` to the running menu.
local function say(arguments)
    return engine .. " --say menu " .. arguments
end

-- Background color of the menu theme ("bg" of its palette), shown while nothing is drawn.
local function themeBackground()
    -- Same data folder as the engine: XDG_DATA_HOME, else ~/.local/share.
    local data = os.getenv("XDG_DATA_HOME")
    if not data or data == "" then data = os.getenv("HOME") .. "/.local/share" end
    local file = io.open(data .. "/pleamar/menu/palette.json")
    local palette = file and file:read("a") or ""
    if file then file:close() end
    return "rgb(" .. (palette:match('"bg"%s*:%s*"#(%x%x%x%x%x%x)"') or "101418") .. ")"
end

hl.config({
    misc = {
        background_color = themeBackground(),
        lockdead_screen_delay = 5000, -- the lock has 5 s for its first frame before Hyprland's fallback page
        allow_session_lock_restore = true, -- a lock started again after a crash takes the screen back (bin/lock)
    },
})

-- First the loading curtain, then the lock screen: the rest starts once the screen is locked, or after 12 s,
-- so that the desktop is not seen before. Then the wallpaper (awww, last one set without transition, as soon
-- as the daemon answers) and the menu, without huge pages and with immediate purge of mimalloc: less RAM.
local startup = "cd " .. quote(MENU_DIR) .. " && bin/curtain bin/lock --wait; export MIMALLOC_PURGE_DELAY=0; "
    .. "awww-daemon & (until awww query >/dev/null 2>&1; do sleep 0.1; done; "
    .. "[ -f ~/Pictures/.current/current.png ] && awww img ~/Pictures/.current/current.png --transition-type none) & "
    .. 'exec bin/nothp "$(bin/engine)" --scene menu.plm --answer-as menu --no-hud'

hl.on("hyprland.start", function()
    hl.exec_cmd("sh -c " .. quote(startup))
end)

-- Menu: closed, opens the panel with the keyboard in the field; open, closes it.
hl.bind("SUPER + SPACE", exec(say("'emit summon'")))
-- Screen page (Super + P, sent by Fn + F8 on some laptops): menu closed, opens it there; open, closes it.
hl.bind("SUPER + P", exec('if [ "$(' .. say("'get open'") .. ')" = true ]; then ' .. say("'emit collapse'")
    .. "; else " .. say("'fact bar true' 'fact open true' 'fact by_key true' 'fact view display'") .. "; fi"))

-- Screenshots by the menu: Ctrl+Shift+3 area, 4 window, 5 whole screen (key codes 12, 13, 14).
for i = 0, 2 do
    hl.bind("CTRL + SHIFT + code:" .. (12 + i), exec(say("'emit capture_shot " .. i .. "'")))
end
-- Videos by the menu: Ctrl+Shift+6 area, 7 window, 8 whole screen (key codes 15, 16, 17);
-- while recording, any of them stops it.
for i = 0, 2 do
    hl.bind("CTRL + SHIFT + code:" .. (15 + i), exec(say("'emit capture_record " .. i .. "'")))
end

-- Media keys (volume, screen and keyboard brightness): script of the menu, which opens the matching page.
local function osd(arguments)
    return exec(quote(MENU_DIR .. "bin/media-key") .. " " .. arguments)
end

-- Volume: slides while the key is held (the script does the holding), stops on release.
bindAll({
    { "XF86AudioRaiseVolume", osd("volume +5%") },
    { "XF86AudioLowerVolume", osd("volume 5%-") },
}, { locked = true })
bindAll({
    { "XF86AudioRaiseVolume", osd("volume stop") },
    { "XF86AudioLowerVolume", osd("volume stop") },
}, { locked = true, release = true })

bindAll({
    { "XF86MonBrightnessUp", osd("brightness +5%") },
    { "XF86MonBrightnessDown", osd("brightness 5%-") },
    { "XF86KbdBrightnessUp", osd("keyboard 10+") },
    { "XF86KbdBrightnessDown", osd("keyboard 10-") },
}, { locked = true, repeating = true })

bindAll({
    { "XF86AudioMute", osd("mute toggle") },
    { "XF86AudioMicMute", osd("microphone_mute toggle") },
}, { locked = true })

-- Settings chosen in the menu (keyboard, screens), files written by the menu; absent: nothing.
pcall(dofile, os.getenv("HOME") .. "/.config/hypr/menu-keyboard.lua")
pcall(dofile, os.getenv("HOME") .. "/.config/hypr/menu-monitors.lua")
