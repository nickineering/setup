#!/opt/homebrew/bin/bash

# Clone a single repo from GitLab, creating parent directories as needed.
# Called by sync_repos via xargs for parallel execution.
#
# Usage: clone_repo.sh <repo_path> <base_dir> <gitlab_group>
# Example: clone_repo.sh backend/backend-apps/foo ~/work mycompany
# Requires $SETUP, as sync_repo.sh does.

set -euo pipefail

repo="$1"
dir="$2"
group="$3"

# shellcheck source=SCRIPTDIR/placeholders.sh
source "${SETUP:?}/sync/placeholders.sh"

_retry() {
	local attempts=4 delay=5 i output
	for ((i = 1; i <= attempts; i++)); do
		if output=$("$@" 2>&1); then
			return 0
		fi
		# Backoff cannot conjure a credential, and every repo hits this at once.
		if echo "$output" | grep -q "could not read Username\|terminal prompts disabled"; then
			break
		fi
		[[ $i -lt $attempts ]] && sleep "$((delay * i))"
	done
	echo "$output"
	return 1
}

_error_reason() {
	local output="$1"
	# Credentials first, and status codes only where reported as such: a bare
	# "500" would match any path or repo name containing those digits.
	if echo "$output" | grep -qi "could not read Username\|terminal prompts disabled\|Authentication failed"; then
		echo "no credential for the clone host"
	elif echo "$output" | grep -qE 'error: (500|502|503)|(500|502|503) (Internal|Bad Gateway|Service Unavailable)'; then
		echo "server error (retried)"
	elif echo "$output" | grep -qE 'error: 404|not found'; then
		echo "not found"
	elif echo "$output" | grep -qE 'error: 403|permission|denied|access'; then
		echo "permission denied"
	elif echo "$output" | grep -q "timeout\|timed out"; then
		echo "timeout (retried)"
	else
		echo "$output" | tail -1 | cut -c1-80
	fi
}

# These run in parallel, so a prompt would have 20 clones racing for one tty and
# wedging the run. Failing fast makes it a line in the error summary instead.
# Clone URLs on an unexpected hostname are handled in configure/git.sh.
export GIT_TERMINAL_PROMPT=0

mkdir -p "$dir/$(dirname "$repo")"

# The placeholder has to go first: git refuses to clone into a non-empty
# directory. Anything else in there makes _remove_placeholder refuse, leaving
# the clone to report the real reason. Silenced because this script's stderr is
# the caller's list of failed clones.
if _is_placeholder "$dir/$repo"; then
	_remove_placeholder "$dir/$repo" 2>/dev/null || true
fi

if output=$(_retry glab repo clone "$group/$repo" "$dir/$repo"); then
	printf '\033[92m✓ Cloned: %s\033[0m\n' "$repo"
else
	reason=$(_error_reason "$output")
	printf "%s: %s\n" "$repo" "$reason" >&2
	exit 1
fi
