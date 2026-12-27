#!/bin/bash
set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$repo_dir/tmp"
test_dir="$(mktemp -d "$repo_dir/tmp/release-build-test.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT
mkdir "$test_dir/bin"

cat > "$test_dir/bin/mock-command" <<'MOCK'
#!/bin/bash
set -euo pipefail
command_name="${0##*/}"
{
  printf '%s' "$command_name"
  printf ' <%s>' "$@"
  printf '\n'
} >> "$RELEASE_TEST_LOG"
case "$command_name" in
  fvm) failure_key="fvm:$2" ;;
  *) failure_key="$command_name:$1" ;;
esac
if [[ "$failure_key" == "$RELEASE_TEST_FAIL" ]]; then
  exit 42
fi
MOCK
chmod +x "$test_dir/bin/mock-command"
for command_name in fvm flutter codesign ditto; do
  ln -s mock-command "$test_dir/bin/$command_name"
done

cat > "$test_dir/expected.log" <<'EXPECTED'
fvm <flutter> <clean>
fvm <flutter> <build> <macos> <--release>
codesign <-v> <build/macos/Build/Products/Release/Active App Monitor.app>
ditto <-c> <-k> <--keepParent> <build/macos/Build/Products/Release/Active App Monitor.app> <ActiveAppMonitor.zip>
EXPECTED

for scenario in success clean_failure build_failure signature_failure zip_failure; do
  case "$scenario" in
    success) failure=''; expected_count=4; expected_status=0 ;;
    clean_failure) failure='fvm:clean'; expected_count=1; expected_status=42 ;;
    build_failure) failure='fvm:build'; expected_count=2; expected_status=42 ;;
    signature_failure) failure='codesign:-v'; expected_count=3; expected_status=42 ;;
    zip_failure) failure='ditto:-c'; expected_count=4; expected_status=42 ;;
  esac
  mkdir "$test_dir/$scenario"
  status=0
  (
    cd "$test_dir/$scenario"
    export PATH="$test_dir/bin:$PATH"
    export RELEASE_TEST_LOG="$test_dir/$scenario/actual.log"
    export RELEASE_TEST_FAIL="$failure"
    "$repo_dir/release_build.sh"
  ) || status=$?
  if [[ "$status" != "$expected_status" ]]; then
    printf 'FAIL: %s: expected exit %s, got %s\n' "$scenario" "$expected_status" "$status" >&2
    exit 1
  fi
  head -n "$expected_count" "$test_dir/expected.log" > "$test_dir/$scenario/expected.log"
  diff -u "$test_dir/$scenario/expected.log" "$test_dir/$scenario/actual.log"
  printf 'PASS: %s\n' "$scenario"
done
