#!/bin/bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
template="$repo/home/dot_config/tmux/tmux.conf.tmpl"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
: > "$tmp/chezmoi.toml"

if ! command -v chezmoi >/dev/null 2>&1; then
    echo "tmux template test requires chezmoi" >&2
    exit 1
fi

render() {
    local os=$1
    sed 's/\.chezmoi\.os/.testOS/g' "$template" |
        chezmoi --config "$tmp/chezmoi.toml" --source "$repo" execute-template \
            --override-data "{\"testOS\":\"$os\"}"
}

assert_option() {
    local os=$1 expected=$2 option=$3 rendered
    rendered=$(render "$os")
    if [ "$expected" = present ]; then
        if ! printf '%s\n' "$rendered" | grep -Fqx -- "$option"; then
            echo "FAIL $os: expected option '$option'" >&2
            return 1
        fi
    elif printf '%s\n' "$rendered" | grep -Fqx -- "$option"; then
        echo "FAIL $os: unexpected option '$option'" >&2
        return 1
    fi
}

for option in 'setw -g monitor-bell on' 'set -g extended-keys on'; do
    assert_option windows absent "$option"
    assert_option linux present "$option"
    assert_option darwin present "$option"
done

echo "tmux template OS option tests passed."
