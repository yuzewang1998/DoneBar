#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-only
set -eu
cd "${0:A:h}"
repo=$PWD
suite="${1:-core}"
case "$suite" in
    core|watch|ui|all) ;;
    *) echo 'Usage: ./test.sh [core|watch|ui|all]' >&2; exit 2 ;;
esac
sandbox=$(mktemp -d "${TMPDIR:-/tmp}/donebar-tests.XXXXXXXX")
trap 'cd "$repo"; /bin/rm -rf -- "$sandbox"' EXIT
export TMPDIR="$sandbox/"
unset CODEX_HOME
if [[ "$suite" != ui ]]; then
    swiftc Monitor.swift Tests.swift -o "$sandbox/tests"
    "$sandbox/tests"
    if [[ "$suite" == watch || "$suite" == all ]]; then
        for mode in watch gravity-wait claude-watch question-latency local-latency latency; do
            "$sandbox/tests" "--$mode" > "$sandbox/$mode.log" || {
                cat "$sandbox/$mode.log"
                exit 1
            }
            tail -n 1 "$sandbox/$mode.log"
        done
    fi
fi
if [[ "$suite" == ui || "$suite" == all ]]; then
    swiftc -target arm64-apple-macos14 -D PREVIEW "$repo/Monitor.swift" "$repo/SoundPack.swift" "$repo/DoneBar.swift" -o "$sandbox/ui"
    mkdir "$sandbox/work"
    cd "$sandbox"
    ./ui --real-expiry
fi
