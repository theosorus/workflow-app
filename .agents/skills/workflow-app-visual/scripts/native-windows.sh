#!/bin/bash
# Exercise the real SwiftUI scene, AppKit sheets and popovers in a disposable copy.
set -euo pipefail

usage() {
    cat <<'HELP'
native-windows.sh [--size all|940x570|1200x780] [--output DOSSIER] [--runtime DOSSIER]
Teste les fenêtres et le clavier sans activer l’application. Le runtime doit être déjà compilé.
Le catalogue est local, les deux exécutions sont simulées. Un dossier par taille contient
les captures des fenêtres et le rapport native.json.
HELP
}

scripts="$(cd "$(dirname "$0")" && pwd)"
project="$(cd "$scripts/../../../.." && pwd)"
runtime="$project/../workflow-runtime"
output=""
size=all
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --size|--runtime|--output)
            if [[ $# -lt 2 || -z "$2" ]]; then usage >&2; exit 2; fi
            case "$1" in
                --size) size="$2" ;;
                --runtime) runtime="$2" ;;
                --output) output="$2" ;;
            esac
            shift 2 ;;
        *) usage >&2; exit 2 ;;
    esac
done
case "$size" in
    all|940x570|1200x780) ;;
    *) usage >&2; exit 2 ;;
esac
if [[ ! -f "$runtime/dist/cli.js" || ! -d "$runtime/node_modules" ]]; then
    printf 'Compile le runtime dans %s avant le test.\n' "$runtime" >&2
    exit 2
fi
if [[ ! -x /usr/bin/sandbox-exec ]] || ! command -v node >/dev/null; then
    printf 'Le test nécessite sandbox-exec et Node.js.\n' >&2
    exit 2
fi

mkdir -p "$project/.build/visual"
if [[ -z "$output" ]]; then
    output="$(mktemp -d "$project/.build/visual/native.XXXXXX")"
else
    mkdir -p -- "$output"
    output="$(cd -- "$output" && pwd)"
fi
printf 'Rapports et captures dans %s\n' "$output"

# Run outside /Users, which is unavailable inside the sandbox. Never modify
# the project, a runtime installation or the active user's Studio preferences.
temporary="${TMPDIR:-/tmp}"
base="$(mktemp -d "${temporary%/}/dw-native.XXXXXX")"
trap 'rm -rf -- "$base"' EXIT
mkdir -p "$base"/{app,runtime,bin}
cp -cR "$project/Package.swift" "$project/Sources" "$base/app/"
cp -cR "$runtime/package.json" "$runtime/dist" "$runtime/node_modules" "$base/runtime/"
# A Homebrew Node binary resolves libnode relative to its installation.
node="$(command -v node)"
case "$node" in
    /Users/*) cp -cL "$node" "$base/bin/node" ;;
    *) ln -s "$node" "$base/bin/node" ;;
esac
cp "$scripts/catalog-fixture.js" "$base/"
source_dir="$base/app/Sources/WorkflowStudio"
cp "$scripts/NativeWindows.swift" "$source_dir/"

# Preserve the real scene, layout, modifiers and commands. Fail before launching
# if either test hook no longer matches the app sources.
python3 - "$source_dir" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1])

def inject(file, anchor, replacement):
    path = root / file
    content = path.read_text()
    if content.count(anchor) != 1:
        raise SystemExit(f"Point d’insertion du pilote absent ou ambigu dans {file}")
    path.write_text(content.replace(anchor, replacement))

inject("WorkflowStudioApp.swift", "@State private var studio = Studio()",
       "@Environment(\\.openWindow) private var pilotOpenWindow\n"
       "    @State private var studio = NativeWindowPilot.prepare()")
inject("WorkflowStudioApp.swift", "var body: some Scene {",
       "var body: some Scene {\n        let _ = NativeWindowPilot.schedule(studio, open: pilotOpenWindow)")
inject("FeedbackTarget.swift", "if measuresControls {",
       "NativeMarker(key: identifier, active: isEnabled).allowsHitTesting(false).accessibilityHidden(true)\n"
       "                if measuresControls {")
PY
swift build --package-path "$base/app" --jobs 3
bin="$(swift build --package-path "$base/app" --show-bin-path)"
cat > "$base/offline.sb" <<'SB'
(version 1)
(allow default)
(deny network*)
(deny file-read* file-write* (subpath "/Users"))
(deny mach-lookup (global-name "com.apple.securityd"))
SB

cd "$base"
if ! /usr/bin/env -i HOME="$base" PATH="$base/bin:/usr/bin:/bin" \
        /usr/bin/sandbox-exec -f "$base/offline.sb" "$base/bin/node" --version >/dev/null; then
    printf 'Node.js ne démarre pas dans le pilote isolé. Utilise une installation système autonome.\n' >&2
    exit 2
fi
result=0
for dimension in 940x570 1200x780; do
    [[ "$size" == all || "$size" == "$dimension" ]] || continue
    home="$base/$dimension"
    mkdir -p "$home"/{tmp,library,output,codex} "$output/$dimension"
    /usr/bin/env -i HOME="$home" CFFIXED_USER_HOME="$home" CODEX_HOME="$home/codex" \
        WORKFLOW_STUDIO_HOME="$home/library" TMPDIR="$home/tmp" PATH="$base/bin:/usr/bin:/bin" \
        WORKFLOW_DW="$base/catalog-fixture.js" DW_VISUAL_RUNTIME="$base/runtime/dist/cli.js" \
        /usr/bin/sandbox-exec -f "$base/offline.sb" "$bin/WorkflowStudio" "$base/catalog-fixture.js" \
        "$home/library" "$home/output" "$dimension" || result=1
    [[ -f "$home/output/native.json" ]] || result=1
    cp -R "$home/output/" "$output/$dimension/"
done
exit "$result"
