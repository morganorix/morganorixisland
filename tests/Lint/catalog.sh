#!/bin/bash
# View catalog: each component of the libraries (Theme, Component, Widget), its signature
# and the comment above it, taken from the code (only source). Output on stdout;
# `--write` rewrites src/View/CATALOG.md. The pleamar-lint rule `catalog` checks the file is up to date.
set -u
export LC_ALL=C.UTF-8
cd "$(dirname "$0")/../.." || exit 2
V=src/View
gen() {
    echo "# View catalogue (generated: tests/Lint/catalog.sh --write; do not edit)"
    echo
    echo "Before writing an interface element: search here. A similar need = one more parameter on"
    echo "what exists, never a copy. Layers: Theme (tokens, Type, Icons, Motion = only"
    echo "place of springs and effects) → Component (generic) → Widget (specific to a screen) → Page,"
    echo "Layout (they assemble, the only ones to read the scene state)."
    for f in $V/Theme/*.plm $V/Component/*.plm $V/Widget/*.plm; do
        grep -qE '^\s*component ' "$f" || continue
        echo
        echo "## \`$f\`"
        sed -n '1{s@^// *@@;p}' "$f" | sed 's/^/_/;s/$/_/'
        echo
        awk '
            /^\s*\/\/ / { l = $0; sub(/^\s*\/\/ +/, "", l); c = (c == "" ? l : c " " l); next }
            /^\s*let / || /^\s*$/ { next }                       # a let between the comment and the component
            /^\s*component / {
                s = $0; sub(/^\s*component +/, "", s); sub(/ *\{ *$/, "", s)
                while (s ~ /,$/ && (getline nxt) > 0) { sub(/^\s+/, "", nxt); sub(/ *\{ *$/, "", nxt); s = s " " nxt }
                n = s; sub(/\(.*/, "", n); a = substr(s, length(n) + 1)
                printf "- **%s**`%s`%s\n", n, a, (c == "" ? "" : " — " c)
            }
            { c = "" }' "$f"
    done
}
if [ "${1:-}" = --write ]; then gen > $V/CATALOG.md; else gen; fi
