#!/usr/bin/env bash
# Local quality gate: formatting, static analysis and unit tests.
# Run by Forgejo for pull requests and by scripts/release.sh before tagging.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
# The local Flutter SDK can be newer than the one pinned in .forgejo/image/Dockerfile
# and then rewrites pubspec.lock: keep the committed lockfile untouched.
lock=$(mktemp)
cp pubspec.lock "$lock"
trap 'cp "$lock" pubspec.lock; rm -f -- "$lock"' EXIT

dart format --output=none --set-exit-if-changed lib test integration_test
# Deprecation notices from a newer SDK are infos: warnings and errors still fail.
flutter analyze --no-fatal-infos
flutter test
