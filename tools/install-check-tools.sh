#!/bin/sh
set -eu

src=$1
tools_dir=$2
platform=$3
registry="$src/.chezmoidata/packages.toml"

toml() {
    awk -v sec="$2" -v key="$3" '/^\[/ { s = $0; gsub(/[][ ]/, "", s); next }
        s == sec { k = $1; gsub(/"/, "", k); if (k == key) { v = $3; gsub(/"/, "", v); print v; exit } }' "$1"
}

mkdir -p "$tools_dir"
chezmoi_version=$(toml .github/tools.toml tools chezmoi)
curl -fsSL https://get.chezmoi.io | sh -s -- -b "$tools_dir" -t "v$chezmoi_version"

for name in chezmoi-dots agents; do
    version=$(toml "$registry" "release.$name" version)
    target=$(toml "$registry" "release.$name.target" "$platform")
    sum=$(toml "$registry" "release.$name.sha256" "$platform")
    case "$sum" in
        ""|*[!0-9a-f]*) echo "no valid sha256 for $name on $platform in $registry" >&2; exit 1 ;;
    esac
    [ ${#sum} -eq 64 ] || { echo "no valid sha256 for $name on $platform in $registry" >&2; exit 1; }
    url=$(toml "$registry" "release.$name" url | sed -e "s/{version}/$version/g" -e "s/{target}/$target/g")
    curl -fsSL "$url" -o "$tools_dir/$name.part"
    got=$(sha256sum "$tools_dir/$name.part" 2>/dev/null || shasum -a 256 "$tools_dir/$name.part")
    got=${got%% *}
    [ "$got" = "$sum" ] || { echo "sha256 mismatch for $name: got $got, want $sum" >&2; exit 1; }
    chmod +x "$tools_dir/$name.part"
    mv "$tools_dir/$name.part" "$tools_dir/$name"
    echo "installed $name $version"
done
