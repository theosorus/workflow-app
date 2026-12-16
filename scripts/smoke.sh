#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$project/.build"
source="$project/Sources/WorkflowStudio"
runtime="$project/../workflow-runtime"

npm --prefix "$runtime" run build
mkdir -p "$scratch/clang-cache"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$scratch/clang-cache}"
swift build --package-path "$project" --scratch-path "$scratch" "$@"
bin="$(swift build --package-path "$project" --scratch-path "$scratch" --show-bin-path "$@")"
swiftc -parse-as-library -o "$bin/WorkflowStudioSmoke" \
    "$project/scripts/Smoke.swift" "$source/Runtime.swift" "$source/Models.swift" "$source/Studio.swift" \
    "$source/WorkflowBuilder.swift" "$source/Profiles.swift" "$source/AgentParameters.swift" \
    "$source/WorkflowPolicy.swift" "$source/ModelCatalog.swift" \
    "$bin/WorkflowStudio.build/DerivedSources/resource_bundle_accessor.swift"
"$bin/WorkflowStudioSmoke" "$runtime/dist/cli.js"
