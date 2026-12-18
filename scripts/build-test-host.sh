# Build a test entry point against exactly the sources SwiftPM just compiled.
build_test_host() {
    local project="$1" entry="$2" executable="$3"
    shift 3
    local scratch="$project/.build" runtime="$project/../workflow-runtime"
    local bin file object_list
    local sources=()
    local entries=("$entry")
    for file in "${entry%.swift}/"*.swift; do
        if [[ -f "$file" ]]; then entries+=("$file"); fi
    done

    if [[ ! -d "$runtime/node_modules" ]]; then
        printf 'Installe les dépendances du runtime avec npm ci dans %s.\n' "$runtime" >&2
        return 1
    fi
    # Set WORKFLOW_SKIP_RUNTIME_BUILD=1 to test against the dist already built.
    if [[ -z "${WORKFLOW_SKIP_RUNTIME_BUILD:-}" ]]; then npm --prefix "$runtime" run build >&2; fi
    mkdir -p "$scratch/clang-cache"
    export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$scratch/clang-cache}"
    swift build --package-path "$project" --scratch-path "$scratch" "$@" >&2
    bin="$(swift build --package-path "$project" --scratch-path "$scratch" --show-bin-path "$@")"

    # Only the application entry point must be omitted. Use SwiftPM's link
    # list so removed files left in the build directory are never linked.
    object_list="$bin/WorkflowStudio.product/Objects.LinkFileList"
    if [[ -f "$object_list" && "$bin" == */debug ]]; then
        while IFS= read -r file; do
            if [[ -f "$file" && "$(basename "$file")" != WorkflowStudioApp.swift.o ]]; then
                sources+=("$file")
            fi
        done < "$object_list"
        if swiftc -parse-as-library -D STUDIO_TEST_HOST -I "$bin/Modules" \
                -o "$executable" "${entries[@]}" "${sources[@]}"; then
            swift "$project/scripts/ExportLocalization.swift" "$project/Sources/WorkflowStudio/Resources/Localizable.xcstrings" "$(dirname "$executable")"
            return
        fi
        printf 'Compilation directe du pilote et des sources Swift.\n' >&2
        sources=()
    fi

    for file in "$project/Sources/WorkflowStudio/"*.swift; do
        if [[ "${file##*/}" != WorkflowStudioApp.swift ]]; then
            sources+=("$file")
        fi
    done
    swiftc -parse-as-library -o "$executable" "${entries[@]}" "${sources[@]}" \
        "$bin/WorkflowStudio.build/DerivedSources/resource_bundle_accessor.swift"
    swift "$project/scripts/ExportLocalization.swift" "$project/Sources/WorkflowStudio/Resources/Localizable.xcstrings" "$(dirname "$executable")"
}
