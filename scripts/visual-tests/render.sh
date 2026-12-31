#!/usr/bin/env bash
# Run separately from other suites. Accepts an output directory and Swift test flags.
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT_DIR=${1:?Usage: render.sh OUTPUT_DIRECTORY [swift test arguments]}
shift
mkdir -p "$OUT_DIR"
OUT_DIR=$(cd "$OUT_DIR" && pwd)
if compgen -G "$OUT_DIR/*.png" > /dev/null; then
    echo "error: use a fresh output directory (PNG captures already exist)" >&2
    exit 1
fi
# Isolate preferences, localization and caches from the desktop user.
SNAPSHOT_HOME=$(mktemp -d "${TMPDIR:-/tmp}/nn-visual-home.XXXXXX")
cleanup() {
    local result=$?
    trap - EXIT
    # Xcode may mount a read only Metal toolchain here. Never traverse other filesystems.
    if ! find "$SNAPSHOT_HOME" -xdev -depth -delete 2>/dev/null; then
        echo "warning: temporary snapshot home retained mounted or busy files" >&2
    fi
    exit "$result"
}
trap cleanup EXIT
NN_VISUAL_REVIEW=1 NN_SNAPSHOT_STABILITY=1 NN_SNAPSHOT_DIR="$OUT_DIR" CFFIXED_USER_HOME="$SNAPSHOT_HOME" \
    scripts/test.sh --filter SettingsSnapshotTests "$@"
python3 - "$OUT_DIR" <<'PY'
from pathlib import Path
import sys
# Every Settings capture comes in each appearance, focus and width, and the repeat run must
# capture the same set. Counting tabs instead would need a change for every new capture.
VARIANTS = ['', '-light', '-inactive', '-light-inactive', '-narrow', '-light-narrow']
top = Path(sys.argv[1])
names = {p.stem for p in top.glob('*.png')}
if not names:
    raise SystemExit(f'No Settings captures in {top}')
tabs = {n for n in names if not any(n.endswith(v) for v in VARIANTS[1:])}
expected = {t + v for t in tabs for v in VARIANTS}
if names != expected:
    raise SystemExit(f'Settings captures in {top} are incomplete or unexpected: '
                     f'missing {sorted(expected - names)}, extra {sorted(names - expected)}')
repeated = {p.stem for p in (top / 'stability').glob('*.png')}
if repeated != names:
    raise SystemExit(f'Repeated captures in {top / "stability"} differ from the first run: '
                     f'missing {sorted(names - repeated)}, extra {sorted(repeated - names)}')
PY
