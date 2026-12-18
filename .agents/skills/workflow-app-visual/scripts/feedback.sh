#!/bin/bash
set -euo pipefail

usage() {
    cat <<'HELP'
feedback.sh [--suite all|accessibility|library|harnesses|navigation|documents|builder|graph|inspector|script|arguments|execution|report|history|history-volume|runtime-errors|models|project|real] [--output DOSSIER] [--size LARGEURxHAUTEUR] [-- options SwiftPM]
Rejoue les parcours de l’app dans une bibliothèque isolée. Écrit un rapport JSON et des PNG.
Les tailles par défaut sont 940x570 et 1200x780 points.
La suite facultative history-volume crée 87 journaux en simulation par taille. Elle est distincte de all.
La suite facultative runtime-errors teste le moteur, les interruptions et la relance sans fournisseur.
La suite facultative real crée, lance et relit un workflow avec les vrais harnais de ce Mac. Elle
consomme des crédits et demande DW_REAL_REQUEST, DW_REAL_PROJECT et DW_REAL_BUILDER.
La suite facultative project ouvre et simule une copie du workflow d’amélioration du projet voisin.
HELP
}

script_dir="$(cd "$(dirname "$0")" && pwd)"
project="$(cd "$script_dir/../../../.." && pwd)"
scratch="$project/.build/visual"
size="all"
suite="all"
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
        --size|--output|--suite)
            if [[ $# -lt 2 || -z "$2" ]]; then
                printf 'Valeur manquante pour %s\n' "$1" >&2
                exit 2
            fi
            case "$1" in
                --size) size="$2" ;;
                --suite) suite="$2" ;;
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
DW_VISUAL_RUNTIME="$runtime" "$work/WorkflowStudioFeedback" "$runtime" "$work" "$output" "$size" "$script_dir/catalog-fixture.js" "$suite"
