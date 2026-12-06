#!/usr/bin/env bash
# KloubiX Smartphone OS
# Copyright (C) 2026  Marcel Joachim Kloubert
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU Affero General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU Affero General Public License for more details.
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <http://www.gnu.org/licenses/>.

# Runs all tests/test_*.sh files (not tests/integration/).
# Each test_* function runs in a subshell with a fresh setup_tmp.
# Output per test: PASS/FAIL/SKIP. Exit 1 if at least one test fails.

HERE="$(cd "$(dirname "$0")" && pwd -P)"
cd "$HERE/.." || exit 1

run_one() {
  # $1 file, $2 function; runs in a subshell
  (
    . "$HERE/lib.sh"
    . "$1"
    setup_tmp
    trap cleanup_tmp EXIT
    cd "$ROOT"
    "$2"
  ) < /dev/null
}

pass=0 fail=0 skipped=0
for file in "$HERE"/test_*.sh; do
  [ -e "$file" ] || continue
  names="$(bash -c '. "$1/lib.sh"; . "$2"; declare -F' _ "$HERE" "$file" \
    | awk '$3 ~ /^test_/ {print $3}')"
  for fn in $names; do
    rc=0
    out="$(run_one "$file" "$fn" 2>&1)" || rc=$?
    label="$(basename "$file" .sh)::$fn"
    case "$rc" in
      0) echo "PASS $label"; pass=$((pass + 1)) ;;
      77) echo "SKIP $label (${out#SKIP-REASON: })"; skipped=$((skipped + 1)) ;;
      *) echo "FAIL $label"; printf '%s\n' "$out" | sed 's/^/     /'
         fail=$((fail + 1)) ;;
    esac
  done
done

echo "Result: $pass passed, $fail failed, $skipped skipped"
[ "$fail" -eq 0 ]
