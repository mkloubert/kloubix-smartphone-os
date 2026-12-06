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

# ./fp5 flutter-deploy: builds a Flutter Linux app for arm64 in the
# fp5-flutter image and copies it to the phone (Bash 3.2 compatible).
# Text from the project (app name, package names) is checked against strict
# patterns before it is used in a path or in a remote command.

FP5_FLUTTER_BUNDLE=build/linux/arm64/release/bundle

# Build command in the container (sh): build, then give the generated files
# back to the owner of /app and keep the exit code of the build.
# shellcheck disable=SC2016
FP5_FLUTTER_BUILD='flutter build linux --release; rc=$?
owner="$(stat -c %u:%g /app)"
for p in build .dart_tool linux/flutter/ephemeral pubspec.lock .flutter-plugins .flutter-plugins-dependencies; do
  if [ -e "/app/$p" ]; then chown -R "$owner" "/app/$p"; fi
done
exit $rc'

flutter_deploy_usage() {
  echo "Usage: ./fp5 flutter-deploy <project-dir> [--no-run]" >&2
  exit 2
}

# _matches <extended-regex> <text>: 0 if the whole one-line text matches.
_matches() {
  case "$2" in *$'\n'*) return 1 ;; esac
  printf '%s\n' "$2" | LC_ALL=C grep -Eq "$1"
}

# phone_ssh [-t] <remote command...>: ssh to the phone, like ./fp5 ssh
# (same options, see ssh_opts in lib/common.sh).
# Optional extra ssh options (no spaces inside one option) go in PHONE_SSH_OPTS.
phone_ssh() {
  local tty=""
  if [ "${1:-}" = -t ]; then
    tty=-t
    shift
  fi
  ssh_opts
  # shellcheck disable=SC2086
  ssh $tty ${PHONE_SSH_OPTS:-} "${FP5_SSH_ARGS[@]}" "$FP5_USER@$FP5_HOST" "$@"
}

_check_channel() {
  _matches '^[A-Za-z0-9._-]+$' "$1" \
    || die "FP5_FLUTTER_CHANNEL '$1' is not valid (for example: stable, beta)."
}

# ensure_flutter_image <channel>: makes sure fp5-builder (the base) and
# fp5-flutter are up to date. fp5-flutter is rebuilt when the channel or the
# base builder files change.
ensure_flutter_image() {
  _check_channel "$1"
  ensure_image fp5-builder:latest Dockerfile
  ensure_image fp5-flutter:latest flutter.Dockerfile "" \
    "FLUTTER_CHANNEL=$1" "FP5_BUILDER_HASH=$(builder_hash Dockerfile)"
}

# _pubspec_name <pubspec.yaml>: value of the top-level "name:" key
# (without quotes, comment and CR).
_pubspec_name() {
  tr -d '\r' < "$1" | sed -n 's/^name:[[:space:]]*//p' | head -n 1 \
    | sed -e 's/[[:space:]]#.*//' -e 's/[[:space:]]*$//' -e "s/^[\"']//" -e "s/[\"']\$//"
}

# _desktop_entry <name> <app-dir-on-phone> <icon-or-empty>
_desktop_entry() {
  echo "[Desktop Entry]"
  echo "Type=Application"
  echo "Name=$1"
  echo "Exec=$2/$1"
  echo "Terminal=false"
  echo "Categories=Development;"
  [ -z "$3" ] || echo "Icon=$3"
}

cmd_flutter_deploy() {
  local proj="" no_run="" name bundle found d deps="" raw p ver app icon="" rc
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-run) no_run=1 ;;
      -*) flutter_deploy_usage ;;
      *) [ -z "$proj" ] || flutter_deploy_usage; proj="$1" ;;
    esac
    shift
  done
  [ -n "$proj" ] || flutter_deploy_usage
  [ -d "$proj" ] || die "Project folder '$proj' was not found."
  proj="$(cd "$proj" && pwd -P)" || die "Cannot open the project folder."
  case "$proj" in
    *:*) die "The project path must not contain ':' (docker cannot mount it): $proj" ;;
  esac
  load_config
  _check_channel "$FP5_FLUTTER_CHANNEL"

  [ -f "$proj/pubspec.yaml" ] || die "'$proj/pubspec.yaml' is missing. Is this a Flutter project?"
  name="$(_pubspec_name "$proj/pubspec.yaml")"
  [ -n "$name" ] || die "pubspec.yaml has no 'name:' line."
  _matches '^[a-z][a-z0-9_]*$' "$name" \
    || die "'$name' in pubspec.yaml is not a valid app name (allowed: a-z, 0-9 and _, starting with a letter)."

  if [ -f "$proj/fp5-deps.txt" ]; then
    raw="$(sed 's/#.*//' "$proj/fp5-deps.txt")" || die "Cannot read '$proj/fp5-deps.txt'."
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      _matches '^[a-z0-9][a-z0-9+.-]+$' "$p" \
        || die "'$p' in fp5-deps.txt is not a valid Debian package name."
      deps="$deps $p"
    done <<DEPS
$(printf '%s\n' "$raw" | tr -d '\r' | tr -s ' \t' '\n\n')
DEPS
  fi

  require_cmd docker "Install and start Docker Desktop."
  require_cmd ssh "Install an SSH client."
  require_cmd rsync "Install rsync."
  docker info > /dev/null 2>&1 || die "Docker Desktop is not running. Please start it."

  # rsync must also exist on the phone (phase3.list). Check before the long build.
  rc=0
  phone_ssh command -v rsync < /dev/null > /dev/null || rc=$?
  [ "$rc" != 255 ] || die "Cannot connect to the phone at $FP5_USER@$FP5_HOST with ssh."
  [ "$rc" = 0 ] || die "rsync is missing on the phone. Run 'sudo fp5-phase 3' on the phone first."

  ensure_flutter_image "$FP5_FLUTTER_CHANNEL"

  info "Building $name for linux/arm64 in Docker ..."
  # The build runs as root. Afterwards the new files get the owner of /app
  # again (on Linux hosts they would belong to root).
  docker run --rm --platform linux/arm64 -v "$proj":/app -v fp5-pub-cache:/root/.pub-cache \
    -w /app fp5-flutter:latest sh -c "$FP5_FLUTTER_BUILD" \
    || die "flutter build linux failed."
  ver="$(docker run --rm --platform linux/arm64 fp5-flutter:latest flutter --version --machine 2> /dev/null \
    | sed -n 's/.*"frameworkVersion"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  [ -z "$ver" ] || info "Built with Flutter $ver"

  bundle="$proj/$FP5_FLUTTER_BUNDLE"
  if [ ! -d "$bundle" ]; then
    found=""
    for d in "$proj"/build/linux/*/release/bundle; do
      [ -d "$d" ] && found="$found ${d#"$proj"/}"
    done
    [ -z "$found" ] || die "There is no arm64 bundle ($FP5_FLUTTER_BUNDLE). Found:$found. This build is for another CPU; the phone needs arm64."
    die "The build made no bundle at '$bundle'."
  fi
  [ -f "$bundle/$name" ] \
    || die "The bundle has no program '$name'. BINARY_NAME in linux/CMakeLists.txt must be '$name' (the name in pubspec.yaml)."

  if [ -n "$deps" ]; then
    info "Installing packages from fp5-deps.txt on the phone:$deps"
    # Names are checked above. -t: sudo asks for the password.
    # shellcheck disable=SC2086
    phone_ssh -t sudo apt-get install -y --no-install-recommends $deps \
      || die "apt-get install on the phone failed."
  fi

  app="/home/$FP5_USER/apps/$name"
  [ ! -f "$bundle/icon.png" ] || icon="$app/icon.png"
  info "Copying $name to $FP5_USER@$FP5_HOST:apps/$name/ ..."
  phone_ssh mkdir -p "apps/$name" .local/share/applications < /dev/null \
    || die "Cannot create the app folder on the phone."
  ssh_opts
  rsync -a --delete -e "$FP5_RSYNC_SSH" "$bundle/" "$FP5_USER@$FP5_HOST:apps/$name/" \
    || die "rsync to the phone failed."
  _desktop_entry "$name" "$app" "$icon" \
    | phone_ssh "cat > .local/share/applications/$name.desktop" \
    || die "Cannot write the desktop file on the phone."

  info "Done: $app/$name"
  # There is never an autostart. --no-run only hides this hint.
  [ -n "$no_run" ] || echo "The app '$name' now appears in the Phosh app list. Start it there."
}
