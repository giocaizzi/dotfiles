# Repo checks. The registries, the config template and every rendered script, alias file
# and settings template are linted by the chezmoi-dots plugin (`chezmoi dots lint`),
# run against this checkout; it needs chezmoi to render.
ifeq ($(OS),Windows_NT)
# Git for Windows provides the POSIX shell required by the recipes, but does not add it to PATH.
# make cannot take a SHELL path with spaces (C:/Program Files): it finds sh.exe on PATH instead.
export PATH := $(shell git --exec-path)/../../../bin;$(PATH)
SHELL := sh.exe
# Git may retain CRLF in an existing working tree even when .gitattributes specifies LF.
SHELLCHECK_EXCLUDES := -e SC1017
endif

SHELLCHECK_EXCLUDES ?=
# The source state (.chezmoiroot); chezmoi --source . resolves it on its own.
SRC := home
DOTS := CHEZMOI_EXECUTABLE=chezmoi CHEZMOI_SOURCE_DIR="$(CURDIR)/$(SRC)" chezmoi-dots
# Where `make tools` installs the pinned CLIs the checks run: a repo-local, gitignored dir by
# default, never ~/.local/bin (override TOOLS_DIR to install there; CI does). TOOLS_PLATFORM
# (os/arch: darwin|linux / amd64|arm64) defaults to this machine's.
TOOLS_DIR ?= $(CURDIR)/.tools/bin
TOOLS_PLATFORM ?= $(shell uname -s | tr '[:upper:]' '[:lower:]')/$(shell uname -m | sed -e 's/x86_64/amd64/' -e 's/aarch64/arm64/')
AGENTS := agents
# rc files have no shebang and source runtime paths shellcheck cannot follow.
RC   := $(addprefix $(SRC)/,dot_bashrc dot_bash_profile dot_profile)
SH   := $(RC)
ZSH  := $(addprefix $(SRC)/,dot_zshrc dot_zprofile)
# The global git hooks deployed to ~/.config/git/hooks (POSIX sh).
HOOK_FILES := $(wildcard $(SRC)/dot_config/git/hooks/executable_*)
# settings.json is VS Code JSONC (comments), not strict JSON.
JSON := $(filter-out $(SRC)/dot_config/Code/User/settings.json,$(shell git ls-files '*.json' | xargs grep -L '{{'))

.PHONY: help tools lint lint-agents test test-syntax test-git-hooks test-secrets-gate test-pwsh-profile test-windows-bootstrap test-make-recipes test-tmux-template check check-fast aliases-audit

help: ## List targets
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "%-13s %s\n", $$1, $$2}'

# CI tools at the versions the repo pins: agents and chezmoi-dots from [release.*] in the package
# registry (checksum-verified), chezmoi from .github/tools.toml (its installer verifies it).
tools: ## Install the pinned chezmoi, chezmoi-dots and agents into TOOLS_DIR (default .tools/bin) for TOOLS_PLATFORM
	sh tools/install-check-tools.sh "$(SRC)" "$(TOOLS_DIR)" "$(TOOLS_PLATFORM)"

lint: ## shellcheck, validate JSON, lint registries, templates, and agents config
	shellcheck -s bash -e SC1090,SC1091 $(SHELLCHECK_EXCLUDES) $(RC)
	shellcheck -s sh $(HOOK_FILES)
	shellcheck -s sh tools/install-check-tools.sh tools/lint-agents.sh
	shellcheck -s bash tests/git-hooks.sh tests/secrets-gate.sh tests/make-recipes.sh tests/tmux-template.sh
	@for f in $(JSON); do jq empty "$$f" || { echo "invalid JSON: $$f"; exit 1; }; done
	@$(MAKE) --no-print-directory lint-agents
	$(DOTS) lint

# Render the agents config template and validate it with the agents CLI, hermetically: explicit
# chezmoi data (no chezmoi config, a temp HOME/XDG) for both profiles with every harness selected.
# The layers come from the rendered config; each is the plain source layer, or an empty stand-in
# where the source is encrypted (*.age). Skipped when agents is not installed.
HARNESSES := claude copilot vscode codex opencode pi omp antigravity

lint-agents:
	sh tools/lint-agents.sh "$(SRC)" "$(CURDIR)" "$(AGENTS)" "$(HARNESSES)"

aliases-audit: ## List live shell aliases the registry does not account for
	$(DOTS) audit aliases

test: test-syntax test-git-hooks test-secrets-gate test-pwsh-profile test-windows-bootstrap test-make-recipes test-tmux-template ## Syntax-check shells and run the repository tests

test-git-hooks: ## Test the global git hooks (stub gitleaks, throwaway repos)
	bash tests/git-hooks.sh

test-secrets-gate: ## Test when chezmoi manages the env secrets files (stub binaries, chezmoi managed)
	bash tests/secrets-gate.sh

test-make-recipes: ## Test the extracted Makefile helpers with isolated fixtures
	bash tests/make-recipes.sh

test-tmux-template: ## Render tmux config for each OS and check OS-specific options
	bash tests/tmux-template.sh

test-pwsh-profile: ## Test Windows PowerShell profile links in an isolated Documents fixture
	@if command -v pwsh >/dev/null 2>&1; then \
		pwsh -NoLogo -NoProfile -File tests/pwsh-profile.ps1; \
	else \
		echo "Skipping PowerShell profile link tests: pwsh is not installed."; \
	fi

test-windows-bootstrap: ## Test Windows user PATH and IT-managed Azure CLI setup
	@if command -v pwsh >/dev/null 2>&1; then \
		pwsh -NoLogo -NoProfile -File tests/windows-bootstrap.ps1; \
	else \
		echo "Skipping Windows bootstrap tests: pwsh is not installed."; \
	fi

test-syntax: ## Syntax-check bash and zsh files
	@for f in $(SH); do bash -n "$$f" || exit 1; done
	@if command -v zsh >/dev/null 2>&1; then \
		for f in $(ZSH); do zsh -n "$$f" || exit 1; done; \
	elif [ "$(OS)" = "Windows_NT" ]; then \
		echo "Skipping zsh syntax checks on Windows: zsh is not installed."; \
	else \
		echo "zsh is required to syntax-check zsh files."; exit 1; \
	fi

check: lint test ## lint + test

# The guard plugin's stop hook prefers check-fast: no plugin tests.
check-fast: lint test-syntax ## lint + syntax checks
