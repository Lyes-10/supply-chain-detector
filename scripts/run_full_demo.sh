#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# Local registry used by default. Point this at the Kali/Verdaccio instance if
# you want the original two-machine setup:
#   REGISTRY=http://192.168.42.128:4873 ./scripts/run_full_demo.sh
REGISTRY="${REGISTRY:-http://127.0.0.1:4873}"
REGISTRY="${REGISTRY%/}"

PYTHON="$PROJECT_DIR/venv/bin/python"
REGISTRY_PID=""

cleanup() {
    if [ -n "$REGISTRY_PID" ]; then
        kill "$REGISTRY_PID" 2>/dev/null || true
        wait "$REGISTRY_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

if [ ! -x "$PYTHON" ]; then
    echo "Creating Python virtual environment..."
    python3 -m venv "$PROJECT_DIR/venv"
fi

if ! "$PYTHON" -c 'import Levenshtein' >/dev/null 2>&1; then
    echo "Installing python-Levenshtein..."
    "$PYTHON" -m pip install --quiet python-Levenshtein
fi

case "$REGISTRY" in
    http://127.0.0.1:*|http://localhost:*)
        if curl -sf -o /dev/null "$REGISTRY/reqeusts"; then
            echo "Using already-running local registry at $REGISTRY"
        else
            PORT="${REGISTRY#http://}"
            PORT="${PORT##*:}"
            PORT="${PORT%%/*}"
            echo "Starting local demo registry on port $PORT..."
            python3 "$SCRIPT_DIR/local_npm_registry.py" \
                --package-dir "$PROJECT_DIR/malicious-packages/reqeusts" \
                --port "$PORT" &
            REGISTRY_PID=$!

            ready=""
            for _ in {1..50}; do
                if curl -sf -o /dev/null "$REGISTRY/reqeusts"; then
                    ready="yes"
                    break
                fi
                if ! kill -0 "$REGISTRY_PID" 2>/dev/null; then
                    echo "ERROR: local registry stopped while starting." >&2
                    exit 1
                fi
                sleep 0.2
            done
            if [ -z "$ready" ]; then
                echo "ERROR: local registry did not become ready." >&2
                exit 1
            fi
        fi
        ;;
esac

echo "=================================================="
echo " RESETTING ENVIRONMENT (safe to rerun any time)"
echo "=================================================="
rm -rf ~/victim-test
rm -f ~/safe-install.sh
rm -f /tmp/supply_chain_demo_marker.txt
mkdir -p ~/victim-test
echo "Environment reset complete."

echo ""
echo "=================================================="
echo " PART 1 - Installing reqeusts with NO protection"
echo "=================================================="
cd ~/victim-test
npm init -y > /dev/null
npm install reqeusts --registry "$REGISTRY" --no-audit --no-fund

echo ""
echo "--- Proof of compromise ---"
if [ -f /tmp/supply_chain_demo_marker.txt ]; then
    cat /tmp/supply_chain_demo_marker.txt
else
    echo "ERROR: the postinstall payload did not run; marker file is missing." >&2
    exit 1
fi
echo ""
read -r -p "Press Enter to deploy the scanner..." _ || true

echo ""
echo "=================================================="
echo " PART 2 - Using the scanner from this checkout"
echo "=================================================="
echo "Scanner project: $PROJECT_DIR"
echo "Python:          $PYTHON"

echo ""
echo "=================================================="
echo " PART 3 - Setting up the safe-install wrapper"
echo "=================================================="
cat > ~/safe-install.sh << EOS
#!/bin/bash
exec "$PYTHON" "$PROJECT_DIR/detector/safe_install.py" "\$1" "$REGISTRY"
EOS
chmod +x ~/safe-install.sh
echo "safe-install.sh ready, pointed at $REGISTRY"
echo ""
read -r -p "Press Enter to re-attempt install, now WITH protection..." _ || true

echo ""
echo "=================================================="
echo " PART 4 - Re-installing reqeusts WITH protection"
echo "=================================================="
rm -rf ~/victim-test
mkdir -p ~/victim-test
cd ~/victim-test
rm -f /tmp/supply_chain_demo_marker.txt
~/safe-install.sh reqeusts || true

echo ""
echo "--- Checking whether the payload ran this time ---"
if [ -f /tmp/supply_chain_demo_marker.txt ]; then
    echo "MARKER FILE EXISTS - install was NOT blocked (unexpected!)"
    exit 1
else
    echo "No marker file found - install was correctly BLOCKED. System protected."
fi

echo ""
echo "=================================================="
echo " Demo finished. Run this script again any time -"
echo " it resets everything itself, nothing to clean up."
echo "=================================================="
