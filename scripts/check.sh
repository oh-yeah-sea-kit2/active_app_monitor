#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

fvm flutter pub get
# Existing style suggestions remain visible; errors and warnings fail this check.
fvm flutter analyze --no-fatal-infos
fvm flutter test --timeout 60s --coverage
