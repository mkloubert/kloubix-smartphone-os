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

# Tests for "./fp5 test --integration <name>" (docker is a PATH stub).

# _docker_stub <inspect-exit> [<label>]: logs argv; "docker image inspect"
# prints <label> (default: the current builder hash) and exits with $1.
_docker_stub() {
  local label="${2-$(FP5_ROOT="$ROOT"; . lib/common.sh; builder_hash Dockerfile)}"
  cat > "$T/bin/docker" <<STUB
#!/usr/bin/env bash
echo "docker \$*" >> "\$STUB_LOG"
if [ "\$1 \$2" = "image inspect" ]; then echo "$label"; exit $1; fi
exit 0
STUB
  chmod +x "$T/bin/docker"
}

test_integration_runs_builder_image() {
  _docker_stub 0
  assert_status 0 ./fp5 test --integration rootfs
  local log
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "docker run --rm --privileged --platform linux/arm64 -v $ROOT:/fp5:ro fp5-builder:latest bash /fp5/tests/integration/test_rootfs.sh"
  assert_not_contains "$log" "docker build"
}

test_integration_builds_missing_image() {
  _docker_stub 1
  assert_status 0 ./fp5 test --integration image
  local log
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "docker build --platform linux/arm64 --label fp5.builder-hash="
  assert_contains "$log" " -t fp5-builder:latest -f $ROOT/builder/Dockerfile $ROOT/builder"
  assert_contains "$log" "fp5-builder:latest bash /fp5/tests/integration/test_image.sh"
}

test_integration_flutter_uses_flutter_image() {
  _docker_stub 0
  assert_status 0 ./fp5 test --integration flutter_smoke
  assert_contains "$(cat "$STUB_LOG")" "-v $ROOT:/fp5:ro fp5-flutter:latest bash /fp5/tests/integration/test_flutter_smoke.sh"
}

test_integration_passes_exit_code() {
  cat > "$T/bin/docker" <<'STUB'
#!/usr/bin/env bash
[ "$1" = run ] && exit 3
exit 0
STUB
  chmod +x "$T/bin/docker"
  assert_status 3 ./fp5 test --integration rootfs
}

test_integration_rejects_unknown_name() {
  _docker_stub 0
  assert_status 2 ./fp5 test --integration foo
  assert_contains "$OUT" "rootfs|image|flutter_smoke"
  assert_status 2 ./fp5 test --integration
  assert_eq "" "$(cat "$STUB_LOG")"
}

test_ensure_image_rebuilds_on_changed_builder_files() {
  _docker_stub 0 "old-hash"
  assert_status 0 ./fp5 test --integration rootfs
  assert_contains "$OUT" "builder files changed"
  assert_contains "$(cat "$STUB_LOG")" "docker image inspect --format {{ index .Config.Labels \"fp5.builder-hash\" }} fp5-builder:latest"
  assert_contains "$(cat "$STUB_LOG")" "docker build --platform linux/arm64 --label fp5.builder-hash="
}

test_builder_hash_covers_dockerfile_and_copied_files() {
  mkdir -p "$T/r/builder/conf"
  printf 'FROM x\nCOPY --chown=0:0 conf/a.txt /a\nCOPY conf /etc/conf\n' > "$T/r/builder/Dockerfile"
  echo one > "$T/r/builder/conf/a.txt"
  echo other > "$T/r/builder/unused.txt"
  . lib/common.sh
  local h1 h2 h3 h4
  h1="$(FP5_ROOT="$T/r" builder_hash Dockerfile)"
  assert_eq 64 "${#h1}" "hash length"
  echo changed > "$T/r/builder/unused.txt"
  h2="$(FP5_ROOT="$T/r" builder_hash Dockerfile)"
  assert_eq "$h1" "$h2" "a file that is not copied must not change the hash"
  echo two > "$T/r/builder/conf/a.txt"
  h3="$(FP5_ROOT="$T/r" builder_hash Dockerfile)"
  [ "$h3" != "$h2" ] || _fail "a copied file did not change the hash"
  echo "# x" >> "$T/r/builder/Dockerfile"
  h4="$(FP5_ROOT="$T/r" builder_hash Dockerfile)"
  [ "$h4" != "$h3" ] || _fail "the Dockerfile did not change the hash"
}
