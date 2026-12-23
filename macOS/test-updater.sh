#!/bin/bash
set -euo pipefail

# Always compile the helper. GUI tests require a logged-in graphical session.
# All bundles are disposable fixtures.
here="$(cd "$(dirname "$0")" && pwd)"
fixture="$(mktemp -d)"
cleanup() {
    # Restrict process cleanup to the unique temporary fixture executables.
    pkill -TERM -f "^$fixture/[^/]*/installed/Fixture.app/Contents/MacOS/Fixture" || true
    pkill -TERM -f "^$fixture/[^/]*/download/updater" || true
    rm -rf "$fixture"
}
trap cleanup EXIT
swiftc -swift-version 5 -target "$(uname -m)-apple-macos13.0" "$here/DeskFoundryUpdater.swift" -o "$fixture/updater"

if [[ "$(stat -f '%Su' /dev/console)" != "$(id -un)" ]] ||
    ! launchctl print "gui/$(id -u)" >/dev/null 2>&1; then
    echo "Swift helper compiled; skipping GUI fixtures without a graphical login session."
    exit 0
fi

cat > "$fixture/fixture.swift" <<'SWIFT'
import AppKit
import Foundation

let args = CommandLine.arguments
func argument(_ key: String) -> String? {
    guard let index = args.firstIndex(of: key), index + 1 < args.count else { return nil }
    return args[index + 1]
}
if let pidFile = argument("--fixture-pid") {
    try! Data(String(ProcessInfo.processInfo.processIdentifier).utf8).write(to: URL(fileURLWithPath: pidFile))
}
if Bundle.main.object(forInfoDictionaryKey: "FixtureAcknowledges") as? Bool == true,
   let path = argument("--deskfoundry-update-ack"),
   let token = argument("--deskfoundry-update-token") {
    try! Data(token.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
}
NSApplication.shared.setActivationPolicy(.accessory)
if Bundle.main.object(forInfoDictionaryKey: "FixtureExits") as? Bool == true,
   argument("--deskfoundry-update-ack") != nil {
    exit(2)
}
NSApplication.shared.run()
SWIFT
swiftc -swift-version 5 -target "$(uname -m)-apple-macos13.0" "$fixture/fixture.swift" -o "$fixture/fixture-bin"

make_app() {
    local app="$1" bundle_id="$2" version="$3" ack="$4" exits="${5:-false}"
    mkdir -p "$app/Contents/MacOS"
    cp "$fixture/fixture-bin" "$app/Contents/MacOS/Fixture"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle_id</string>
<key>CFBundleExecutable</key><string>Fixture</string>
<key>CFBundleName</key><string>DeskFoundry Fixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
<key>FixtureAcknowledges</key><$ack/>
<key>FixtureExits</key><$exits/>
</dict></plist>
PLIST
    codesign --force --sign - "$app"
}

wait_file() {
    local path="$1"
    for _ in {1..100}; do
        [[ -f "$path" ]] && return 0
        sleep 0.1
    done
    return 1
}

run_case() {
    local scenario="$1" ack="$2" expected_version="$3" expected_status="$4" exits="${5:-false}"
    local dir="$fixture/$scenario"
    mkdir -p "$dir/installed" "$dir/download"
    local current="$dir/installed/Fixture.app"
    local candidate="$dir/download/Fixture.app"
    local id="com.deskfoundry.fixture.$(uuidgen | tr '[:upper:]' '[:lower:]')"
    make_app "$current" "$id" 1.0.0 true
    make_app "$candidate" "$id" 2.0.0 "$ack" "$exits"
    open -n -a "$current" --args --fixture-pid "$dir/pid"
    wait_file "$dir/pid"
    local parent="$(cat "$dir/pid")"
    local token="$(uuidgen)"
    cp "$fixture/updater" "$dir/download/updater"
    "$dir/download/updater" install --current-app "$current" --candidate-app "$candidate" \
        --parent-pid "$parent" --bundle-id "$id" --version 2.0.0 \
        --token "$token" --ready-file "$dir/download/ready" \
        --proceed-file "$dir/download/proceed" >"$dir/log" 2>&1 &
    local updater=$!
    if ! wait_file "$dir/download/ready"; then
        cat "$dir/log"
        kill "$parent" 2>/dev/null || true
        wait "$updater" || true
        exit 1
    fi
    [[ "$(cat "$dir/download/ready")" == "$token" ]]
    if [[ "$scenario" == cancelled ]]; then
        rm -rf "$dir/download"
    else
        if [[ "$scenario" != unconfirmed ]]; then
            printf '%s' "$token" > "$dir/download/proceed"
        fi
        kill "$parent"
    fi
    local status=0
    wait "$updater" || status=$?
    if [[ "$scenario" == cancelled ]]; then
        kill -0 "$parent"
        kill "$parent"
    fi
    [[ ! -e "$dir/download/ready" ]]
    [[ ! -e "$dir/download/proceed" ]]
    cat "$dir/log"
    local actual_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$current/Contents/Info.plist")"
    # Fixture process only, uniquely identified by its executable within this temporary directory.
    pkill -TERM -f "^$current/Contents/MacOS/Fixture" || true
    [[ "$actual_version" == "$expected_version" ]]
    [[ "$status" == "$expected_status" ]]
    [[ ! -e "$dir/installed/.Fixture.app.deskfoundry-update" ]]
    codesign --verify --deep --strict "$current"
    echo "$scenario passed"
}
run_case cancelled true 1.0.0 1
run_case unconfirmed true 1.0.0 1
run_case success true 2.0.0 0
run_case startup_exit false 1.0.0 1 true
run_case startup_timeout false 1.0.0 1
