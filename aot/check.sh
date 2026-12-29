#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BLOOD="${BLOOD_BIN:-blood}"
DIRECT_MAX_MS="${BLOODJS_DIRECT_MAX_MS:-100}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 1. Build the bloodjs CLI.
(cd "$ROOT" && "$BLOOD" build cmd/bloodjs --release -o "$TMP/bloodjs")

# 2. Stage 1 (JS -> Blood) differential check vs BloodJS interpreter on a 200-tick slice of sim_bench.ts.
sed 's/const TICKS = 60000;/const TICKS = 200;/' "$ROOT/aot/sim_bench.ts" > "$TMP/sim_small.ts"
INTERP_OUT="$("$TMP/bloodjs" "$TMP/sim_small.ts" | head -n 1 | tr -d '\r')"
"$TMP/bloodjs" aot blood "$TMP/sim_small.ts" -o "$TMP/small_pkg" --package sim_small
(cd "$TMP/small_pkg" && "$BLOOD" build --release -o "$TMP/sim_small_bin")
AOT_OUT="$("$TMP/sim_small_bin" | head -n 1 | tr -d '\r')"
if [ "$INTERP_OUT" != "$AOT_OUT" ]; then
  echo "FAIL: Stage 1 differential mismatch: interp='$INTERP_OUT' vs aot='$AOT_OUT'" >&2
  exit 1
fi
echo "ok: Stage 1 differential checksum match ($AOT_OUT)"

# 3. Stage 1 + Stage 2 (Blood-intermediate) 60,000-tick native speed (< 500 ms) and Wasm size (< 100 KB) ratchets.
"$TMP/bloodjs" aot blood "$ROOT/aot/sim_bench.ts" -o "$TMP/full_pkg" --package sim_bench
(cd "$TMP/full_pkg" && "$BLOOD" build --release -o "$TMP/sim_bench_bin")
START_MS="$(python3 -c 'import time; print(int(time.time()*1000))')"
FULL_OUT="$("$TMP/sim_bench_bin" | head -n 1 | tr -d '\r')"
END_MS="$(python3 -c 'import time; print(int(time.time()*1000))')"
ELAPSED_MS=$((END_MS - START_MS))
echo "ok: Stage 1 sim_bench 60k ticks native=${ELAPSED_MS}ms checksum=${FULL_OUT}"
if [ "$ELAPSED_MS" -gt 500 ]; then
  echo "FAIL: Stage 1 native speed ratchet exceeded 500ms (${ELAPSED_MS}ms)" >&2
  exit 1
fi

"$TMP/bloodjs" aot "$ROOT/aot/sim_bench.ts" -o "$TMP/wasm_pkg" --package sim_bench_wasm --wasm-cdylib
(cd "$TMP/wasm_pkg" && "$BLOOD" build sim_bench_wasm --target wasm32-unknown-unknown --emit cdylib --release --lto=full -o "$TMP/sim_bench.wasm")
WASM_BYTES="$(wc -c < "$TMP/sim_bench.wasm" | tr -d ' ')"
echo "ok: Stage 2 sim_bench.wasm raw=${WASM_BYTES} bytes"
if [ "$WASM_BYTES" -gt 102400 ]; then
  echo "FAIL: Stage 2 WASM size ratchet exceeded 100 KB (${WASM_BYTES} bytes)" >&2
  exit 1
fi

# 4. Direct Wasm (JS -> TirModule -> Wasm32) size ratchet (< 5 KB raw) and validation.
"$TMP/bloodjs" aot wasm "$ROOT/aot/sim_bench.ts" --direct --wasi --wasm-opt none -o "$TMP/sim_direct_raw.wasm"
DIRECT_RAW_BYTES="$(wc -c < "$TMP/sim_direct_raw.wasm" | tr -d ' ')"
echo "ok: direct sim_bench.wasm raw=${DIRECT_RAW_BYTES} bytes"
if [ "$DIRECT_RAW_BYTES" -gt 5120 ]; then
  echo "FAIL: direct WASM raw size ratchet exceeded 5 KB (${DIRECT_RAW_BYTES} bytes)" >&2
  exit 1
fi
if command -v wasm-tools >/dev/null 2>&1; then
  wasm-tools validate "$TMP/sim_direct_raw.wasm"
  echo "ok: wasm-tools validate direct sim_bench.wasm"
fi

# 5. Direct Wasm differential checksum + precompiled Wasmtime speed ratchet (<= 100 ms median by default).
DIRECT_RUN_WASM="$TMP/sim_direct_raw.wasm"
if command -v wasm-opt >/dev/null 2>&1; then
  "$TMP/bloodjs" aot wasm "$ROOT/aot/sim_bench.ts" --direct --wasi --wasm-opt O3 -o "$TMP/sim_direct_o3.wasm"
  DIRECT_O3_BYTES="$(wc -c < "$TMP/sim_direct_o3.wasm" | tr -d ' ')"
  echo "ok: direct sim_bench.wasm O3=${DIRECT_O3_BYTES} bytes"
  if command -v wasm-tools >/dev/null 2>&1; then
    wasm-tools validate "$TMP/sim_direct_o3.wasm"
  fi
  DIRECT_RUN_WASM="$TMP/sim_direct_o3.wasm"
fi

if command -v wasmtime >/dev/null 2>&1; then
  "$TMP/bloodjs" aot wasm "$TMP/sim_small.ts" --direct --wasi --wasm-opt none -o "$TMP/sim_small_direct.wasm"
  DIRECT_SMALL_OUT="$(wasmtime run "$TMP/sim_small_direct.wasm" | head -n 1 | tr -d '\r')"
  if [ "$INTERP_OUT" != "$DIRECT_SMALL_OUT" ]; then
    echo "FAIL: direct Wasm differential mismatch: interp='$INTERP_OUT' vs direct='$DIRECT_SMALL_OUT'" >&2
    exit 1
  fi
  echo "ok: direct Wasm differential checksum match ($DIRECT_SMALL_OUT)"

  wasmtime compile "$DIRECT_RUN_WASM" -o "$TMP/sim_direct.cwasm"
  DIRECT_RES="$(python3 - "$TMP/sim_direct.cwasm" "$FULL_OUT" "$DIRECT_MAX_MS" <<'PY'
import subprocess, sys, time, statistics
cwasm, want, max_ms = sys.argv[1], sys.argv[2], float(sys.argv[3])
warm = subprocess.run(["wasmtime", "run", "--allow-precompiled", cwasm], capture_output=True, text=True, check=True)
if warm.stdout.strip() != want:
    sys.stderr.write(f"FAIL: direct Wasm 60k warmup checksum mismatch: want={want!r} got={warm.stdout.strip()!r}\n")
    sys.exit(1)
times = []
for _ in range(5):
    t0 = time.perf_counter()
    r = subprocess.run(["wasmtime", "run", "--allow-precompiled", cwasm], capture_output=True, text=True, check=True)
    times.append((time.perf_counter() - t0) * 1000.0)
    got = r.stdout.strip()
    if got != want:
        sys.stderr.write(f"FAIL: direct Wasm 60k checksum mismatch: want={want!r} got={got!r}\n")
        sys.exit(1)
med = statistics.median(times)
print(f"median={med:.1f}ms min={min(times):.1f}ms checksum={want}")
if med > max_ms:
    sys.stderr.write(f"FAIL: direct Wasm speed ratchet exceeded {max_ms:.0f}ms ({med:.1f}ms)\n")
    sys.exit(1)
PY
)"
  echo "ok: direct Wasm 60k ticks ${DIRECT_RES}"
fi
