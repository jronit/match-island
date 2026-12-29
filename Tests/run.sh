#!/bin/bash
# Builds the app, then runs every check. Pass suite names to run only those, such as: Tests/run.sh IslandTests
# Pictures of every state go to .build/tests/pictures.
cd "$(dirname "$0")/.." || exit 1
out="$PWD/.build/tests"; helper="$PWD/dist/Build.noindex/Match Island.app/Contents/MacOS/island"
suites=("$@"); [ $# = 0 ] && suites=(CoreTests SettingsTests IslandTests HoverTests ShelfTests GameTests AgentTests Renders)
if [ ! -f Tests/Fixtures/epl.json ]; then
    echo "No saved ESPN games in Tests/Fixtures, so GameTests won't run."
    kept=(); for suite in "${suites[@]}"; do [ "$suite" = GameTests ] || kept+=("$suite"); done; suites=("${kept[@]}")
fi
mkdir -p "$out/pictures" "$out/games"
if [ -n "$(find Sources Helper Resources build.sh -newer "$helper" 2>&1 | head -1)" ]; then
    ./build.sh > "$out/build.log" 2>&1 || { grep error: "$out/build.log"; exit 1; }
fi

compile() {
    python3 Tests/relax.py "$1" "$out/$1" || { rm -f "$out/$1.bin"; return 1; }
    # Nothing to compile if neither the app nor this suite changed.
    local sum; sum=$(cat "$out/$1"/*.swift | shasum)
    [ -f "$out/$1.bin" ] && [ "$(cat "$out/$1.sum" 2>/dev/null)" = "$sum" ] && return
    rm -f "$out/$1.bin" "$out/$1.sum"
    xcrun swiftc -Onone -wmo -num-threads 2 -target "$(uname -m)-apple-macos14.0" \
        -module-name MatchIsland "$out/$1"/*.swift -o "$out/$1.bin" > "$out/$1.log" 2>&1 || { grep error: "$out/$1.log"; return 1; }
    echo "$sum" > "$out/$1.sum"
}
for suite in "${suites[@]}"; do compile "$suite" & done; wait

parts() { for i in 0 1 2 3; do "$out/$1.bin" "${@:2}" $i & done; wait; }
check() {
    case $1 in
        CoreTests) "$out/$1.bin" "$helper" ;;
        AgentTests) "$out/$1.bin" "$out" "$helper" ;;
        ShelfTests) rm -rf "$out/shelf" "$out/shelf-cache"; "$out/$1.bin" "$out/shelf" ;;
        GameTests) parts "$1" "$PWD/Tests/Fixtures" "$out/games" ;;
        Renders) rm -f "$out/pictures"/*.png; parts "$1" "$out/pictures" ;;
        *) "$out/$1.bin" ;;
    esac 2>&1 | grep -v IMK > "$out/$1.txt"
}
passed() {
    [ "$1" = Renders ] && { ls "$out/pictures"/*.png > /dev/null 2>&1; return; }
    grep -qE 'failures:? 0$' "$out/$1.txt" && ! grep -q '^FAIL' "$out/$1.txt"
}

# Pictures and saved games keep the processor busy, and the rest time real alerts, so those wait their turn.
for suite in "${suites[@]}"; do case $suite in Renders|GameTests) [ -f "$out/$suite.bin" ] && check "$suite" ;; esac; done
for suite in "${suites[@]}"; do case $suite in Renders|GameTests) ;; *) [ -f "$out/$suite.bin" ] && check "$suite" & ;; esac; done; wait

status=0
for suite in "${suites[@]}"; do
    [ -f "$out/$suite.bin" ] || { echo "$suite: didn't compile"; status=1; continue; }
    note=""
    # The suites share the real mouse and clock, so a failure gets one more try on its own.
    if ! passed "$suite"; then
        grep '^FAIL' "$out/$suite.txt" | sed "s/^/$suite, first try: /"
        check "$suite"; note=" on the second try"
    fi
    if [ "$suite" = Renders ] && passed Renders; then echo "Renders: $(ls "$out/pictures" | wc -l | tr -d ' ') pictures"
    elif passed "$suite"; then echo "$suite: $(grep -c '^pass' "$out/$suite.txt") passed$note"
    else grep -E '^FAIL|Fatal' "$out/$suite.txt"; echo "$suite: FAILED"; status=1; fi
done
exit $status
