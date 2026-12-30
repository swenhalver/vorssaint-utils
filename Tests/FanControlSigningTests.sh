#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Vorssaint

# Checks which signatures Fan Control and its root helper accept from each
# other. Only throwaway copies of a tiny probe are signed; the helper itself is
# never registered or started.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'command rm -rf "$work"' EXIT

app=com.vorssaint.utils
helper=$app.fan-control
identity="Vorssaint Utils Signing"
cat > "$work/main.swift" <<'SWIFT'
print(FanControlIdentifiers.appCodeRequirement)
print(FanControlIdentifiers.helperCodeRequirement)
SWIFT

build() {
    local output=$1; shift
    swiftc -Onone "$@" Sources/Vorssaint/Services/FanControl/FanControlSupport.swift \
        Sources/Vorssaint/Services/FanControl/FanControlXPC.swift \
        Sources/Vorssaint/Services/SystemMonitor/SMCClient.swift \
        Sources/Vorssaint/Services/Metrics/TemperatureSensorSelector.swift "$work/main.swift" -o "$output"
}
sign() { /usr/bin/codesign --force --identifier "$2" --sign "$3" "$1" 2>/dev/null; }
accepts() { /usr/bin/codesign --verify --strict -R="$2" "$1" 2>/dev/null; }
fail() { print -u2 "✗ fan control signing: $1"; exit 1; }

# Without the local signing flag, the team ID stays required.
build "$work/official"
sign "$work/official" "$app" -
requirements=("${(@f)$("$work/official")}")
[[ "$requirements[1]" == "anchor apple generic and certificate leaf[subject.OU] = \"3D485NHW29\" and identifier \"$app\"" ]] \
    || fail "an official build changed the app requirement"
[[ "$requirements[2]" == "anchor apple generic and certificate leaf[subject.OU] = \"3D485NHW29\" and identifier \"$helper\"" ]] \
    || fail "an official build changed the helper requirement"

# An ad-hoc signature has no certificate to pin, so nothing is accepted.
build "$work/local" -D VORSSAINT_LOCAL_SIGNING
sign "$work/local" "$app" -
requirements=("${(@f)$("$work/local")}")
for requirement in "$requirements[@]"; do
    [[ "$requirement" == *'certificate leaf = H"0000000000000000000000000000000000000000"' ]] \
        || fail "an ad-hoc build produced a usable requirement"
done
accepts "$work/local" "$requirements[1]" && fail "an ad-hoc signature was accepted"

# With the local identity, only that certificate and the right identifier pass.
if sign "$work/local" "$app" "$identity"; then
    requirements=("${(@f)$("$work/local")}")
    cp "$work/local" "$work/helper"
    sign "$work/helper" "$helper" "$identity"
    [[ "$("$work/helper")" == "${(F)requirements}" ]] || fail "app and helper disagree on the certificate"
    accepts "$work/local" "$requirements[1]" || fail "the locally signed app was refused"
    accepts "$work/helper" "$requirements[2]" || fail "the locally signed helper was refused"
    accepts "$work/helper" "$requirements[1]" && fail "another identifier passed as the app"
    accepts "$work/local" "$requirements[2]" && fail "another identifier passed as the helper"
    sign "$work/helper" "$app" -
    accepts "$work/helper" "$requirements[1]" && fail "an ad-hoc copy passed as the app"
else
    print '  (local signing identity unavailable; certificate checks skipped)'
fi
print 'FAN CONTROL SIGNING TESTS OK'
