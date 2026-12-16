#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
runtime="$project/../workflow-runtime"
scratch="$project/.build"
output="${WORKFLOW_APP_OUTPUT_DIR:-$project/dist}/Dynamic Workflow.app"

if [[ ! -d "$runtime/node_modules" ]]; then
    npm --prefix "$runtime" ci
fi
npm --prefix "$runtime" run build

mkdir -p "$scratch/clang-cache"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$scratch/clang-cache}"
swift build --package-path "$project" --scratch-path "$scratch" -c release "$@"
bin="$(swift build --package-path "$project" --scratch-path "$scratch" -c release --show-bin-path "$@")"

mkdir -p "$output/Contents/MacOS" "$output/Contents/Resources"
cp "$bin/WorkflowStudio" "$output/Contents/MacOS/"
cp "$project/Sources/WorkflowStudio/Resources/"*.js "$output/Contents/Resources/"
icon_work="$(mktemp -d "$scratch/icon.XXXXXX")"
trap 'rm -rf -- "$icon_work"' EXIT
swiftc -parse-as-library "$project/Sources/WorkflowStudio/StudioMark.swift" "$project/scripts/AppIcon.swift" -o "$icon_work/generate"
"$icon_work/generate" "$icon_work/AppIcon.iconset"
iconutil -c icns -o "$output/Contents/Resources/AppIcon.icns" "$icon_work/AppIcon.iconset"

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
    <key>CFBundleShortVersionString</key><string>0.3.0</string>
    <key>CFBundleVersion</key><string>3</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$output"
printf '%s\n' "$output"
