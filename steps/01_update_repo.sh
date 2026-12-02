# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154
#
# Snapshots state files before the pull to detect what was removed upstream.
# The removed_* variables are consumed by steps 2, 4, 7, 8, 9 and 12.
#
# A pull that moves HEAD must re-exec the run rather than carry on against the
# libraries this process sourced beforehand — see
# docs/adr/0006-the-run-reexecs-after-a-pull.md.

: "${SETUP:?}"

if [[ -z "${SETUP_PRE_PULL_STATE:-}" ]]; then
	SETUP_PRE_PULL_STATE=$(mktemp -d "${TMPDIR:-/tmp}/setup-state.XXXXXX")
	export SETUP_PRE_PULL_STATE
	cp "$SETUP"/state/*.txt "$SETUP_PRE_PULL_STATE/"

	head_before=$(git -C "$SETUP" rev-parse HEAD)
	pull_output=$(git -C "$SETUP" pull 2>&1) || {
		warn "git pull failed (local changes?) - state file changes won't be detected"
	}
	if [[ "$pull_output" == "Already up to date." ]]; then
		info "Up to date"
	else
		echo "$pull_output"
	fi

	if [[ "$(git -C "$SETUP" rev-parse HEAD)" != "$head_before" ]]; then
		action "Restarting on the updated code"
		exec "$SETUP/run.sh" "${RUN_ARGS[@]}"
	fi
fi

lowercase() { tr '[:upper:]' '[:lower:]'; }

removed_from_state() {
	local file="$1" normalize="${2:-cat}"
	set_difference \
		"$(parse_state_file "$SETUP_PRE_PULL_STATE/$file" | "$normalize")" \
		"$(parse_state_file "$SETUP/state/$file" | "$normalize")"
}

removed_packages=$(removed_from_state brew_packages.txt)
removed_casks=$(removed_from_state brew_casks.txt)
removed_extensions=$(removed_from_state vscode_extensions.txt lowercase)
removed_npm=$(removed_from_state npm_packages.txt)
removed_links=$(removed_from_state linked_files.txt)
removed_taps=$(removed_from_state brew_taps.txt)

rm -rf "$SETUP_PRE_PULL_STATE"
unset SETUP_PRE_PULL_STATE
echo ""
