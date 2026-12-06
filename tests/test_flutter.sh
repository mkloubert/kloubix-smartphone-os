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

# Tests for "./fp5 flutter-deploy" (lib/flutter.sh), the fp5-flutter image
# check and the phase 3 hook. docker, ssh and rsync are PATH stubs.

# _docker_stub: remembers the fp5.builder-hash label of each "docker build"
# per tag and prints it on "docker image inspect" (exit 1 if never built).
_docker_stub() {
  cat > "$T/bin/docker" <<'STUB'
#!/usr/bin/env bash
echo "docker $*" >> "$STUB_LOG"
case "$1" in
  image)
    f="$T/label.$(printf '%s' "${!#}" | tr ':/' '__')"
    [ -f "$f" ] || exit 1
    cat "$f"
    ;;
  build)
    label="" tag=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --label) label="${2#fp5.builder-hash=}"; shift ;;
        -t) tag="$2"; shift ;;
      esac
      shift
    done
    echo "$label" > "$T/label.$(printf '%s' "$tag" | tr ':/' '__')"
    ;;
  run) [ -z "${RUN_OUT:-}" ] || printf '%s\n' "$RUN_OUT" ;;
esac
exit 0
STUB
  chmod +x "$T/bin/docker"
}

# _fsetup: config, stubs and a project with pubspec.yaml and a fake bundle.
_fsetup() {
  echo "ssh-ed25519 AAAA test@mac" > "$T/key.pub"
  printf 'FP5_USER=tester\nFP5_SSH_PUBKEY_FILE=%s\nFP5_OUT=%s\n' "$T/key.pub" "$T/out" > "$T/conf"
  export FP5_CONFIG="$T/conf"
  KH="-o UserKnownHostsFile=\"$T/out/known_hosts\""
  _docker_stub
  make_stub ssh 0
  make_stub rsync 0
  P="$(cd "$T" && pwd -P)/proj"
  B="$P/build/linux/arm64/release/bundle"
  mkdir -p "$B/lib"
  printf 'name: hello_fp5\ndescription: test app\n' > "$P/pubspec.yaml"
  touch "$B/hello_fp5"
  chmod +x "$B/hello_fp5"
}

test_name_from_pubspec() {
  _fsetup
  assert_status 0 ./fp5 flutter-deploy "$P"
  local line
  line="$(grep '^rsync ' "$STUB_LOG")"
  assert_eq "rsync -a --delete -e ssh -o StrictHostKeyChecking=accept-new -o 'UserKnownHostsFile=\"$T/out/known_hosts\"' $B/ tester@10.66.0.1:apps/hello_fp5/" "$line"
  assert_contains "$(cat "$STUB_LOG")" "ssh -o StrictHostKeyChecking=accept-new $KH tester@10.66.0.1 mkdir -p apps/hello_fp5 .local/share/applications"
}

test_docker_build_command() {
  _fsetup
  RUN_OUT='{ "frameworkVersion": "3.38.1", "channel": "stable" }' assert_status 0 ./fp5 flutter-deploy "$P"
  local log
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "docker run --rm --platform linux/arm64 -v $P:/app -v fp5-pub-cache:/root/.pub-cache -w /app fp5-flutter:latest sh -c flutter build linux --release; rc=\$?"
  assert_contains "$log" 'owner="$(stat -c %u:%g /app)"'
  assert_contains "$log" 'chown -R "$owner" "/app/$p"'
  assert_contains "$log" "for p in build .dart_tool linux/flutter/ephemeral pubspec.lock"
  assert_contains "$log" 'exit $rc'
  assert_contains "$OUT" "Built with Flutter 3.38.1"
}

test_missing_pubspec_name() {
  _fsetup
  printf 'description: no name\n' > "$P/pubspec.yaml"
  assert_status 1 ./fp5 flutter-deploy "$P"
  assert_contains "$OUT" "name:"
  assert_not_contains "$(cat "$STUB_LOG")" "docker run"
  assert_not_contains "$(cat "$STUB_LOG")" "ssh"
}

test_invalid_pubspec_name() {
  _fsetup
  printf 'name: "x; rm -rf ~"\n' > "$P/pubspec.yaml"
  assert_status 1 ./fp5 flutter-deploy "$P"
  assert_contains "$OUT" "not a valid"
  assert_not_contains "$(cat "$STUB_LOG")" "ssh"
  assert_not_contains "$(cat "$STUB_LOG")" "rsync -a"
}

test_quoted_pubspec_name_with_comment() {
  _fsetup
  printf "name: 'hello_fp5'  # the app\r\n" > "$P/pubspec.yaml"
  assert_status 0 ./fp5 flutter-deploy "$P"
  assert_contains "$(cat "$STUB_LOG")" "tester@10.66.0.1:apps/hello_fp5/"
}

test_deps_installed_when_file_present() {
  _fsetup
  printf '# comment line: secret storage\nlibsecret-1-0  # for the keyring\n\n' > "$P/fp5-deps.txt"
  assert_status 0 ./fp5 flutter-deploy "$P"
  local log
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "ssh -t -o StrictHostKeyChecking=accept-new $KH tester@10.66.0.1 sudo apt-get install -y --no-install-recommends libsecret-1-0"
  assert_not_contains "$log" "comment"
  assert_not_contains "$log" "keyring"
}

test_no_deps_file_no_apt() {
  _fsetup
  assert_status 0 ./fp5 flutter-deploy "$P"
  assert_not_contains "$(cat "$STUB_LOG")" "apt-get"
}

test_invalid_dep_name_aborts() {
  _fsetup
  printf 'libfoo1\nfoo;reboot\n' > "$P/fp5-deps.txt"
  assert_status 1 ./fp5 flutter-deploy "$P"
  assert_contains "$OUT" "foo;reboot"
  assert_not_contains "$(cat "$STUB_LOG")" "ssh"
}

test_desktop_file_content() {
  _fsetup
  assert_status 0 ./fp5 flutter-deploy "$P"
  local d
  d="$(cat "$STUB_LOG.ssh.stdin")"
  assert_contains "$d" "[Desktop Entry]"
  assert_contains "$d" "Exec=/home/tester/apps/hello_fp5/hello_fp5"
  assert_contains "$d" "Type=Application"
  assert_contains "$d" "Name=hello_fp5"
  assert_contains "$d" "Categories=Development;"
  assert_contains "$d" "Terminal=false"
  assert_not_contains "$d" "Icon="
  assert_contains "$(cat "$STUB_LOG")" "tester@10.66.0.1 cat > .local/share/applications/hello_fp5.desktop"
}

test_desktop_file_icon_when_bundle_has_one() {
  _fsetup
  touch "$B/icon.png"
  assert_status 0 ./fp5 flutter-deploy "$P"
  assert_contains "$(cat "$STUB_LOG.ssh.stdin")" "Icon=/home/tester/apps/hello_fp5/icon.png"
}

test_wrong_arch_bundle_message() {
  _fsetup
  rm -rf "$P/build/linux/arm64"
  mkdir -p "$P/build/linux/x64/release/bundle"
  assert_status 1 ./fp5 flutter-deploy "$P"
  assert_contains "$OUT" "x64"
  assert_not_contains "$(cat "$STUB_LOG")" "rsync -a"
}

test_missing_binary_in_bundle() {
  _fsetup
  rm "$B/hello_fp5"
  assert_status 1 ./fp5 flutter-deploy "$P"
  assert_contains "$OUT" "BINARY_NAME"
  assert_not_contains "$(cat "$STUB_LOG")" "rsync -a"
}

test_hint_and_no_run() {
  _fsetup
  assert_status 0 ./fp5 flutter-deploy "$P"
  assert_contains "$OUT" "Phosh"
  assert_status 0 ./fp5 flutter-deploy --no-run "$P"
  assert_not_contains "$OUT" "Phosh"
}

test_usage_and_missing_dir() {
  _fsetup
  assert_status 2 ./fp5 flutter-deploy
  assert_contains "$OUT" "Usage: ./fp5 flutter-deploy"
  assert_status 2 ./fp5 flutter-deploy "$P" --bogus
  assert_status 1 ./fp5 flutter-deploy "$T/nothing"
  assert_contains "$OUT" "$T/nothing"
  assert_eq "" "$(cat "$STUB_LOG")"
}

test_flutter_image_built_on_builder_with_channel() {
  _fsetup
  echo "FP5_FLUTTER_CHANNEL=beta" >> "$T/conf"
  assert_status 0 ./fp5 flutter-deploy "$P"
  local log
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "-t fp5-builder:latest -f $ROOT/builder/Dockerfile"
  assert_contains "$log" "--build-arg FLUTTER_CHANNEL=beta"
  assert_contains "$log" "-t fp5-flutter:latest -f $ROOT/builder/flutter.Dockerfile"
  # The base image is built first.
  assert_contains "$(grep '^docker build' "$STUB_LOG" | head -n 1)" "fp5-builder:latest"
}

test_invalid_channel_aborts() {
  _fsetup
  echo 'FP5_FLUTTER_CHANNEL="x y"' >> "$T/conf"
  assert_status 1 ./fp5 flutter-deploy "$P"
  assert_contains "$OUT" "FP5_FLUTTER_CHANNEL"
  assert_not_contains "$(cat "$STUB_LOG")" "docker"
}

# The fp5-flutter image is rebuilt when the channel or the base builder
# files change, and not when nothing changed.
test_flutter_image_rebuild_rules() {
  _docker_stub
  mkdir -p "$T/r/builder"
  cp builder/Dockerfile builder/flutter.Dockerfile "$T/r/builder/"
  . lib/common.sh
  . lib/flutter.sh
  local FP5_ROOT="$T/r" n
  ensure_flutter_image stable > /dev/null
  assert_eq 2 "$(grep -c '^docker build' "$STUB_LOG")" "first run builds both"
  ensure_flutter_image stable > /dev/null
  assert_eq 2 "$(grep -c '^docker build' "$STUB_LOG")" "nothing changed"
  ensure_flutter_image beta > /dev/null
  assert_eq 3 "$(grep -c '^docker build' "$STUB_LOG")" "channel changed"
  assert_contains "$(grep '^docker build' "$STUB_LOG" | tail -n 1)" "fp5-flutter:latest"
  echo "# changed" >> "$T/r/builder/Dockerfile"
  ensure_flutter_image beta > /dev/null
  n="$(grep -c '^docker build' "$STUB_LOG")"
  assert_eq 5 "$n" "base changed: both rebuilt"
}

# ensure_image without build args keeps the plain builder hash as label.
test_ensure_image_plain_label_unchanged() {
  _docker_stub
  . lib/common.sh
  local FP5_ROOT="$ROOT"
  ensure_image fp5-builder:latest Dockerfile > /dev/null
  assert_eq "$(builder_hash Dockerfile)" "$(cat "$T/label.fp5-builder_latest")"
  assert_not_contains "$(cat "$STUB_LOG")" "--build-arg"
}

test_integration_flutter_smoke_builds_both_images() {
  _docker_stub
  assert_status 0 ./fp5 test --integration flutter_smoke
  local log
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "-t fp5-builder:latest"
  assert_contains "$log" "--build-arg FLUTTER_CHANNEL=stable"
  assert_contains "$log" "fp5-flutter:latest bash /fp5/tests/integration/test_flutter_smoke.sh"
}

# --- phase 3 hook ---

_hook_setup() {
  make_stub chroot 0
  make_stub runuser 0
  make_stub git 0
  R="$T/root"
  mkdir -p "$R/etc" "$R/home/user"
  printf 'root:x:0:0::/root:/bin/bash\nuser:x:1000:1000::/home/user:/bin/bash\n' > "$R/etc/passwd"
  printf '# skel\n' > "$R/home/user/.profile"
}

HOOK=device/usr/share/fp5/hooks/phase3.sh
PATH_LINE='export PATH="$HOME/flutter/bin:$PATH"'

test_phase3_without_sdk_does_nothing() {
  _hook_setup
  FP5_ROOT="$R" FP5_WITH_SDK= assert_status 0 bash "$HOOK" "$R"
  assert_eq "" "$(cat "$STUB_LOG")"
  assert_eq "# skel" "$(cat "$R/home/user/.profile")"
}

test_phase3_sdk_clones_flutter_and_sets_path_once() {
  _hook_setup
  FP5_ROOT="$R" FP5_WITH_SDK=1 assert_status 0 bash "$HOOK" "$R"
  assert_eq "chroot $R runuser -u user -- env HOME=/home/user git -C /home/user clone --depth 1 -b stable https://github.com/flutter/flutter.git /home/user/flutter" "$(cat "$STUB_LOG")"
  assert_eq "# skel
$PATH_LINE" "$(cat "$R/home/user/.profile")"
  # Second run: flutter exists now, the PATH line is not added again.
  mkdir "$R/home/user/flutter"
  : > "$STUB_LOG"
  FP5_ROOT="$R" FP5_WITH_SDK=1 assert_status 0 bash "$HOOK" "$R"
  assert_eq "" "$(cat "$STUB_LOG")"
  assert_eq 1 "$(grep -cxF "$PATH_LINE" "$R/home/user/.profile")" "PATH lines"
}

test_phase3_sdk_creates_missing_profile() {
  _hook_setup
  rm "$R/home/user/.profile"
  FP5_ROOT="$R" FP5_WITH_SDK=1 assert_status 0 bash "$HOOK" "$R"
  assert_eq "$PATH_LINE" "$(cat "$R/home/user/.profile")"
}

test_phase3_sdk_without_uid_1000_fails() {
  _hook_setup
  printf 'root:x:0:0::/root:/bin/bash\nother:x:1001:1001::/home/other:/bin/bash\n' > "$R/etc/passwd"
  FP5_ROOT="$R" FP5_WITH_SDK=1 assert_status 1 bash "$HOOK" "$R"
  assert_contains "$OUT" "UID 1000"
  assert_eq "" "$(cat "$STUB_LOG")"
}

test_phase3_sdk_clone_failure_fails() {
  _hook_setup
  make_stub chroot 1
  FP5_ROOT="$R" FP5_WITH_SDK=1 assert_status 1 bash "$HOOK" "$R"
  assert_contains "$OUT" "git clone"
  assert_eq "# skel" "$(cat "$R/home/user/.profile")"
}

# Phone branch: <DIR> is "/", so git runs with runuser and without chroot.
# FP5_TEST_FSROOT points the file access to $R (no root needed).
test_phase3_sdk_on_phone_uses_runuser_without_chroot() {
  _hook_setup
  FP5_TEST_FSROOT="$R" FP5_ROOT=/ FP5_WITH_SDK=1 assert_status 0 bash "$HOOK" /
  assert_eq "runuser -u user -- env HOME=/home/user git -C /home/user clone --depth 1 -b stable https://github.com/flutter/flutter.git /home/user/flutter" "$(cat "$STUB_LOG")"
  assert_eq "# skel
$PATH_LINE" "$(cat "$R/home/user/.profile")"
}

test_rsync_missing_on_phone() {
  _fsetup
  cat > "$T/bin/ssh" <<'STUB'
#!/usr/bin/env bash
echo "ssh $*" >> "$STUB_LOG"
case "$*" in *"command -v rsync"*) exit 1 ;; esac
exit 0
STUB
  chmod +x "$T/bin/ssh"
  assert_status 1 ./fp5 flutter-deploy "$P"
  assert_contains "$OUT" "rsync is missing on the phone. Run 'sudo fp5-phase 3' on the phone first."
  assert_not_contains "$(cat "$STUB_LOG")" "docker run"
  assert_not_contains "$(cat "$STUB_LOG")" "rsync -a"
}

test_phone_unreachable() {
  _fsetup
  make_stub ssh 255
  assert_status 1 ./fp5 flutter-deploy "$P"
  assert_contains "$OUT" "Cannot connect to the phone"
  assert_not_contains "$(cat "$STUB_LOG")" "docker run"
}

test_rsync_checked_on_phone() {
  _fsetup
  assert_status 0 ./fp5 flutter-deploy "$P"
  assert_contains "$(cat "$STUB_LOG")" "ssh -o StrictHostKeyChecking=accept-new $KH tester@10.66.0.1 command -v rsync"
}

test_unreadable_deps_file_aborts() {
  [ "$(id -u)" != 0 ] || skip "root can read every file"
  _fsetup
  printf 'libfoo1\n' > "$P/fp5-deps.txt"
  chmod 000 "$P/fp5-deps.txt"
  assert_status 1 ./fp5 flutter-deploy "$P"
  assert_contains "$OUT" "Cannot read"
  assert_not_contains "$(cat "$STUB_LOG")" "ssh"
}

# The demo app in examples/fp5_demo must be deployable with ./fp5 flutter-deploy.
test_demo_app_is_deployable() {
  local d="$ROOT/examples/fp5_demo" name
  [ -f "$d/pubspec.yaml" ] || _fail "examples/fp5_demo/pubspec.yaml is missing"
  [ -f "$d/lib/main.dart" ] || _fail "examples/fp5_demo/lib/main.dart is missing"
  # shellcheck source=/dev/null
  name="$(. "$ROOT/lib/flutter.sh" && _pubspec_name "$d/pubspec.yaml")"
  assert_eq "fp5_demo" "$name" "demo app name"
  # flutter create makes linux/ and build/; they are not our files.
  assert_contains "$(cat "$d/.gitignore")" "/linux/"
  assert_contains "$(cat "$d/.gitignore")" "/build/"
  assert_contains "$(cat "$d/README.md")" "flutter create --platforms=linux --project-name fp5_demo ."
}

# FP5_HOST from the environment wins over fp5.conf (for example Wi-Fi instead of USB).
test_env_host_wins_over_config() {
  _fsetup
  echo "FP5_HOST=10.66.0.1" >> "$T/conf"
  FP5_HOST=192.168.1.16 assert_status 0 ./fp5 flutter-deploy "$P"
  assert_contains "$(grep '^rsync ' "$STUB_LOG")" "tester@192.168.1.16:apps/hello_fp5/"
}

# Without FP5_HOST in the environment, fp5.conf is used.
test_config_host_without_env() {
  _fsetup
  echo "FP5_HOST=10.66.0.7" >> "$T/conf"
  unset FP5_HOST
  assert_status 0 ./fp5 flutter-deploy "$P"
  assert_contains "$(grep '^rsync ' "$STUB_LOG")" "tester@10.66.0.7:apps/hello_fp5/"
}
