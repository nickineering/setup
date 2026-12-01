#!/opt/homebrew/bin/bash

# Sync a single git repo: fetch, pull every trunk branch, checkout preferred branch.
# Called by sync_repos via xargs for parallel execution.
#
# Usage: sync_repo.sh <repo_dir> <base_dir> [stale_branches_dir] [active_branches_dir] [stale_worktrees_dir]
# Example: sync_repo.sh ~/work/backend/foo ~/work /tmp/stale /tmp/active /tmp/stale-wt

set -euo pipefail

repo_dir="$1"
base_dir="$2"
stale_dir="${3:-}"
active_branches_dir="${4:-}"
stale_worktrees_dir="${5:-}"
repo_name="${repo_dir#"$base_dir"/}"
# Parallel worktree tree — see the Worktrees section in linked/git_functions.sh
worktrees_root="$base_dir/.worktrees"

# shellcheck source=SCRIPTDIR/../lib/colors.sh
source "$SETUP/lib/colors.sh"
# shellcheck source=SCRIPTDIR/../lib/git.sh
source "$SETUP/lib/git.sh"

fetch_error=""

_fetch_all() {
	fetch_error=$(git fetch --all --prune --prune-tags --force --quiet 2>&1)
}

_fetch_failed_on_locked_ref() {
	[[ "$fetch_error" == *"cannot lock ref"* ]]
}

_fetch_failure_is_transient() {
	! _fetch_failed_on_locked_ref
}

_case_colliding_remote_refs() {
	git for-each-ref --format='%(refname)' refs/remotes/origin |
		grep -v '^refs/remotes/origin/HEAD$' |
		awk '{
			folded = tolower($0)
			count[folded]++
			group[folded] = group[folded] $0 "\n"
		}
		END { for (folded in count) if (count[folded] > 1) printf "%s", group[folded] }'
}

_branch_refs_on_origin() {
	git ls-remote --heads origin 2>/dev/null |
		sed 's|.*[[:space:]]refs/heads/|refs/remotes/origin/|'
}

_drop_colliding_refs_gone_from_origin() {
	local colliding on_origin ref
	local -i dropped=0
	colliding=$(_case_colliding_remote_refs)
	on_origin=$(_branch_refs_on_origin)
	[[ -n "$colliding" && -n "$on_origin" ]] || return 1
	while IFS= read -r ref; do
		[[ -n "$ref" ]] || continue
		grep -qxF "$ref" <<<"$on_origin" && continue
		git update-ref -d "$ref" 2>/dev/null && ((dropped++)) || true
	done <<<"$colliding"
	((dropped))
}

_fetch_with_retries() {
	local attempts=3 delay=5 i
	for ((i = 1; i <= attempts; i++)); do
		_fetch_all && return 0
		_fetch_failure_is_transient || return 1
		if ((i < attempts)); then sleep "$delay"; fi
	done
	return 1
}

# Git allows a branch in only one worktree at a time, so there is at most one.
_worktree_holding() {
	git worktree list --porcelain 2>/dev/null |
		awk -v b="branch refs/heads/$1" '
			/^worktree /{wt = substr($0, 10)}
			$0 == b {print wt; exit}'
}

# Mirrors _wt_unpushed_count in linked/git_functions.sh. Worktree branches are
# created --no-track, so @{upstream} is usually absent until the first push and
# the base ref $2 is all there is. Prints nothing when neither resolves —
# unknown is not the same as nothing to lose.
_worktree_unpushed() {
	local dir="$1" base_ref="$2" count
	count=$(git -C "$dir" rev-list --count '@{upstream}..HEAD' 2>/dev/null || true)
	if [[ -z "$count" && -n "$base_ref" ]]; then
		count=$(git -C "$dir" rev-list --count "$base_ref..HEAD" 2>/dev/null || true)
	fi
	printf '%s' "$count"
}

_worktree_ignored_count() {
	git -C "$1" status --porcelain --ignored 2>/dev/null | grep -c '^!!' || true
}

# Outputs: $branch_status, coloured for the end-of-run summary.
sync_branch() {
	local branch="$1"
	local before after current_branch holder
	before=$(git rev-parse "$branch" 2>/dev/null || echo "none")
	current_branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")

	if [[ "$current_branch" == "$branch" ]]; then
		# Can't update the ref of a checked-out branch — merge instead
		git merge --ff-only "origin/$branch" --quiet 2>/dev/null || true
	else
		holder=$(_worktree_holding "$branch")
		if [[ -n "$holder" && "$holder" != "$repo_dir" ]]; then
			# The ref is as locked as if checked out here: `git branch -f` and
			# `fetch branch:branch` both refuse, so fast-forward it in place.
			git -C "$holder" merge --ff-only "origin/$branch" --quiet 2>/dev/null || true
		elif ! git fetch origin "$branch:$branch" --quiet 2>/dev/null; then
			# fetch branch:branch fails on non-fast-forward or missing local branch
			git branch -f "$branch" "origin/$branch" 2>/dev/null || true
		fi
	fi
	after=$(git rev-parse "$branch" 2>/dev/null || echo "none")
	local unpushed
	unpushed=$(git rev-list --count "origin/$branch..$branch" 2>/dev/null || echo 0)
	if [[ "$unpushed" != 0 ]]; then
		branch_status="${yellow}${branch} +${unpushed}${reset}"
	elif [[ "$before" == "$after" ]]; then
		branch_status="${dim}${branch}${reset}"
	else
		branch_status="${green}${branch} ✅${reset}"
	fi
}

cd "$repo_dir" || exit 1

original_branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")

if ! _fetch_with_retries; then
	if _fetch_failed_on_locked_ref && _drop_colliding_refs_gone_from_origin; then
		_fetch_with_retries || {
			printf '%s\n' "$fetch_error" >&2
			exit 1
		}
	else
		printf '%s\n' "$fetch_error" >&2
		exit 1
	fi
fi

# Forget worktrees whose directory was deleted by hand, so their branches stop
# looking checked-out.
git worktree prune 2>/dev/null || true

if [[ -n "$stale_dir" ]]; then
	# ": gone]" marks a branch whose tracked remote is gone. The sed must strip
	# both markers: "*" for the current branch, "+" for one in a linked worktree.
	stale_branches=$(git branch -vv 2>/dev/null | grep ': gone]' | sed 's/^[*+ ]*//' | awk '{print $1}' || true)
	if [[ -n "$stale_branches" ]]; then
		# One file per repo avoids race conditions from parallel xargs execution
		stale_file="$stale_dir/$(echo "$repo_name" | tr '/' '_')"
		while IFS= read -r branch; do
			# git refuses `branch -D` while a branch is checked out anywhere, so
			# repos.sh needs to know which worktree to remove first.
			holder=$(_worktree_holding "$branch")
			[[ "$holder" == "$repo_dir" ]] && holder=""
			printf '%s:%s:%s\n' "$repo_name" "$branch" "$holder" >>"$stale_file"
		done <<<"$stale_branches"
	fi
fi

mapfile -t synced_branches < <(git_synced_branches)
preferred_default=$(git_default_branch)

_is_synced_branch() {
	local candidate="$1" branch
	for branch in "${synced_branches[@]}"; do
		[[ "$branch" == "$candidate" ]] && return 0
	done
	return 1
}

branch_statuses=()
for synced_branch in "${synced_branches[@]}"; do
	sync_branch "$synced_branch"
	branch_statuses+=("$branch_status")
done

# The feature branch is never pulled: local history may have been rewritten and
# not yet pushed.
_should_keep_feature_branch() {
	local branch="$1"
	# Excludes detached HEAD
	[[ "$branch" != "HEAD" && -n "$branch" ]] || return 1
	[[ -n "${preferred_default:-}" ]] || return 1
	git show-ref --verify --quiet "refs/heads/$branch" 2>/dev/null || return 1
	# "[gone]" means the upstream was deleted, so this is stale, not active
	local upstream
	upstream=$(git for-each-ref --format='%(upstream:track)' "refs/heads/$branch" 2>/dev/null)
	[[ "$upstream" != "[gone]" ]] || return 1
	local unmerged
	unmerged=$(git log "${preferred_default}..${branch}" --oneline 2>/dev/null | head -1)
	[[ -n "$unmerged" ]] || return 1
	return 0
}

if _is_synced_branch "$original_branch"; then
	final_branch="$original_branch"
elif _should_keep_feature_branch "$original_branch"; then
	git checkout "$original_branch" --quiet 2>/dev/null || true
	final_branch="$original_branch"
	if [[ -n "$active_branches_dir" ]]; then
		active_file="$active_branches_dir/$(echo "$repo_name" | tr '/' '_')"
		printf '%s:%s\n' "$repo_name" "$final_branch" >>"$active_file"
	fi
elif [[ -n "${preferred_default:-}" ]]; then
	git checkout "$preferred_default" --quiet 2>/dev/null || true
	final_branch="$preferred_default"
else
	final_branch="$original_branch"
fi

# Classify linked worktrees: finished ones go to repos.sh for a delete prompt,
# the rest are reported as active work. Never pulled, as above.
if [[ -n "$active_branches_dir" || -n "$stale_worktrees_dir" ]]; then
	[[ -n "$active_branches_dir" ]] && active_file="$active_branches_dir/$(echo "$repo_name" | tr '/' '_')"
	[[ -n "$stale_worktrees_dir" ]] && stale_wt_file="$stale_worktrees_dir/$(echo "$repo_name" | tr '/' '_')"
	base_ref=$(git_worktree_base_ref || true)
	# Tab-separated because worktree paths contain "/" but never a tab
	while IFS=$'\t' read -r wt ref; do
		[[ -z "$wt" || "$wt" == "$repo_dir" ]] && continue
		wt_branch="${ref#refs/heads/}"
		# Already offered for deletion as stale — do not also list it here
		track=$(git for-each-ref --format='%(upstream:track)' "refs/heads/$wt_branch" 2>/dev/null || true)
		[[ "$track" == "[gone]" ]] && continue

		wt_dirty=""
		[[ -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ]] && wt_dirty="dirty"
		wt_ahead=$(_worktree_unpushed "$wt" "$base_ref")

		# Finished means holding nothing origin lacks. An upstream says it was
		# pushed, so "merged"; no upstream but a tip the base moved past says it
		# never started, so "no-commits". A tip still level with the base is a
		# worktree waiting to be used, and stays active work.
		reason=""
		if [[ -z "$wt_dirty" && "$wt_ahead" == "0" && -n "$base_ref" ]] &&
			[[ "$(git rev-list --count "$base_ref..refs/heads/$wt_branch" 2>/dev/null || echo 1)" == "0" ]]; then
			upstream=$(git for-each-ref --format='%(upstream)' "refs/heads/$wt_branch" 2>/dev/null || true)
			if [[ -n "$upstream" ]]; then
				reason="merged"
			elif [[ "$(git rev-parse "refs/heads/$wt_branch")" != "$(git rev-parse "$base_ref")" ]]; then
				reason="no-commits"
			fi
		fi

		# Only the mirror's own tree is ever offered for deletion; a worktree added
		# by hand elsewhere is reported as active work.
		if [[ -n "$reason" && -n "$stale_worktrees_dir" && "$wt" == "$worktrees_root"/* ]]; then
			printf '%s:%s:%s:%s:%s\n' "$reason" "$repo_name" "$wt_branch" \
				"$(_worktree_ignored_count "$wt")" "$wt" >>"$stale_wt_file"
			continue
		fi

		if [[ -n "$active_branches_dir" ]]; then
			# Work that would be lost is flagged rather than offered for deletion
			flags="$wt_dirty"
			if [[ -z "$wt_ahead" ]]; then
				# No upstream and no base to measure against
				flags="${flags:+$flags }unpushed?"
			elif [[ "$wt_ahead" != "0" ]]; then
				flags="${flags:+$flags }+$wt_ahead"
			fi
			printf '%s:%s:%s:%s\n' "$repo_name" "$wt_branch" "$flags" "$wt" >>"$active_file"
		fi
	done < <(git worktree list --porcelain 2>/dev/null |
		awk '/^worktree /{wt = substr($0, 10)}
		     /^branch /{printf "%s\t%s\n", wt, substr($0, 8)}')
fi

# Single printf at the end avoids interleaving with other parallel xargs jobs
if ((${#branch_statuses[@]} > 0)); then
	joined=$(printf '%b, ' "${branch_statuses[@]}")
	output="$repo_name: ${joined%, }"
else
	output="$repo_name: $(printf '%b' "${yellow}no default branch${reset}")"
fi

if [[ -n "${final_branch:-}" ]] && ! _is_synced_branch "$final_branch"; then
	output+=" $(printf "${dim}(staying on ${sky}%s${dim})${reset}" "$final_branch")"
elif [[ -n "$original_branch" && "$original_branch" != "${final_branch:-}" ]] &&
	! _is_synced_branch "$original_branch"; then
	output+=" $(printf "${yellow}(left %s)${reset}" "$original_branch")"
fi

printf '%s\n' "$output"
