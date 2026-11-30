#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-debug}"

"$ROOT_DIR/scripts/bundle_app.sh" "$CONFIG"

pkill -x DynamicNotiApp 2>/dev/null || true
sleep 0.2

echo "==> Launching DynamicNoti.app..."
open "$ROOT_DIR/build/DynamicNoti.app"
