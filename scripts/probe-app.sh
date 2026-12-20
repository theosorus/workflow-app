#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
source_app="${1:-${WORKFLOW_APP_OUTPUT_DIR:-/Applications}/Dynamic Workflow.app}"
cli="$project/../workflow-runtime/dist/cli.js"
mkdir -p "$project/.build"
work="$(mktemp -d "$project/.build/probe.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
app="$work/Dynamic Workflow.app"
id="local.dynamic-workflow.probe-$(uuidgen)"

plutil -lint "$source_app/Contents/Info.plist"
codesign --verify --deep --strict "$source_app"
for resource in "$project/Sources/WorkflowStudio/Resources/"*.js; do
    cmp "$resource" "$source_app/Contents/Resources/${resource##*/}"
done
cmp "$project/Sources/WorkflowStudio/Resources/Localizable.xcstrings" "$source_app/Contents/Resources/Localizable.xcstrings"
test -s "$source_app/Contents/Resources/fr.lproj/Localizable.strings"
test -s "$source_app/Contents/Resources/en.lproj/Localizable.strings"
[[ "$(plutil -extract CFBundleLocalizations json "$source_app/Contents/Info.plist" -o -)" == *'"fr"'* ]]
[[ "$(plutil -extract CFBundleLocalizations json "$source_app/Contents/Info.plist" -o -)" == *'"en"'* ]]

ditto "$source_app" "$app"
plutil -replace CFBundleIdentifier -string "$id" "$app/Contents/Info.plist"
codesign --force --sign - "$app"
swiftc -parse-as-library "$project/scripts/ProbeApp.swift" -o "$work/probe"
"$work/probe" "$work" "$id" "$cli"
