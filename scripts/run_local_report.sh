#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

PYTHON="$PROJECT_DIR/venv/bin/python"
if [ ! -x "$PYTHON" ]; then
    echo "Creating Python virtual environment..."
    python3 -m venv "$PROJECT_DIR/venv"
fi

if ! "$PYTHON" -c 'import Levenshtein' >/dev/null 2>&1; then
    echo "Installing python-Levenshtein..."
    "$PYTHON" -m pip install --quiet python-Levenshtein
fi

cd "$PROJECT_DIR/detector"

echo "=================================================="
echo " PART 2a - Single package scan (reqeusts)"
echo "=================================================="
"$PYTHON" detector.py

echo ""
echo "=================================================="
echo " PART 2b - Scan all 3 malicious demo packages"
echo "=================================================="
PROJECT_DIR="$PROJECT_DIR" "$PYTHON" - <<'PY'
import os
import sys
import glob

sys.path.insert(0, ".")
from detector import scan_package

mal_dir = os.path.join(os.environ["PROJECT_DIR"], "malicious-packages")
for pj in glob.glob(os.path.join(mal_dir, "*", "package.json")):
    name = os.path.basename(os.path.dirname(pj))
    scan_package(name, pj)
PY

echo ""
echo "=================================================="
echo " PART 2c - Full evaluation report (precision/recall/F1)"
echo "=================================================="
"$PYTHON" "$PROJECT_DIR/detector/eval_metrics.py"

echo ""
echo "=================================================="
echo " Report complete. Safe to rerun any time - read-only."
echo "=================================================="
