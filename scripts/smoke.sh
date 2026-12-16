#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$project/.build"
work="$(mktemp -d "$project/.build/smoke.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
source "$project/scripts/build-test-host.sh"
build_test_host "$project" "$project/scripts/Smoke.swift" "$work/WorkflowStudioSmoke" "$@"
"$work/WorkflowStudioSmoke" "$project/../workflow-runtime/dist/cli.js"
