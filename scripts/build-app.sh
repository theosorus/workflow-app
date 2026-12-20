#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
runtime="$project/../workflow-runtime"
scratch="$project/.build"
destination="${WORKFLOW_APP_OUTPUT_DIR:-/Applications}"

if [[ -z "${WORKFLOW_SKIP_RUNTIME_BUILD:-}" ]]; then
    if [[ ! -d "$runtime/node_modules" ]]; then
        npm --prefix "$runtime" ci
    fi
    npm --prefix "$runtime" run build
fi

mkdir -p "$scratch/clang-cache"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$scratch/clang-cache}"
swift build --package-path "$project" --scratch-path "$scratch" -c release "$@"
bin="$(swift build --package-path "$project" --scratch-path "$scratch" -c release --show-bin-path "$@")"

mkdir -p "$destination"
stage="$(mktemp -d "$destination/.build.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
output="$stage/Dynamic Workflow.app"
mkdir -p "$output/Contents/MacOS" "$output/Contents/Resources"
cp "$bin/WorkflowStudio" "$output/Contents/MacOS/"
cp "$project/Sources/WorkflowStudio/Resources/"*.js "$output/Contents/Resources/"
swift "$project/scripts/ExportLocalization.swift" "$project/Sources/WorkflowStudio/Resources/Localizable.xcstrings" "$output/Contents/Resources"
test -s "$output/Contents/Resources/Localizable.xcstrings"
test -s "$output/Contents/Resources/fr.lproj/Localizable.strings"
test -s "$output/Contents/Resources/en.lproj/Localizable.strings"
swiftc -parse-as-library "$project/Sources/WorkflowStudio/StudioMark.swift" "$project/scripts/AppIcon.swift" -o "$stage/generate"
"$stage/generate" "$stage/AppIcon.iconset"
iconutil -c icns -o "$output/Contents/Resources/AppIcon.icns" "$stage/AppIcon.iconset"

cat > "$output/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDisplayName</key><string>Dynamic Workflow</string>
    <key>CFBundleName</key><string>Dynamic Workflow</string>
    <key>CFBundleExecutable</key><string>WorkflowStudio</string>
    <key>CFBundleIconFile</key><string>AppIcon.icns</string>
    <key>CFBundleIdentifier</key><string>local.dynamic-workflow.studio</string>
    <key>CFBundleDevelopmentRegion</key><string>fr</string>
    <key>CFBundleLocalizations</key>
    <array><string>fr</string><string>en</string></array>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Workflow JavaScript</string>
            <key>CFBundleTypeRole</key><string>Editor</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key><array><string>com.netscape.javascript-source</string></array>
        </dict>
    </array>
    <key>CFBundleShortVersionString</key><string>0.4.0</string>
    <key>CFBundleVersion</key><string>5</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Lets the installed app, away from the project, find workflow-runtime next to it.
plutil -insert DWWorkspace -string "$(cd "$project/.." && pwd -P)" "$output/Contents/Info.plist"
plutil -lint "$output/Contents/Info.plist" >/dev/null
codesign --force --sign - "$output"
codesign --verify --deep --strict "$output"
swift "$project/scripts/InstallApp.swift" "$output" "$destination/Dynamic Workflow.app"
printf '%s\n' "$destination/Dynamic Workflow.app"
