#!/usr/bin/env bash
# Runs every example and compares what it prints with its output.txt.
set -euo pipefail
cd "$(dirname "$0")/.."

for package in examples/*/package.blood; do
	folder=$(dirname "$package")
	echo "== $(basename "$folder")"
	blood run "$(basename "$folder").main" | tee /dev/stderr | diff -u "$folder/output.txt" -
done
