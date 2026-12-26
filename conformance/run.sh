#!/usr/bin/env bash
# Runs IsoJS's recorded cases through bloodjs and compares each output with its recording.
#
#   conformance/run.sh BLOODJS CASES_DIR           checks that every case in passing.txt still comes out as listed
#   conformance/run.sh BLOODJS CASES_DIR --all     tries every case, and prints a line for each
#   conformance/run.sh BLOODJS CASES_DIR --update  tries every case, and rewrites passing.txt
#
# A case passes when its output is the recording. BloodJS words its syntax errors itself, so a source both
# engines reject is counted apart: as "place" when they point at the same line and column, and as
# "reject" when they do not.
#
# CASES_DIR holds pairs of NAME.js and NAME.out, as IsoJS's conformance/cases does. JOBS sets how
# many run at once.
set -euo pipefail

bin=$1 dir=$2 mode=${3:-}
list=$(cd "$(dirname "$0")" && pwd)/passing.txt
export bin dir LC_ALL=C

# Prints the case's name after pass, place, reject, fail, or skip for a case that needs what BloodJS does not have.
one() {
	local js=$dir/$1.js
	if head -5 "$js" | grep -qE '^// (lang: typescript|host: fixture|clock:|global )'; then
		echo "skip $1"
		return
	fi
	local got want
	got=$(timeout 60 "$bin" --case "$js" 2>&1) || true
	want=$(cat "$dir/$1.out")
	if [ "$got" = "$want" ]; then
		echo "pass $1"
	elif [[ $want =~ ^('!! syntax '[0-9]+:[0-9]+' ') && $got == "${BASH_REMATCH[1]}"* ]]; then
		echo "place $1"
	elif [[ $want == '!! syntax '* && $got == '!! syntax '* ]]; then
		echo "reject $1"
	else
		echo "fail $1"
	fi
}
export -f one

results=$(mktemp)
trap 'rm -f "$results" "$results.lost"' EXIT
if [ -z "$mode" ]; then cut -d' ' -f2 "$list"; else (cd "$dir" && ls -- *.js | sed 's/\.js$//'); fi |
	xargs -P "${JOBS:-8}" -I{} bash -c 'one "$1"' _ {} | sort >"$results"

case $mode in
--all) cat "$results" ;;
--update) grep -E '^(pass|place|reject)' "$results" >"$list" ;;
*) comm -13 "$results" <(sort "$list") >"$results.lost" && cat "$results.lost" ;;
esac
cut -d' ' -f1 "$results" | uniq -c | sort -k2 >&2
[ -n "$mode" ] || [ ! -s "$results.lost" ]
