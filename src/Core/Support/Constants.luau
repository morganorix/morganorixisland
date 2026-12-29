--!strict
-- Constants shared by several features and services, outside class logic (no state).

local Constants = {}

Constants.VIDEO_NAME = "capture.mp4"   -- film waiting in the folder of bin/capture (its VIDEO)

-- Media keys: `peek n` numbers, Sound, Display or Keyboard page.
Constants.PEEK = { sound = 0, display = 1, keyboard = 2 }

Constants.EXIT_MISSING = 3             -- exit code of a bin/ script whose hardware or program is missing
Constants.SESSION_CMD = "bin/session"   -- poweroff | reboot | suspend | lock

-- Longest wait for a first answer (Feature:await), in ms.
Constants.AWAIT_MS = 10000

-- Grey elements of an awaited list: count without a saved one, and most ever drawn (WAIT_SLOTS, Waiting.plm).
Constants.WAIT_COUNT_DEFAULT = 2
Constants.WAIT_COUNT_MAX = 4

-- Delay between two items of a one-by-one arrival (Feature:deal), in ms.
Constants.DEAL_MS = 40

-- Slider delay, in ms.
Constants.STEP_MS = 50

-- Notification bubble: proposed durations in seconds (0: until closed), rank of the default one (5 s),
-- and countdown step in ms (time does not run during a pause).
Constants.TOAST_SECONDS = { 3, 5, 8, 10, 15, 30, 0 }
Constants.TOAST_DEFAULT = 2
Constants.TOAST_TICK_MS = 100

-- Password prompt (Controller/Polkit): the answer of bin/auth-tries is awaited at most POLKIT_OK_WAIT_MS at the
-- end of the request, then the success bubble stays POLKIT_OK_MS, in ms.
Constants.POLKIT_OK_WAIT_MS = 1000
Constants.POLKIT_OK_MS = 1200
-- Default remaining tries (fact polkitLeft, menu.plm), restored with the other facts of the closed bubble.
Constants.POLKIT_LEFT = 3

-- Lock screen (Controller/Lock): right password to release of the lock, in ms, the time of the opening
-- animation (Service/OpeningMotion); under reduced motion, the time for the photo to brighten.
Constants.LOCK_OPENING_MS = 3670
Constants.LOCK_OPENING_REDUCED_MS = 300
-- Moment of the opening when the formed bar leaves for the top: the entrance, which replays the opening
-- backwards, never tells an older age to the view.
Constants.LOCK_OPENING_RISE_MS = 2150

-- Entrance of the lock screen (Service/EntranceMotion), at most 2.6 s from the first image to the last button
-- in place: wait of the photo at most, fade of the capture, bar to bubble, delay between two session buttons,
-- time for a button to settle, in ms; number of session buttons.
Constants.LOCK_ENTRANCE_PHOTO_MS = 400
Constants.LOCK_ENTRANCE_FADE_MS = 250
Constants.LOCK_ENTRANCE_MORPH_MS = 1250
Constants.LOCK_ENTRANCE_EDGE_FROM_MS = 800   -- the dark edges start, counted from the start of the transformation
Constants.LOCK_ENTRANCE_EDGE_MS = 700
Constants.LOCK_ENTRANCE_BUTTON_MS = 80
Constants.LOCK_ENTRANCE_SETTLE_MS = 500
Constants.LOCK_BUTTONS = 3
-- variable by which bin/lock names the image of the screen taken before locking
Constants.LOCK_ENTRANCE_VARIABLE = "PLEAMAR_LOCK_ENTRANCE"
-- variable by which bin/curtain says that a curtain hides the screen until the lock shows
Constants.LOCK_CURTAIN_VARIABLE = "PLEAMAR_LOCK_CURTAIN"

return Constants
