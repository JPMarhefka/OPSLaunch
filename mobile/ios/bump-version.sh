#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 || ! "$1" =~ ^(patch|minor|major)$ ]]; then
  printf 'usage: %s patch|minor|major\n' "$0" >&2
  exit 2
fi

script_dir="$(cd "$(dirname "$0")" && pwd)"
version_file="$script_dir/Version.xcconfig"
version_line="$(sed -nE 's/^MARKETING_VERSION[[:space:]]*=[[:space:]]*([0-9]+)\.([0-9]+)\.([0-9]+)[[:space:]]*$/\1 \2 \3/p' "$version_file")"
build_number="$(sed -nE 's/^CURRENT_PROJECT_VERSION[[:space:]]*=[[:space:]]*([0-9]+)[[:space:]]*$/\1/p' "$version_file")"

if [[ -z "$version_line" || -z "$build_number" ]]; then
  printf 'Version.xcconfig must contain a semantic version and integer build number\n' >&2
  exit 1
fi

read -r major minor patch <<< "$version_line"
case "$1" in
  major) major=$((major + 1)); minor=0; patch=0 ;;
  minor) minor=$((minor + 1)); patch=0 ;;
  patch) patch=$((patch + 1)) ;;
esac
build_number=$((build_number + 1))

tmp_file="$(mktemp "$version_file.XXXXXX")"
trap 'rm -f "$tmp_file"' EXIT
awk -v version="MARKETING_VERSION = $major.$minor.$patch" \
    -v build="CURRENT_PROJECT_VERSION = $build_number" \
    '/^MARKETING_VERSION[[:space:]]*=/ { print version; next }
     /^CURRENT_PROJECT_VERSION[[:space:]]*=/ { print build; next }
     { print }' "$version_file" > "$tmp_file"
mv "$tmp_file" "$version_file"
trap - EXIT
printf 'OPSLaunch version %s (%s)\n' "$major.$minor.$patch" "$build_number"
