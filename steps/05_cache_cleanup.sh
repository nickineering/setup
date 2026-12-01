# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154
#
# Purges caches across package managers (Homebrew, npm, uv, Go, nvm, pip,
# Poetry) and developer tooling (pre-commit, dprint, tldr, gh, puppeteer,
# Playwright, Cypress, node-gyp, Copilot, pyright).
# Gated on --clean flag — skipped on normal runs to keep things fast.
#
# For which caches are cleared outright, which are prompted for, and which are
# left alone, see docs/adr/0003-cache-cleanup-tiers.md.
: "${CLEAN_CACHES?}"

if [[ "$CLEAN_CACHES" != "true" ]]; then
	info "Skipped (use --clean to purge caches)"
else
	disk_before=$(df -k / | awk 'NR==2 {print $4}')
	trashed_kb=0

	# `|| true` is load-bearing: du exits 1 on an unreadable or vanished entry,
	# routine in a live cache tree, and this file is sourced under errexit.
	size_kb() {
		local size
		[[ -e "$1" ]] || {
			printf '0'
			return 0
		}
		size=$(du -sk "$1" 2>/dev/null | awk '{print $1}') || true
		printf '%s' "${size:-0}"
	}

	human_kb() {
		if [[ $1 -ge 1048576 ]]; then
			awk "BEGIN {printf \"%.1f GB\", $1/1048576}"
		elif [[ $1 -ge 1024 ]]; then
			awk "BEGIN {printf \"%.0f MB\", $1/1024}"
		else
			printf '%s KB' "$1"
		fi
	}

	purge_path() {
		local target="$1" label="$2" size
		[[ -e "$target" ]] || return 0
		size=$(size_kb "$target")
		trash "$target" >/dev/null 2>&1 || return 0
		trashed_kb=$((trashed_kb + size))
		info "$label"
	}

	# Version directories under $1 that are neither the newest nor named in the
	# trailing arguments.
	stale_versions() {
		local parent="$1"
		shift
		local -a protected=("$@")
		local dir base newest keeper
		[[ -d "$parent" ]] || return 0
		# `|| true` absorbs the SIGPIPE `head -1` deals sort under pipefail.
		newest=$(find "$parent" -mindepth 1 -maxdepth 1 -type d 2>/dev/null |
			sort -Vr | head -1) || true
		while IFS= read -r dir; do
			[[ -n "$dir" && "$dir" != "$newest" ]] || continue
			base=$(basename "$dir")
			for keeper in "${protected[@]+"${protected[@]}"}"; do
				[[ "$base" == "$keeper" ]] && continue 2
			done
			printf '%s\n' "$dir"
		done < <(find "$parent" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort -Vr)
	}

	prune_versions() {
		local parent="$1" label="$2"
		shift 2
		local dir
		while IFS= read -r dir; do
			[[ -n "$dir" ]] || continue
			purge_path "$dir" "$label: removed $(basename "$dir")"
		done < <(stale_versions "$parent" "$@")
	}

	# Highest installed version whose directory name matches $1 ("" means any).
	nvm_newest_matching() {
		local prefix="$1" dir base
		while IFS= read -r dir; do
			[[ -n "$dir" ]] || continue
			base=$(basename "$dir")
			[[ -z "$prefix" || "$base" == "$prefix" || "$base" == "$prefix".* ]] || continue
			printf '%s' "$base"
			return 0
		done < <(find "$HOME/.nvm/versions/node" -mindepth 1 -maxdepth 1 -type d \
			2>/dev/null | sort -Vr)
	}

	# nvm's default is an alias chain that need not end at a version directory,
	# and need not be the newest installed. Getting this wrong is silent: the
	# default loses its protection and gets trashed.
	nvm_default_version() {
		local alias_dir="$HOME/.nvm/alias" ref="default" hops=0
		while [[ -f "$alias_dir/$ref" && $hops -lt 10 ]]; do
			ref=$(<"$alias_dir/$ref")
			((hops++))
		done
		case "$ref" in
		v*.*.*) printf '%s' "$ref" ;;
		v*) nvm_newest_matching "$ref" ;;
		[0-9]*) nvm_newest_matching "v$ref" ;;
		node | stable | latest | '') nvm_newest_matching "" ;;
		esac
	}

	# Reads /dev/tty, not stdin, which run.sh's own caller may have redirected.
	# Named confirm_purge, not confirm: step files are sourced into run.sh's shell.
	confirm_purge() {
		local question="$1" reply
		# `[[ -r /dev/tty ]]` is a false positive without a controlling terminal,
		# so the device is opened for real. Order matters twice: before prompt(),
		# or a non-interactive run asks a question nobody can answer; and stderr
		# before stdin, or the open fails before 2> is installed and leaks.
		: 2>/dev/null </dev/tty || return 1
		prompt "$question [y/N]:"
		read -r -n 1 reply </dev/tty || {
			echo ""
			return 1
		}
		echo ""
		[[ "$reply" =~ ^[Yy]$ ]]
	}

	# $3 is a newline-separated path list. A group totalling nothing is skipped
	# without a prompt.
	purge_group() {
		local label="$1" recovery="$2" paths="$3" total=0 path
		while IFS= read -r path; do
			[[ -n "$path" ]] || continue
			total=$((total + $(size_kb "$path")))
		done <<<"$paths"
		[[ $total -gt 0 ]] || return 0
		if ! confirm_purge "Clear $label ($(human_kb "$total"))? Restored with: $recovery"; then
			info "$label: kept"
			return 0
		fi
		while IFS= read -r path; do
			[[ -n "$path" ]] || continue
			purge_path "$path" "$label: removed $(basename "$path")"
		done <<<"$paths"
	}

	# $3 is only measured, to size the prompt; everything after it is the command
	# that empties the cache. Always returns 0 — sourced under errexit.
	purge_group_native() {
		local label="$1" recovery="$2" path="$3"
		shift 3
		local total
		total=$(size_kb "$path")
		[[ $total -gt 0 ]] || return 0
		if ! confirm_purge "Clear $label ($(human_kb "$total"))? Restored with: $recovery"; then
			info "$label: kept"
			return 0
		fi
		if "$@" >/dev/null 2>&1; then
			info "$label: cleared, $(human_kb "$total") freed"
		else
			warn "$label: '$*' failed, cache left alone"
		fi
		return 0
	}

	# --- Caches with a tool-native purge -------------------------------------
	# The tool unlinks them itself, so the space comes back immediately.
	# --prune=all, not the default 7-day window, which never evicts the bottle
	# tarballs a formula was unpacked from. Nothing installed depends on them.
	cleanup_output=$(brew cleanup --prune=all 2>&1)
	if [[ -z "$cleanup_output" ]]; then
		info "Homebrew: cache already clean"
	else
		echo "$cleanup_output"
	fi
	npm cache clean --force >/dev/null 2>&1 && info "npm: cache cleared"
	command -v uv &>/dev/null && uv cache prune >/dev/null 2>&1 && info "uv: cache pruned"
	command -v go &>/dev/null && go clean -cache >/dev/null 2>&1 && info "Go: build cache cleared"
	pip cache purge >/dev/null 2>&1 && info "pip: cache cleared"

	# Tool-native, not a directory purge: this leaves virtualenvs/ intact.
	if command -v poetry &>/dev/null; then
		while IFS= read -r poetry_cache; do
			[[ -n "$poetry_cache" ]] || continue
			poetry cache clear --all -n "$poetry_cache" >/dev/null 2>&1
		done < <(poetry cache list 2>/dev/null)
		info "Poetry: caches cleared"
	fi

	command -v pre-commit &>/dev/null && pre-commit gc >/dev/null 2>&1 &&
		info "pre-commit: unused hook repos collected"
	command -v dprint &>/dev/null && dprint clear-cache >/dev/null 2>&1 &&
		info "dprint: plugin cache cleared"
	command -v tldr &>/dev/null && tldr --clear-cache >/dev/null 2>&1 &&
		info "tldr: page cache cleared"

	# --- Caches that come back on their own ----------------------------------
	# Re-fetched automatically the next time the tool needs them, so these are
	# cleared without asking.
	prune_versions ~/.cache/pyright-python "pyright"
	# Not `nvm cache clear`: nvm is a shell function and is not sourced here.
	purge_path ~/.nvm/.cache "nvm: download cache cleared"
	purge_path ~/Library/Caches/node-gyp "node-gyp: header cache cleared"
	purge_path ~/Library/Caches/copilot/pkg "Copilot: package cache cleared"
	purge_path ~/Library/Caches/virtualenv "virtualenv: cache cleared"
	purge_path ~/.cache/gh "gh: cache cleared"

	# --- Caches that need an explicit reinstall ------------------------------
	# None of these come back on demand, so each is asked about separately.
	# Declining every one of them is a valid outcome.

	# Takes the globals installed under each pruned version with it. The newest
	# and nvm's default are protected; an .nvmrc pinning anything else will need
	# `nvm install` before `nvm use` works again.
	purge_group "stale Node toolchains" "nvm install <version>" \
		"$(stale_versions "$HOME/.nvm/versions/node" "$(nvm_default_version)")"

	# puppeteer pins a Chrome build per package version, so an older revision may
	# still be the one some project expects.
	purge_group "stale puppeteer browser revisions" "npx puppeteer browsers install chrome" \
		"$(stale_versions "$HOME/.cache/puppeteer/chrome")
$(stale_versions "$HOME/.cache/puppeteer/chrome-headless-shell")"

	purge_group "Playwright browser bundles" "npx playwright install" \
		"$HOME/Library/Caches/ms-playwright"
	purge_group "Cypress binaries" "cypress install" \
		"$HOME/Library/Caches/Cypress"

	# The prune above only evicts what uv considers unused; `clean` empties the
	# lot, so the next resolve in every Python project re-downloads.
	if command -v uv &>/dev/null; then
		purge_group_native "the whole uv cache" "the next uv sync or uv pip install" \
			"$HOME/.cache/uv" uv cache clean
	fi

	# The gc above only collects unreferenced repos; `clean` removes the built
	# hook environments too, which cost minutes per repo to rebuild.
	if command -v pre-commit &>/dev/null; then
		purge_group_native "pre-commit hook environments" "pre-commit install-hooks" \
			"$HOME/.cache/pre-commit" pre-commit clean
	fi

	# --- Summary --------------------------------------------------------------
	disk_after=$(df -k / | awk 'NR==2 {print $4}')
	freed_kb=$((disk_after - disk_before))

	if [[ $freed_kb -gt 0 ]]; then
		success "Freed $(human_kb "$freed_kb")"
	elif [[ $trashed_kb -eq 0 ]]; then
		info "Caches already clean"
	fi
	if [[ $trashed_kb -gt 0 ]]; then
		info "$(human_kb "$trashed_kb") moved to Trash — empty it to reclaim the space"
	fi
fi
echo ""
