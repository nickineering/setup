#!/opt/homebrew/bin/bash
# shellcheck disable=SC2154 # Variables like $bold defined in lib/colors.sh

# Unified setup script: initial setup and daily maintenance. Flags are documented
# in usage() below; the step list lives in lib/steps.sh (STEP_NAMES).
#
# Configuration (set in ~/.env.sh):
#   GITLAB_GROUP        - GitLab group/namespace to sync (optional)
#   GITLAB_HOST         - Self-hosted GitLab host; unset means gitlab.com (optional)
#   GITLAB_EXCLUDE_DIRS - Pipe-separated dirs to exclude (optional)
#   GITLAB_URL_ALIASES  - Pipe-separated https:// prefixes for other hostnames of
#                         the same instance, rewritten to GITLAB_HOST (optional)
#   GITLAB_PLACEHOLDERS_ONLY - Non-empty to clone no new repos, mirroring them as
#                         placeholder directories instead (optional)
#   DOCK_IGNORE_APPS    - Pipe-separated apps to skip in Dock management (optional)
#   LOGIN_IGNORE_APPS   - Pipe-separated apps to skip in login item checks (optional)

set -euo pipefail

# Flag parsing below needs error(), colors and the step table already defined.
LIB="$(dirname "${BASH_SOURCE[0]}")/lib"
# shellcheck source=lib/colors.sh
source "$LIB/colors.sh"
# shellcheck source=lib/steps.sh
source "$LIB/steps.sh"

usage() {
	cat <<EOF
Usage: run.sh [--clean] [--placeholders-only] [--skip N...] [--only N...]

  --clean        Also clear tool caches
  --placeholders-only
                 Clone no new repos in the GitLab sync; keep a placeholder
                 directory where each uncloned repo would go. Everything else
                 about the sync is unchanged. Same as GITLAB_PLACEHOLDERS_ONLY
                 in ~/.env.sh, for one run
  --skip N...    Skip these steps
  --only N...    Run only these steps
  -h, --help     Show this help

Step numbers may be separated by commas, spaces or both:
  --skip 1,2    --skip 1, 2    --skip 1 2    --skip=1,2

Steps are numbered as printed during a run (and as prefixed in steps/):

$(step_table)

Examples:
  run.sh --skip $STEP_TOTAL      # everything except macOS software updates
  run.sh --only 8,9     # just symlinks and tool config
  run.sh --skip 1 2 3   # skip the repo update and Homebrew steps
  run.sh --only 11 --placeholders-only  # sync what is here, clone nothing new
EOF
}

export CLEAN_CACHES=false
SKIP_STEPS=""
ONLY_STEPS=""

# shellcheck disable=SC2034 # replayed by steps/01_update_repo.sh on re-exec
RUN_ARGS=("$@")

# Outputs: STEP_ARGS (joined value), STEP_ARGC (arguments consumed).
collect_step_args() {
	STEP_ARGS=""
	STEP_ARGC=0
	while [[ $# -gt 0 && "$1" != -* ]]; do
		STEP_ARGS+="$1 "
		((STEP_ARGC++)) || true
		shift
	done
}

while [[ $# -gt 0 ]]; do
	case "$1" in
	--clean) export CLEAN_CACHES=true ;;
	--placeholders-only) export GITLAB_PLACEHOLDERS_ONLY=1 ;;
	--skip | --only | --skip=* | --only=*)
		flag="${1%%=*}"
		[[ "$flag" == --skip ]] && target=SKIP_STEPS || target=ONLY_STEPS
		if [[ "$1" == *=* ]]; then
			STEP_ARGS="${1#*=}"
			STEP_ARGC=0
		else
			collect_step_args "${@:2}"
		fi
		[[ -n "${STEP_ARGS// /}" ]] || {
			step_error "" "$flag needs at least one step number"
			exit 1
		}
		parse_step_list "$STEP_ARGS" "$target" || exit 1
		shift "$STEP_ARGC"
		;;
	-h | --help)
		usage
		exit 0
		;;
	*)
		error "unknown option: ${bold}$1${reset}"
		usage >&2
		exit 1
		;;
	esac
	shift
done

if [[ $EUID -eq 0 ]]; then
	echo "Error: Do not run this script as root" >&2
	exit 1
fi

export SETUP="${HOME:?}/projects/setup"
export DOTFILES="$SETUP/linked"

[[ -d "$SETUP" ]] || {
	echo "Error: SETUP directory not found: $SETUP" >&2
	exit 1
}
[[ -d "$DOTFILES" ]] || {
	echo "Error: DOTFILES directory not found: $DOTFILES" >&2
	exit 1
}

cd "$SETUP"

source lib/backup.sh
source lib/certs.sh
source lib/links.sh
source lib/packages.sh

CA_BUNDLE_STALE=""
# shellcheck disable=SC2034 # consumed by configure/certs.sh
export_keychain_ca_bundle || CA_BUNDLE_STALE=1

CURRENT_STEP=""
cleanup_on_exit() {
	stop_sudo_keepalive 2>/dev/null || true
	# Under errexit a failing rm would abandon the trap, leaving a plaintext
	# password file behind with no warning.
	rm -f "${SUDO_PASS_FILE:-}" "${ASKPASS_SCRIPT:-}" || true
	if [[ -n "${SUDO_PASS_FILE:-}" && -e "${SUDO_PASS_FILE:-}" ]]; then
		echo -e "${yellow}⚠ Could not remove ${SUDO_PASS_FILE} — it holds your sudo password in plain text. Delete it by hand.${reset}" >&2
	fi
	if [[ -n "${SETUP_PRE_PULL_STATE:-}" ]]; then
		rm -rf "$SETUP_PRE_PULL_STATE" || true
	fi
}
cleanup_on_interrupt() {
	cleanup_on_exit
	echo "" >&2
	echo -e "${yellow}⚠ Setup interrupted!${reset}" >&2
	if [[ -n "$CURRENT_STEP" ]]; then
		echo -e "Stopped during step ${bold}${STEP_CURRENT}${reset}: ${bold}$CURRENT_STEP${reset}" >&2
	fi
	echo -e "To resume, run: ${coral}$SETUP/run.sh${reset}" >&2
	exit 130
}
trap cleanup_on_exit EXIT
trap cleanup_on_interrupt INT TERM

STEP_CURRENT=0

run_step() {
	local title="$1" file="$2"
	((STEP_CURRENT++)) || true
	if step_disabled "$STEP_CURRENT"; then
		echo -e "${dim}⤼ [${STEP_CURRENT}/${STEP_TOTAL}] ${title} (skipped)${reset}"
		return 0
	fi
	CURRENT_STEP="${title,,}"
	echo -e "${bold}${sky}▶ [${STEP_CURRENT}/${STEP_TOTAL}] ${title}${reset}"
	# shellcheck source=/dev/null
	source "$file"
}

section() {
	echo ""
	echo -e "${bold}${magenta}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${reset}"
	echo -e "${bold}${magenta}  $1${reset}"
	echo -e "${bold}${magenta}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${reset}"
	echo ""
}

# Later steps read removed_* under `set -u`; only step 1 computes the diff.
# shellcheck disable=SC2034 # consumed by sourced step files
if step_disabled 1; then
	removed_packages="" removed_casks="" removed_extensions=""
	removed_npm="" removed_links="" removed_taps=""
fi

# ── Start ────────────────────────────────────────────────────────────────────
echo ""
echo -e "${bold}${coral}┌─────────────────────────────────┐${reset}"
echo -e "${bold}${coral}│     Mac Configuration Script    │${reset}"
echo -e "${bold}${coral}└─────────────────────────────────┘${reset}"

section "Install"

run_step "Updating setup repo" steps/01_update_repo.sh
run_step "Configuring Homebrew taps" steps/02_homebrew_taps.sh
run_step "Upgrading Homebrew formulae" steps/03_homebrew_upgrade.sh
run_step "Installing Homebrew formulae" steps/04_homebrew_install.sh
run_step "Cleaning caches" steps/05_cache_cleanup.sh
run_step "Updating development tools" steps/06_tool_updates.sh
run_step "Installing VSCode extensions" steps/07_vscode_extensions.sh

section "Configure"

run_step "Creating symlinks" steps/08_symlinks.sh
run_step "Configuring tools" steps/09_configure_tools.sh
run_step "Configuring macOS" steps/10_macos.sh

section "Sync"

run_step "Syncing GitLab repos" steps/11_gitlab_sync.sh

section "Sudo"

run_step "Privileged operations" steps/12_privileged.sh
run_step "macOS software updates" steps/13_software_update.sh

# ── Done ────────────────────────────────────────────────────────────────────
echo ""
echo -e "${bold}${coral}┌─────────────────────────────────┐${reset}"
echo -e "${bold}${coral}│         Setup complete!         │${reset}"
echo -e "${bold}${coral}└─────────────────────────────────┘${reset}"
echo ""
info "See ${coral}$SETUP/MANUAL_STEPS.md${reset}${dim} for remaining manual configuration."
if [[ "${FIREFOX_NEEDS_SETUP:-}" == "1" ]]; then
	warn "Firefox settings were skipped. Launch Firefox, sign in, then run:"
	info "  ${coral}$SETUP/configure/after_signin.sh${reset}"
fi
