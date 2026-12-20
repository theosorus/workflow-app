#!/bin/bash
set -euo pipefail

usage() {
    cat <<'HELP'
Usage : capture.sh [--screens LISTE] [--size LARGEURxHAUTEUR] [--output DOSSIER] [-- options SwiftPM]
Vues : library, empty, search, welcome, invalid, inspector-closed, graph, script, builder, settings, engine, workflow, launch, builder-models, activity, history, board, harnesses, live, live-graph, live-agent, all
Par défaut : graph,builder,settings en 1200x780 points
Destination par défaut : un nouveau dossier dans .build/visual/
DW_CAPTURE_LANG=fr|en impose la langue de l’interface.
HELP
}

script_dir="$(cd "$(dirname "$0")" && pwd)"
project="$(cd "$script_dir/../../../.." && pwd)"
scratch="$project/.build"
runtime="$project/../workflow-runtime"
screens="graph,builder,settings"
size="1200x780"
output=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --help|-h)
            usage
            exit 0
            ;;
        --)
            shift
            break
            ;;
        --screens|--size|--output)
            if [[ $# -lt 2 || -z "$2" ]]; then
                printf 'Valeur manquante pour %s\n' "$1" >&2
                exit 2
            fi
            case "$1" in
                --screens) screens="$2" ;;
                --size) size="$2" ;;
                --output) output="$2" ;;
            esac
            shift 2
            ;;
        *)
            printf 'Option inconnue %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ ! "$size" =~ ^[1-9][0-9]*x[1-9][0-9]*$ ]]; then
    printf 'Taille attendue au format 1200x780.\n' >&2
    exit 2
fi
mkdir -p "$scratch/visual"
if [[ -z "$output" ]]; then
    output="$(mktemp -d "$scratch/visual/capture.XXXXXX")"
else
    mkdir -p -- "$output"
    output="$(cd -- "$output" && pwd)"
fi
work="$(mktemp -d "$scratch/visual/work.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT

source "$project/scripts/build-test-host.sh"
build_test_host "$project" "$script_dir/Capture.swift" "$work/WorkflowStudioCapture" "$@"
DW_VISUAL_RUNTIME="$runtime/dist/cli.js" DW_VISUAL_CATALOG_FIXTURE="$script_dir/catalog-fixture.js" \
    DW_VISUAL_LIVE_FIXTURE="$script_dir/live-fixture.mjs" DW_VISUAL_DEMO_SCRIPT="$script_dir/demo-workflow.js" \
    "$work/WorkflowStudioCapture" "$runtime/dist/cli.js" "$work" "$output" "$size" "$screens"
