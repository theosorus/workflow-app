# Shared build for development-only SwiftUI hosts.
build_visual_host() {
    local project="$1" entry="$2" executable="$3"
    shift 3
    local scratch="$project/.build" runtime="$project/../workflow-runtime"
    local bin file
    local sources=()

    if [[ ! -d "$runtime/node_modules" ]]; then
        printf 'Installe les dépendances du runtime avec npm ci dans %s.\n' "$runtime" >&2
        return 1
    fi
    npm --prefix "$runtime" run build >&2
    mkdir -p "$scratch/clang-cache"
    export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$scratch/clang-cache}"
    swift build --package-path "$project" --scratch-path "$scratch" "$@" >&2
    bin="$(swift build --package-path "$project" --scratch-path "$scratch" --show-bin-path "$@")"

    for file in "$project/Sources/WorkflowStudio/"*.swift; do
        if [[ "${file##*/}" != WorkflowStudioApp.swift ]]; then
            sources+=("$file")
        fi
    done
    swiftc -parse-as-library -o "$executable" "$entry" "${sources[@]}" \
        "$bin/WorkflowStudio.build/DerivedSources/resource_bundle_accessor.swift"
}
