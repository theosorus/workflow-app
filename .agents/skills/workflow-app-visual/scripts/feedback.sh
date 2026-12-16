#!/bin/bash
set -euo pipefail

usage() {
    cat <<'HELP'
Usage : feedback.sh [--output DOSSIER] [--size LARGEURxHAUTEUR] [-- options SwiftPM]
Rejoue l’itération du Builder, le choix de son modèle et l’isolation des politiques de workflow. Écrit un rapport JSON et des PNG.
Par défaut : 940x570 et 1200x780 points, dans un nouveau dossier de .build/visual.
HELP
}

script_dir="$(cd "$(dirname "$0")" && pwd)"
project="$(cd "$script_dir/../../../.." && pwd)"
scratch="$project/.build/visual"
size="all"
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
        --size|--output)
            if [[ $# -lt 2 || -z "$2" ]]; then
                printf 'Valeur manquante pour %s\n' "$1" >&2
                exit 2
            fi
            case "$1" in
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

if [[ "$size" != all && ! "$size" =~ ^[1-9][0-9]*x[1-9][0-9]*$ ]]; then
    printf 'Taille attendue au format 940x570.\n' >&2
    exit 2
fi

mkdir -p "$scratch"
if [[ -z "$output" ]]; then
    output="$(mktemp -d "$scratch/feedback.XXXXXX")"
else
    mkdir -p -- "$output"
    output="$(cd -- "$output" && pwd)"
fi
work="$(mktemp -d "$scratch/work.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT

source "$project/scripts/build-test-host.sh"
build_test_host "$project" "$script_dir/Feedback.swift" "$work/WorkflowStudioFeedback" "$@"
runtime="$project/../workflow-runtime/dist/cli.js"
DW_VISUAL_RUNTIME="$runtime" "$work/WorkflowStudioFeedback" "$runtime" "$work" "$output" "$size" "$script_dir/catalog-fixture.js"
