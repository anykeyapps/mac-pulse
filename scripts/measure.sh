#!/bin/bash
# Isolated Release run with two local CLI fixtures and no outbound connections.
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-background}
case "$mode" in
  background) duration=1800; args=--background ;;
  panel) duration=300; args=--panel ;;
  smoke) duration=60; args=--background ;;
  filter) duration=60; args=--filter ;;
  *) echo "Use background, panel, filter or smoke" >&2; exit 2 ;;
esac
mkdir -p .build
if [[ "${MACPULSE_MEASURE_LOCKED:-}" != "$PWD" ]]; then
  # One status item at a time, including runs with different test profiles.
  export MACPULSE_MEASURE_LOCKED="$PWD"
  exec /usr/bin/lockf -t 0 .build/pulse-measure.lock /bin/bash scripts/measure.sh "$mode"
fi
work=$(mktemp -d "$PWD/.build/measure.XXXXXX")
echo "Local measurement directory $work"
xcodebuild -project MacPulse.xcodeproj -scheme MacPulse -destination 'platform=macOS' \
  -derivedDataPath .build/BenchXcode -configuration Release ARCHS=arm64 \
  'OTHER_SWIFT_FLAGS=$(inherited) -DPULSE_BENCHMARK' build > "$work/build.log"
ditto .build/BenchXcode/Build/Products/Release/MacPulse.app "$work/MacPulse.app"
mkdir -p "$work/Fixtures/counts"
cp Tests/Fixtures/Agents/{agy,codex} "$work/Fixtures/"
chmod 700 "$work/Fixtures/"{agy,codex}
clang -Wall -O2 scripts/measure.c -o "$work/measure"
"$work/MacPulse.app/Contents/MacOS/MacPulse" "$args" > "$work/app.log" 2>&1 &
app=$!
stop_probe() {
  kill -TERM "$app" 2>/dev/null || true
  wait "$app" 2>/dev/null || true
}
trap stop_probe EXIT
"$work/measure" "$app" "$duration" 60 | tee "$work/stats.txt"
for file in "$work"/Fixtures/counts/*; do
  [[ -f "$file" ]] || continue
  echo "${file##*/} calls including warm-up: $(wc -c < "$file")"
done
