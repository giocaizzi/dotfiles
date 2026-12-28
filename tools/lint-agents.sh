#!/bin/sh
set -eu

src=$1
repo=$2
agents=$3
harnesses=$4

if ! command -v "$agents" >/dev/null 2>&1; then
    echo "Skipping agents config check: $agents is not installed."
    exit 0
fi

tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT
mkdir -p "$tmp/agents/instructions" "$tmp/home"
export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp" APPDATA="$tmp"
harness_list=$(printf '%s\n' "$harnesses" | tr ' ' ',')
harness_json=$(printf '%s\n' "$harnesses" | jq -R -c 'split(" ")')

for work in true false; do
    if [ "$work" = true ]; then profile=work; else profile=personal; fi
    data="{\"work\":$work,\"light\":false,\"harnesses\":$harness_json}"
    config="$tmp/config-$profile.yaml"
    chezmoi --config "$tmp/chezmoi.toml" --source "$repo" execute-template --override-data "$data" \
        < "$src/.chezmoitemplates/agents-config.yaml" > "$config"
    config_json=$("$agents" config show -json -file "$config")
    layers=$(printf '%s\n' "$config_json" | jq -r '.instructions.layers | keys[]')
    layers=$(printf '%s\n' "$layers" | tr -d '\r')
    for layer in $layers; do
        source="$src/dot_config/agents/instructions/$layer.md"
        if [ -f "$source" ]; then
            cp "$source" "$tmp/agents/instructions/"
        else
            : > "$tmp/agents/instructions/$layer.md"
        fi
    done
    echo "agents check ($profile)"
    "$agents" check -file "$config" -profile "$profile" -harnesses "$harness_list"
    "$agents" prompt check -file "$config" -profile "$profile" -harnesses "$harness_list" >/dev/null
done
