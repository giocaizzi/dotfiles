#!/bin/bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fixture/home/.chezmoidata" "$tmp/fixture/.github"
export TRACE="$tmp/trace"
export PATH="$tmp/bin:$PATH"

cat > "$tmp/bin/curl" <<'EOF'
#!/bin/sh
set -eu
url=
out=
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) out=$2; shift 2 ;;
        https://*) url=$1; shift ;;
        *) shift ;;
    esac
done
if [ "$url" = https://get.chezmoi.io ]; then
    cat <<'INSTALLER'
#!/bin/sh
printf 'chezmoi installer %s\n' "$*" >> "$TRACE"
INSTALLER
else
    case "$url" in
        https://fixture/chezmoi-dots/1.2/amd64) payload=dots ;;
        https://fixture/agents/2.3/amd64) payload=agents ;;
        *) echo "unexpected URL: $url" >&2; exit 1 ;;
    esac
    if [ "${BAD_DOWNLOAD:-}" = 1 ] && [ "$payload" = agents ]; then payload=corrupt; fi
    printf '%s' "$payload" > "$out"
fi
EOF
chmod +x "$tmp/bin/curl"
if command -v sha256sum >/dev/null 2>&1; then
    hash() { sha256sum; }
else
    hash() { shasum -a 256; }
fi
dots_sum=$(printf dots | hash | cut -d ' ' -f 1)
agents_sum=$(printf agents | hash | cut -d ' ' -f 1)
cat > "$tmp/fixture/.github/tools.toml" <<'EOF'
[tools]
chezmoi = "2.70.0"
EOF
cat > "$tmp/fixture/home/.chezmoidata/packages.toml" <<EOF
[release.chezmoi-dots]
version = "1.2"
url = "https://fixture/chezmoi-dots/{version}/{target}"
[release.chezmoi-dots.target]
"linux/amd64" = "amd64"
[release.chezmoi-dots.sha256]
"linux/amd64" = "$dots_sum"
[release.agents]
version = "2.3"
url = "https://fixture/agents/{version}/{target}"
[release.agents.target]
"linux/amd64" = "amd64"
[release.agents.sha256]
"linux/amd64" = "$agents_sum"
EOF

(
    cd "$tmp/fixture"
    sh "$repo/tools/install-check-tools.sh" home "$tmp/installed tools" linux/amd64
    [ "$(cat "$tmp/installed tools/chezmoi-dots")" = dots ]
    [ "$(cat "$tmp/installed tools/agents")" = agents ]
    grep -q '^chezmoi installer .* -t v2.70.0$' "$TRACE"
    if BAD_DOWNLOAD=1 sh "$repo/tools/install-check-tools.sh" home "$tmp/invalid" linux/amd64 > "$tmp/invalid.log" 2>&1; then
        echo 'A bad tool checksum was accepted' >&2
        exit 1
    fi
    grep -q 'sha256 mismatch for agents' "$tmp/invalid.log"
    [ ! -e "$tmp/invalid/agents" ]
)

cat > "$tmp/bin/fake-agents" <<'EOF'
#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$TRACE"
if [ "$1" = config ]; then
    [ "${FAIL_CONFIG:-}" != 1 ] || exit 1
    printf '%s\n' '{"instructions":{"layers":{"core":{},"personal":{},"work":{}}}}'
else
    for layer in core personal work; do
        if [ ! -f "$APPDATA/agents/instructions/$layer.md" ]; then
            echo "Missing fixture instruction: $APPDATA/agents/instructions/$layer.md" >&2
            exit 1
        fi
    done
    test -s "$APPDATA/agents/instructions/core.md"
fi
EOF
chmod +x "$tmp/bin/fake-agents"
cd "$repo"
sh tools/lint-agents.sh home "$repo" "$tmp/bin/fake-agents" 'claude copilot'
[ "$(grep -c '^check .* -profile work -harnesses claude,copilot$' "$TRACE")" -eq 1 ]
[ "$(grep -c '^check .* -profile personal -harnesses claude,copilot$' "$TRACE")" -eq 1 ]
[ "$(grep -c '^prompt check .* -profile ' "$TRACE")" -eq 2 ]
if FAIL_CONFIG=1 sh tools/lint-agents.sh home "$repo" "$tmp/bin/fake-agents" 'claude copilot' > "$tmp/lint-failure.log" 2>&1; then
    echo 'A failing agents config command was ignored' >&2
    exit 1
fi
echo 'Makefile helper tests passed.'
