#!/bin/bash
# raphant fork: atomically publishes built desktop artifacts from release-fork/ into the
# local Tailscale HTTPS update mirror (~/.local/share/t3code-fork/feed by default).
# Usage: fork/publish-feed.sh [linux|mac] [release-dir]
set -euo pipefail
cd "$(dirname "$0")/.."

platform=${1:-linux}
release_dir=${2:-"$PWD/release-fork"}
feed_dir=${T3CODE_FORK_FEED_DIR:-"$HOME/.local/share/t3code-fork/feed"}

case "$platform" in
  linux) candidates=(nightly-linux.yml latest-linux.yml) ;;
  mac) candidates=(nightly-mac.yml latest-mac.yml) ;;
  *) echo "usage: fork/publish-feed.sh [linux|mac] [release-dir]" >&2; exit 2 ;;
esac

manifest=""
for name in "${candidates[@]}"; do
  if [[ -f "$release_dir/$name" ]]; then
    manifest="$name"
    break
  fi
done
if [[ -z "$manifest" ]]; then
  echo "publish-feed: no manifest (${candidates[*]}) found in $release_dir" >&2
  exit 1
fi

manifest_path="$release_dir/$manifest"
version=$(awk -F': *' '$1 == "version" { print $2; exit }' "$manifest_path" | tr -d "'\"")
if [[ -z "$version" ]]; then
  echo "publish-feed: could not read version from $manifest_path" >&2
  exit 1
fi

mapfile -t assets < <(awk '/^[[:space:]]*-[[:space:]]*url:[[:space:]]*/ { sub(/^[[:space:]]*-[[:space:]]*url:[[:space:]]*/, ""); gsub(/[\r'\''"]/, ""); print }' "$manifest_path")
if [[ ${#assets[@]} -eq 0 ]]; then
  echo "publish-feed: no asset urls found in $manifest_path" >&2
  exit 1
fi

mkdir -p "$feed_dir"

install_atomic() {
  local src=$1 dst=$2 tmp
  tmp="$feed_dir/.$(basename "$dst").tmp.$$"
  cp -f "$src" "$tmp"
  chmod 0644 "$tmp"
  mv -f "$tmp" "$dst"
}

# Stage all binaries (+ optional blockmaps) before updating the manifest so polling clients
# never read a manifest referencing an incomplete or missing file.
keep_assets=()
for asset in "${assets[@]}"; do
  src="$release_dir/$asset"
  if [[ ! -f "$src" ]]; then
    echo "publish-feed: missing asset $src referenced by $manifest" >&2
    exit 1
  fi
  install_atomic "$src" "$feed_dir/$asset"
  keep_assets+=("$asset")
  if [[ -f "$src.blockmap" ]]; then
    install_atomic "$src.blockmap" "$feed_dir/$asset.blockmap"
    keep_assets+=("$asset.blockmap")
  fi
done

install_atomic "$manifest_path" "$feed_dir/$manifest"

# Prune older versioned installers for this platform so the mirror directory stays bounded.
if [[ "$platform" == "linux" ]]; then
  for existing in "$feed_dir"/T3-Code-*.deb; do
    [[ -e "$existing" ]] || continue
    base=$(basename "$existing")
    keep=false
    for kept in "${keep_assets[@]}"; do
      [[ "$base" == "$kept" ]] && keep=true && break
    done
    [[ "$keep" == false ]] && rm -f "$existing"
  done
elif [[ "$platform" == "mac" ]]; then
  for existing in "$feed_dir"/T3-Code-*.zip "$feed_dir"/T3-Code-*.zip.blockmap "$feed_dir"/T3-Code-*.dmg; do
    [[ -e "$existing" ]] || continue
    base=$(basename "$existing")
    keep=false
    for kept in "${keep_assets[@]}"; do
      [[ "$base" == "$kept" ]] && keep=true && break
    done
    [[ "$keep" == false ]] && rm -f "$existing"
  done
fi

echo "Published $platform $version to $feed_dir ($manifest: ${keep_assets[*]})"
