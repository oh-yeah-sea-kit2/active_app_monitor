#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

bash test/release_build_test.sh
if [[ "${CHECK_STAGE:-push}" == "commit" ]]; then
  exit 0
fi

fvm flutter pub get
# Existing style suggestions remain visible; errors and warnings fail this check.
fvm flutter analyze --no-fatal-infos
fvm flutter test --timeout 60s --coverage
