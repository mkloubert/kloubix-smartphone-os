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

# Test helper functions. Usage in a tests/test_*.sh file:
#
#   test_example() {
#     make_stub docker 0 "ok"            # PATH stub; calls go to $STUB_LOG
#     assert_status 0 ./fp5 help         # runs it, output in $OUT
#     assert_contains "$OUT" "Usage:"
#     assert_contains "$(cat "$STUB_LOG")" "docker "
#   }
#
# tests/run.sh calls each test_* function in its own subshell, after
# setup_tmp (fresh $T) and cd to the repo directory ($ROOT). A failing
# assertion ends the subshell with status 1; skip ends it with status 77.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"

_fail() {
  echo "ASSERT: $*" >&2
  exit 1
}

# Fresh temp directory $T with $T/bin first in PATH, and $STUB_LOG.
setup_tmp() {
  T="$(mktemp -d "${TMPDIR:-/tmp}/fp5-test.XXXXXX")"
  # Physical path: on macOS TMPDIR ends with '/' and /var is a link to
  # /private/var, while the code under test uses pwd -P.
  T="$(cd "$T" && pwd -P)"
  mkdir -p "$T/bin"
  STUB_LOG="$T/stub.log"
  : > "$STUB_LOG"
  PATH="$T/bin:$PATH"
  export T STUB_LOG PATH
}

cleanup_tmp() {
  [ -n "${T:-}" ] && rm -rf "$T"
  return 0
}

skip() {
  echo "SKIP-REASON: $*" >&2
  exit 77
}

assert_eq() {
  [ "$1" = "$2" ] || _fail "${3:-assert_eq}: expected '$1', got '$2'"
}

assert_contains() {
  case "$1" in
    *"$2"*) ;;
    *) _fail "does not contain '$2': $1" ;;
  esac
}

assert_not_contains() {
  case "$1" in
    *"$2"*) _fail "unexpectedly contains '$2': $1" ;;
  esac
}

# assert_status <code> <cmd...>: runs cmd (stdout and stderr go to $OUT).
assert_status() {
  local want="$1" rc=0
  shift
  OUT="$("$@" 2>&1)" || rc=$?
  [ "$rc" = "$want" ] || _fail "Status $rc instead of $want for '$*': $OUT"
}

# make_stub <name> [<exit> [<stdout>]]: stub in $T/bin. Writes "name args"
# to $STUB_LOG and stdin to $STUB_LOG.<name>.stdin.
make_stub() {
  local name="$1" code="${2:-0}" out="${3:-}"
  {
    echo '#!/usr/bin/env bash'
    echo 'echo "'"$name"' $*" >> "$STUB_LOG"'
    echo 'if [ -p /dev/stdin ] || [ -f /dev/stdin ]; then cat >> "$STUB_LOG.'"$name"'.stdin"; fi'
    [ -n "$out" ] && printf 'printf "%%s\\n" %q\n' "$out"
    echo "exit $code"
  } > "$T/bin/$name"
  chmod +x "$T/bin/$name"
}
