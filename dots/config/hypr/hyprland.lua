-- Hyprland configuration (Lua, Hyprland >= 0.57). https://wiki.hypr.land/configuring/
-- Installed by pleamar-dots. Put your own settings in ~/.config/hypr/local.lua: it is read last
-- and the installer never touches it.

local HOME = os.getenv("HOME")
local INSTALL_DIR = HOME .. "/.local/share/pleamar-dots"

local exec = hl.dsp.exec_cmd

-- Binds every { key, dispatcher } of a list with the same options.
local function bindAll(binds, options)
    for _, bind in ipairs(binds) do
        hl.bind(bind[1], bind[2], options)
    end
end


---- ENVIRONMENT ----

-- The engine (and matugen, when built by the installer) lives in the folder of the dots:
-- first in PATH, so that another pleamar on the system is not taken instead.
local path = os.getenv("PATH") or "/usr/local/bin:/usr/bin:/bin"
if not (":" .. path .. ":"):find(":" .. INSTALL_DIR .. "/bin:", 1, true) then
    hl.env("PATH", INSTALL_DIR .. "/bin:" .. path)
end
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.env("WEBKIT_DISABLE_COMPOSITING_MODE", "1") -- WebKitGTK and GTK 4 windows under Wayland


---- AUTOSTART ----

-- Audio is started here because runit has no user services. The menu starts itself (pleamar.lua, below).
hl.on("hyprland.start", function()
    hl.exec_cmd("dbus-update-activation-environment --all")
    for _, daemon in ipairs({ "pipewire", "wireplumber", "pipewire-pulse" }) do
        hl.exec_cmd("sh -c 'pgrep -u \"$(id -u)\" -x " .. daemon .. " >/dev/null || exec " .. daemon .. "'")
    end
end)


---- LOOK AND FEEL ----

hl.config({
    general = {
        gaps_in                 = 5,
        gaps_out                = 5,
        border_size             = 0,
        resize_on_border        = true, -- drag the edge of a window to resize it, without a key
        extend_border_grab_area = 15,   -- grab area outside the window, since the border is 0 px wide
        layout                  = "dwindle",
    },

    decoration = {
        rounding       = 5,
        rounding_power = 5,
        shadow = { enabled = true, range = 4, render_power = 3, color = 0xee1a1a1a },
        blur   = { enabled = true, size = 3, passes = 1, vibrancy = 0.1696 },
    },

    dwindle = { preserve_split = true },
    master  = { new_status = "master" },

    misc = {
        force_default_wallpaper  = 0,
        disable_hyprland_logo    = true,
        disable_splash_rendering = true,
    },

    input = {
        kb_layout = "@KB_LAYOUT@", -- layout of the system, read by the installer; the menu can change it
        touchpad  = { natural_scroll = true },
    },
})

-- Bézier curves: name = { x0, y0, x1, y1 }
local curves = {
    easeOutQuint = { 0.23, 1,   0.32, 1 },
    linear       = { 0,    0,   1,    1 },
    almostLinear = { 0.5,  0.5, 0.75, 1 },
    quick        = { 0.15, 0,   0.1,  1 },
}

for name, p in pairs(curves) do
    hl.curve(name, { type = "bezier", points = { { p[1], p[2] }, { p[3], p[4] } } })
end

-- Animations: { leaf, speed (tenths of a second), curve, style? }
local animations = {
    { "global",        10,   "default" },
    { "windows",       4.79, "easeOutQuint" },
    { "windowsIn",     4.1,  "easeOutQuint", "popin 87%" },
    { "windowsOut",    1.49, "linear",       "popin 87%" },
    { "fadeIn",        1.73, "almostLinear" },
    { "fadeOut",       1.46, "almostLinear" },
    { "fade",          3.03, "quick" },
    { "layers",        3.81, "easeOutQuint" },
    { "layersIn",      4,    "easeOutQuint", "fade" },
    { "layersOut",     1.5,  "linear",       "fade" },
    { "fadeLayersIn",  1.79, "almostLinear" },
    { "fadeLayersOut", 1.39, "almostLinear" },
    { "workspaces",    1.94, "almostLinear", "fade" },
    { "workspacesIn",  1.21, "almostLinear", "fade" },
    { "workspacesOut", 1.94, "almostLinear", "fade" },
    { "zoomFactor",    7,    "quick" },
}

for _, a in ipairs(animations) do
    hl.animation({ leaf = a[1], enabled = true, speed = a[2], bezier = a[3], style = a[4] })
end


---- WINDOWS AND WORKSPACES ----

hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })

local mainMod = "SUPER"
local function mod(key)      return mainMod .. " + " .. key end
local function modShift(key) return mainMod .. " + SHIFT + " .. key end

bindAll({
    { mod("TAB"),        exec("foot") },
    { mod("E"),          exec("xdg-open ~") }, -- default file manager, chosen in the menu
    { mod("Q"),          hl.dsp.window.close() },
    { mod("V"),          hl.dsp.window.float({ action = "toggle" }) },
    { mod("J"),          hl.dsp.layout("togglesplit") },
    { mod("M"),          exec("hyprctl dispatch 'hl.dsp.exit()'") },
    { mod("S"),          hl.dsp.workspace.toggle_special("magic") },
    { modShift("S"),     hl.dsp.window.move({ workspace = "special:magic" }) },
    { mod("mouse_down"), hl.dsp.focus({ workspace = "e+1" }) },
    { mod("mouse_up"),   hl.dsp.focus({ workspace = "e-1" }) },
})

for _, direction in ipairs({ "left", "right", "up", "down" }) do
    hl.bind(mod(direction), hl.dsp.focus({ direction = direction }))
    hl.bind(modShift(direction), hl.dsp.window.move({ direction = direction, group_aware = true }))
end

-- Super + Alt + arrows: resizes the active window, repeated while held.
local RESIZE_STEP = 40
for direction, d in pairs({ left = { -1, 0 }, right = { 1, 0 }, up = { 0, -1 }, down = { 0, 1 } }) do
    hl.bind(mainMod .. " + ALT + " .. direction,
        hl.dsp.window.resize({ x = d[1] * RESIZE_STEP, y = d[2] * RESIZE_STEP, relative = true }),
        { repeating = true })
end

-- Workspaces 1 to 5 by key code (10 to 14): the first five keys of the number row on any layout.
for i = 1, 5 do
    local key = "code:" .. (9 + i)
    hl.bind(mod(key), hl.dsp.focus({ workspace = i }))
    hl.bind(modShift(key), hl.dsp.window.move({ workspace = i }))
end

hl.bind(mod("mouse:272"), hl.dsp.window.drag(), { mouse = true })
hl.bind(mod("mouse:273"), hl.dsp.window.resize(), { mouse = true })

bindAll({
    { "XF86AudioNext",  exec("playerctl next") },
    { "XF86AudioPause", exec("playerctl play-pause") },
    { "XF86AudioPlay",  exec("playerctl play-pause") },
    { "XF86AudioPrev",  exec("playerctl previous") },
}, { locked = true })

-- "Maximize" button of the applications: switches the window between floating and tiled instead.
hl.on("window.fullscreen", function(w)
    if not w or w.fullscreen ~= 1 then return end -- 1 = maximized; real full screen (2) is left alone
    local target = "address:" .. w.address
    hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 0, client = 0, window = target }))
    hl.dispatch(hl.dsp.window.float({ action = "toggle", window = target }))
    local after = hl.get_window(target)
    if after and after.floating then hl.dispatch(hl.dsp.window.center({ window = target })) end
end)

hl.window_rule({ -- drag and drop with XWayland
    name  = "fix-xwayland-drags",
    match = { class = "^$", title = "^$", xwayland = true, float = true, fullscreen = false, pin = false },
    no_focus = true,
})


---- MENU AND PERSONAL SETTINGS ----

-- Menu, lock screen, their keys, and the keyboard and screen settings chosen in the menu.
-- If it cannot be loaded, everything above keeps working and Hyprland shows the reason.
local isMenuLoaded, reason = pcall(dofile, INSTALL_DIR .. "/menu/share/hypr/pleamar.lua")

local personal = HOME .. "/.config/hypr/local.lua"
local file = io.open(personal)
if file then
    file:close()
    dofile(personal)
end

if not isMenuLoaded then error("pleamar menu not loaded: " .. tostring(reason)) end
