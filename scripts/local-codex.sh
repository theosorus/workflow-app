#!/bin/bash
set -euo pipefail
umask 077

usage() {
    cat <<'HELP'
scripts/local-codex.sh [--size 940x570|1200x780] [-- options SwiftPM]
Vérifie le parcours Codex dans une bibliothèque temporaire sans compte.
Les réponses et le catalogue viennent d’un serveur de démonstration sur 127.0.0.1.
Prérequis macOS, sandbox-exec, Node.js avec zstd hors de /Users et binaire natif codex.
Les PNG et les rapports sont enregistrés dans .build/visual/.
HELP
}

size="940x570"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --help|-h) usage; exit 0 ;;
        --) shift; break ;;
        --size)
            size="${2:-}"
            if [[ "$size" != 940x570 && "$size" != 1200x780 ]]; then usage >&2; exit 2; fi
            shift 2
            ;;
        *) usage >&2; exit 2 ;;
    esac
done

project="$(cd "$(dirname "$0")/.." && pwd)"
runtime="$project/../workflow-runtime"
node="$(command -v node || true)"
codex="$(command -v codex || true)"
if [[ ! -x /usr/bin/sandbox-exec || ! -x "$node" || ! -x "$codex" ]]; then
    usage >&2
    exit 2
fi
if [[ "$(/usr/bin/file -bL "$codex")" != *Mach-O* ]]; then
    printf 'Choisis le binaire natif de Codex dans PATH. Les lanceurs npm ne sont pas pris en charge.\n' >&2
    exit 2
fi

work="$(mktemp -d "${TMPDIR:-/private/tmp}/dw-codex-local.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/bin" "$work/runtime" "$work/home" "$work/tmp" "$project/.build/visual"
output="$(mktemp -d "$project/.build/visual/codex-local.XXXXXX")"

source "$project/scripts/build-test-host.sh"
build_test_host "$project" "$project/.agents/skills/workflow-app-visual/scripts/Feedback.swift" "$work/ProofHost" "$@"
bundle="$(swift build --package-path "$project" --scratch-path "$project/.build" --show-bin-path "$@")/WorkflowStudio_WorkflowStudio.bundle"
# Copy the build into scratch space. Sandboxed processes cannot access /Users.
cp -cL "$codex" "$work/bin/codex"
cp -cR "$bundle" "$work/"
cp -cR "$runtime/dist" "$runtime/node_modules" "$runtime/package.json" "$work/runtime/"

status=0
/usr/bin/env -i PATH="$(dirname "$node"):/usr/bin:/bin" HOME="$work/home" CFFIXED_USER_HOME="$work/home" \
    TMPDIR="$work/tmp" "$node" "$project/scripts/local-codex.mjs" "$work" "$size" || status=$?
for file in app app.json proof.json studio/Workflows/revue-locale.workflow.js; do
    if [[ -e "$work/run/$file" ]]; then cp -R "$work/run/$file" "$output/"; fi
done
printf 'Rapports et captures dans %s\n' "$output"
exit "$status"
