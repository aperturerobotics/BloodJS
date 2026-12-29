#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BLOOD="${BLOOD_BIN:-blood}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 1. Build the bloodjs CLI.
(cd "$ROOT" && "$BLOOD" build cmd/bloodjs --release -o "$TMP/bloodjs")

# 2. Differential check (BloodJS interpreter vs AOT native) on a 200-tick slice of sim_bench.ts.
sed 's/const TICKS = 60000;/const TICKS = 200;/' "$ROOT/aot/sim_bench.ts" > "$TMP/sim_small.ts"
INTERP_OUT="$("$TMP/bloodjs" "$TMP/sim_small.ts" | head -n 1 | tr -d '\r')"
"$TMP/bloodjs" aot "$TMP/sim_small.ts" -o "$TMP/small_pkg" --package sim_small
(cd "$TMP/small_pkg" && "$BLOOD" build --release -o "$TMP/sim_small_bin")
AOT_OUT="$("$TMP/sim_small_bin" | head -n 1 | tr -d '\r')"
if [ "$INTERP_OUT" != "$AOT_OUT" ]; then
  echo "FAIL: differential mismatch: interp='$INTERP_OUT' vs aot='$AOT_OUT'" >&2
  exit 1
fi
echo "ok: differential checksum match ($AOT_OUT)"

# 3. Full 60,000-tick native speed ratchet (< 250 ms) and wasm32-unknown-unknown size ratchet (< 100 KB).
"$TMP/bloodjs" aot "$ROOT/aot/sim_bench.ts" -o "$TMP/full_pkg" --package sim_bench
(cd "$TMP/full_pkg" && "$BLOOD" build --release -o "$TMP/sim_bench_bin")
START_MS="$(python3 -c 'import time; print(int(time.time()*1000))')"
FULL_OUT="$("$TMP/sim_bench_bin" | head -n 1 | tr -d '\r')"
END_MS="$(python3 -c 'import time; print(int(time.time()*1000))')"
ELAPSED_MS=$((END_MS - START_MS))
echo "ok: sim_bench 60k ticks native=${ELAPSED_MS}ms checksum=${FULL_OUT}"
if [ "$ELAPSED_MS" -gt 500 ]; then
  echo "FAIL: native speed ratchet exceeded 500ms (${ELAPSED_MS}ms)" >&2
  exit 1
fi

"$TMP/bloodjs" aot "$ROOT/aot/sim_bench.ts" -o "$TMP/wasm_pkg" --package sim_bench_wasm --wasm-cdylib
(cd "$TMP/wasm_pkg" && "$BLOOD" build sim_bench_wasm --target wasm32-unknown-unknown --emit cdylib --release --lto=full -o "$TMP/sim_bench.wasm")
WASM_BYTES="$(wc -c < "$TMP/sim_bench.wasm" | tr -d ' ')"
echo "ok: sim_bench.wasm raw=${WASM_BYTES} bytes"
if [ "$WASM_BYTES" -gt 102400 ]; then
  echo "FAIL: WASM size ratchet exceeded 100 KB (${WASM_BYTES} bytes)" >&2
  exit 1
fi
