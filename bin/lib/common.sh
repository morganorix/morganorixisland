# Shared by the bin/ scripts, loaded without `dirname` (reduced PATH). Set DIE_PREFIX before `die`.
# die CODE MESSAGE: prefix and message on stderr, exit CODE. r FILE: 1st line, nothing if unreadable.
die() { printf '%s\n' "$DIE_PREFIX$2" >&2; exit "$1"; }
r() { head -n 1 "$1" 2>/dev/null; }
# find_engine: $engine, the pleamar program (given by bin/engine), and $wrapper, bin/nothp (without huge
# pages) as an absolute path, or ''. Call it before any `cd`. No engine: `pleamar`, whose launch fails.
find_engine() {
    bin=$(cd "${0%/*}" && pwd)
    engine=$("$bin/engine")
    [ -n "$engine" ] || engine=pleamar
    wrapper=$bin/nothp
    [ -x "$wrapper" ] || wrapper=
}
# share_data SCENE: the data folder of SCENE points to the menu's one (colors, font, language).
share_data() {
    data=${XDG_DATA_HOME:-$HOME/.local/share}/pleamar
    [ -e "$data/$1" ] || [ -L "$data/$1" ] || { mkdir -p "$data" && ln -s menu "$data/$1"; }
}
