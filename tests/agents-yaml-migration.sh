#!/bin/bash
# Read-only native-removal preview: no apply, installers, secrets or real home writes.
# Light machines must retain existing configs; full machines remove only their legacy target.
set -euo pipefail

SRC="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0 fail=0

preview() {
	local os=$1 light=$2 case_dir="$T/$1-$2"
	local home="$case_dir/home" cfg="$case_dir/config.toml" data
	mkdir -p "$case_dir/source" "$home/.config/agents/instructions" "$home/AppData/Roaming/agents/instructions"
	printf '[data]\nlight = %s\nwork = false\nharnesses = []\nbwsProjectId = ""\n' "$light" > "$cfg"
	printf 'legacy = true\n' > "$home/.config/agents/config.toml"
	printf 'legacy = true\n' > "$home/AppData/Roaming/agents/config.toml"
	printf 'user layer\n' > "$home/.config/agents/instructions/user.md"
	printf 'user layer\n' > "$home/AppData/Roaming/agents/instructions/user.md"
	data="{\"chezmoi\":{\"os\":\"$os\"}}"
	for target in .chezmoiignore .chezmoiremove; do
		HOME="$home" XDG_CONFIG_HOME="$case_dir/xdg" XDG_CACHE_HOME="$case_dir/cache" XDG_STATE_HOME="$case_dir/state" \
			chezmoi --config "$cfg" --source "$SRC" --destination "$home" --override-data "$data" execute-template \
			< "$SRC/home/$target" > "$case_dir/source/$target"
	done
	HOME="$home" XDG_CONFIG_HOME="$case_dir/xdg" XDG_CACHE_HOME="$case_dir/cache" XDG_STATE_HOME="$case_dir/state" \
		chezmoi --config "$cfg" --source "$case_dir/source" --destination "$home" --persistent-state "$case_dir/state.db" \
		--no-tty --no-pager diff > "$case_dir/diff"
}

for os in darwin linux windows; do
	for light in false true; do
		preview "$os" "$light"
		out="$T/$os-$light/diff"
		if [ "$light" = true ]; then
			if [ ! -s "$out" ]; then
				pass=$((pass + 1))
			else
				echo "FAIL $os/light: ignored agents config must not be scheduled for deletion"
				cat "$out"
				fail=$((fail + 1))
			fi
		else
			target=.config/agents/config.toml
			[ "$os" != windows ] || target=AppData/Roaming/agents/config.toml
			if [ "$(grep -c '^diff --git ' "$out")" = 1 ] && grep -q "^diff --git a/$target b/$target$" "$out"; then
				pass=$((pass + 1))
			else
				echo "FAIL $os/full: removal preview must contain exactly $target"
				cat "$out"
				fail=$((fail + 1))
			fi
		fi
	done
done

echo "agents-yaml-migration: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
