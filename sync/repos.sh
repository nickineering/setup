# shellcheck shell=bash
# shellcheck disable=SC2016 # Single quotes in xargs sh -c are intentional
# shellcheck disable=SC2154 # Variables like $bold are defined in lib/colors.sh
# Sourced by run.sh

# GitLab repository synchronization
# Clones new repos, detects deleted repos, syncs branches
#
# Required environment:
#   GITLAB_GROUP        - GitLab group/namespace to sync
#   SETUP               - Path to setup repo
# Optional:
#   GITLAB_EXCLUDE_DIRS      - Pipe-separated dirs to exclude
#   GITLAB_PLACEHOLDERS_ONLY - Non-empty to clone nothing new and mirror the
#                              uncloned repos as placeholder directories instead

# shellcheck source=sync/placeholders.sh
source "${SETUP:?}/sync/placeholders.sh"

_count_lines() {
	if [[ -z "$1" ]]; then echo 0; else echo "$1" | wc -l | tr -d ' '; fi
}

_record_delete_answer() {
	case "$1" in
	[Aa])
		_delete_all=true
		return 0
		;;
	[Yy]) return 0 ;;
	*) return 1 ;;
	esac
}

_confirm_delete() {
	local reply=""
	printf '%s' "$1"
	if [[ "${_delete_all:-false}" == true ]]; then
		echo "y"
		return 0
	fi
	read -r -n 1 reply </dev/tty
	echo ""
	_record_delete_answer "$reply"
}

_delete_all_hint() {
	info "${bold}y${reset}${dim} delete, ${bold}n${reset}${dim} keep, ${bold}a${reset}${dim} delete all remaining"
}

# Prompts are sorted by this and "a" is reset on it, so one keypress can never
# carry from the reconstructible group into the unexamined one.
_delete_risk_class() {
	case "$1" in
	merged | no-commits) printf 'reconstructible' ;;
	*) printf 'unreadable' ;;
	esac
}

# The API reads a namespace as one path segment, so a nested group's slashes
# must be escaped or it becomes a deeper route. Clone paths stay literal.
_encode_group() {
	echo "${1//\//%2F}"
}

# $2 bounds the climb: a worktree tidy-up must never reach $repos_dir, and a
# placeholder tidy-up must never leave it.
_prune_empty_parents() {
	local d root="$2"
	d=$(dirname "$1")
	while [[ "$d" != "$root" && "$d" != "/" && -n "$d" ]]; do
		rmdir "$d" 2>/dev/null || break
		d=$(dirname "$d")
	done
}

# Asked of git, not of the clone list, so a repo whose fetch failed this run
# cannot have its worktrees called stale.
_worktree_is_live() {
	local top
	[[ -f "$1/.git" ]] || return 1
	top=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || return 1
	[[ "$top" -ef "$1" ]]
}

_worktree_has_subdir() {
	local entry
	for entry in "$1"/*; do
		[[ -d "$entry" ]] && return 0
	done
	return 1
}

# The worktree slots of one clone: $1=DIRECTORY, $2=CLONE_PATH_RELATIVE_TO_REPOS,
# $3=REPOS_DIR. One level only: a slot's contents are a checkout, and walking
# into them would start calling source directories stale.
_scan_worktree_slots() {
	local dir="$1" rel="$2" repos="$3" slot name
	for slot in "$dir"/*; do
		[[ -d "$slot" ]] || continue
		name="${slot##*/}"
		# A hand-cloned repo nested under another clone's path keeps its own
		# worktrees here, and they are just as real.
		if [[ -d "$repos/$rel/$name/.git" ]]; then
			_scan_worktree_slots "$slot" "$rel/$name" "$repos"
			continue
		fi
		_worktree_is_live "$slot" && continue
		# A full clone is not a worktree and not this pass's business
		[[ -d "$slot/.git" ]] && continue
		# rmdir succeeding is the proof it was empty, so nothing is lost unasked.
		rmdir "$slot" 2>/dev/null && continue
		printf 'orphan::::%s\n' "$slot"
	done
}

# Walk the mirrored part of the worktree tree: $1=DIRECTORY,
# $2=PATH_RELATIVE_TO_THE_WORKTREE_ROOT, $3=REPOS_DIR
_scan_worktree_tree() {
	local dir="$1" rel="$2" repos="$3" child name crel
	for child in "$dir"/*; do
		[[ -d "$child" ]] || continue
		name="${child##*/}"
		crel="${rel:+$rel/}$name"
		if [[ -d "$repos/$crel/.git" ]]; then
			# A clone, so everything directly below is one of its worktree slots
			_scan_worktree_slots "$child" "$crel" "$repos"
			# Leave nothing behind once a repo's last worktree goes
			rmdir "$child" 2>/dev/null && continue
			# Whatever is still in there is what blocked the rmdir above, typically
			# an editor workspace file left beside a removed worktree.
			_worktree_has_subdir "$child" || printf 'leftover::::%s\n' "$child"
		elif [[ -d "$repos/$crel" ]] && ! _is_placeholder "$repos/$crel"; then
			# A group on the way to a clone. A placeholder is not one: the repo it
			# stands for is uncloned, so its worktrees are as dead as a deleted repo's.
			_scan_worktree_tree "$child" "$crel" "$repos"
			rmdir "$child" 2>/dev/null || true
		else
			# Nothing is cloned at this path any more, so nothing below it is live
			printf 'repo-gone::::%s\n' "$child"
		fi
	done
}

# Worktree directories holding no live work. sync_repo.sh cannot see these —
# they belong to no working clone — so the tree is walked instead.
#
# The walk is anchored on the clones it finds, never on directory names: branch
# slugs collide with ordinary names, so matching a slug against ~/work would walk
# into a live checkout and offer its source for deletion.
#
# Output: <reason>::::<path>, reason being "orphan" (git cannot resolve it),
# "repo-gone" (nothing is cloned there) or "leftover" (a repo's worktree
# directory with no worktree left in it). The repo, branch and ignored-count
# fields stay empty so these read like the sync's own stale worktree lines.
_stale_worktree_dirs() {
	local root="$1" repos="$2"
	[[ -d "$root" ]] || return 0
	_scan_worktree_tree "$root" "" "$repos"
}

# Brings placeholder directories back in line with GitLab. See the header of
# sync/placeholders.sh for what they are:
#
#   added   - on GitLab, nothing at its path here. Only while
#             GITLAB_PLACEHOLDERS_ONLY is set
#   cleared - cloned by hand since, so the clone owns the path now
#   removed - gone from GitLab, along with its now-empty parents
#
# Clearing and removing run whether or not the setting is on, which is what
# makes turning it off leave nothing behind.
#
# $2/$3/$4 are newline-separated paths relative to $1: every repo on GitLab, the
# ones cloned here, and the placeholders found. $2 and $3 must be sorted.
_reconcile_placeholders() {
	local repos_dir="$1" remote="$2" cloned="$3" found="$4"
	local added=0 cleared=0 removed=0 rel dir
	local -a kept=()

	# Existing placeholders first, so the pass below cannot count one just
	# cleared or removed as missing.
	while IFS= read -r rel; do
		[[ -n "$rel" ]] || continue
		dir="$repos_dir/$rel"
		# A .gitkeep a repo tracks itself only looks like one of ours
		_is_placeholder "$dir" || continue
		if [[ -e "$dir/.git" ]]; then
			if _clear_placeholder "$dir"; then
				((cleared++)) || true
			fi
		elif ! grep -qxF "$rel" <<<"$remote"; then
			if _remove_placeholder "$dir"; then
				_prune_empty_parents "$dir" "$repos_dir"
				((removed++)) || true
			else
				kept+=("$rel")
			fi
		fi
	done <<<"$found"

	if [[ -n "${GITLAB_PLACEHOLDERS_ONLY:-}" ]]; then
		while IFS= read -r rel; do
			[[ -n "$rel" ]] || continue
			dir="$repos_dir/$rel"
			# Cloned, or already standing in for an uncloned repo
			[[ -e "$dir/.git" ]] && continue
			_is_placeholder "$dir" && continue
			if _write_placeholder "$repos_dir" "$rel"; then
				((added++)) || true
			else
				kept+=("$rel")
			fi
		done < <(comm -13 <(echo "$cloned") <(echo "$remote"))
	fi

	if ((added > 0)); then
		info "Added ${bold}${green}${added}${reset}${dim} placeholder(s) for repos not cloned here"
	fi
	if ((cleared > 0)); then
		info "Cleared ${bold}${cleared}${reset}${dim} placeholder(s) for repos cloned since"
	fi
	if ((removed > 0)); then
		info "Removed ${bold}${removed}${reset}${dim} placeholder(s) for repos gone from GitLab"
	fi
	if ((added + cleared + removed == 0)); then
		echo -e "${dim}· None${reset}"
	fi
	if ((${#kept[@]} > 0)); then
		warn "Left alone - something other than a placeholder is in the way:"
		printf "  ${dim}%s${reset}\n" "${kept[@]}"
	fi
}

sync_repos() {
	local _delete_all=false question
	local repos_dir="${HOME:?}/work"
	# Parallel worktree tree — see the Worktrees section in linked/git_functions.sh
	local worktrees_dir="$repos_dir/.worktrees"
	local parallel_jobs=$(($(sysctl -n hw.ncpu) * 2))

	[[ "$repos_dir" == "/" || "$repos_dir" == "$HOME" ]] && {
		echo "Error: repos_dir is unsafe: $repos_dir" >&2
		return 1
	}

	# Build exclude args for fd from GITLAB_EXCLUDE_DIRS (pipe-separated)
	local exclude_args=()
	if [[ -n "${GITLAB_EXCLUDE_DIRS:-}" ]]; then
		while IFS= read -r dir; do
			exclude_args+=(--exclude "$dir")
		done < <(echo "$GITLAB_EXCLUDE_DIRS" | tr '|' '\n')
	fi

	# .worktrees is excluded unconditionally, not via GITLAB_EXCLUDE_DIRS: this
	# list is diffed against GitLab, where a worktree has no counterpart, so a
	# miss here would offer to delete real work.
	_find_repos() {
		fd --type d --hidden '^\.git$' "$repos_dir" \
			--exclude .worktrees "${exclude_args[@]}" 2>/dev/null |
			sed -E 's|/\.git/?$||'
	}

	# Same exclusions as _find_repos, for the reverse reason: in a directory
	# excluded from the GitLab diff, every placeholder would read as a repo GitLab
	# has never heard of. Candidates only — _is_placeholder rules out a .gitkeep
	# a cloned repo tracks itself.
	_find_placeholders() {
		fd --type f --hidden --glob "$PLACEHOLDER_FILE" "$repos_dir" \
			--exclude .worktrees "${exclude_args[@]}" 2>/dev/null |
			sed -E "s|/$PLACEHOLDER_FILE\$||" | sed "s|^$repos_dir/||"
	}

	if [[ -z "${GITLAB_GROUP:-}" ]]; then
		echo -e "${dim}· GITLAB_GROUP not set - skipping GitLab sync${reset}"
		return 0
	fi
	if ! command -v glab &>/dev/null; then
		echo -e "${yellow}⚠ glab not installed - skipping GitLab sync${reset}"
		return 0
	fi
	if [[ ! -d "$repos_dir" ]]; then
		echo -e "${dim}Creating $repos_dir for GitLab repos${reset}"
		mkdir -p "$repos_dir"
	fi

	local tmpdir stale_branches_dir active_branches_dir stale_worktrees_dir clone_errors sync_errors stale_branches_file active_branches_file stale_worktrees_file
	tmpdir=$(mktemp -d)
	stale_branches_dir=$(mktemp -d)
	active_branches_dir=$(mktemp -d)
	stale_worktrees_dir=$(mktemp -d)
	clone_errors=$(mktemp)
	sync_errors=$(mktemp)
	stale_branches_file=$(mktemp)
	active_branches_file=$(mktemp)
	stale_worktrees_file=$(mktemp)
	trap 'rm -rf "${tmpdir:-}" "${stale_branches_dir:-}" "${active_branches_dir:-}" "${stale_worktrees_dir:-}" "${clone_errors:-}" "${sync_errors:-}" "${stale_branches_file:-}" "${active_branches_file:-}" "${stale_worktrees_file:-}"' RETURN

	echo -e "${bold}› Fetching repo list from GitLab${reset}"
	local total_pages remote_repos glab_response group_api
	group_api=$(_encode_group "$GITLAB_GROUP")

	if ! glab_response=$(glab api "groups/$group_api/projects?per_page=100&page=1&include_subgroups=true&archived=false" --include 2>&1); then
		if [[ "$glab_response" == *"auth"* || "$glab_response" == *"401"* || "$glab_response" == *"login"* ]]; then
			echo -e "${yellow}⚠ GitLab authentication required${reset}"
			prompt "Run glab auth login? [Y/n]:"
			read -r -n 1 do_login </dev/tty
			echo ""
			if [[ ! "$do_login" =~ ^[Nn]$ ]]; then
				glab auth login </dev/tty || {
					echo -e "${yellow}⚠ Login failed - skipping GitLab sync${reset}"
					return 0
				}
				if ! glab_response=$(glab api "groups/$group_api/projects?per_page=100&page=1&include_subgroups=true&archived=false" --include 2>&1); then
					echo -e "${yellow}⚠ Still unable to fetch repos after login${reset}"
					echo -e "${dim}$glab_response${reset}"
					return 0
				fi
			else
				echo -e "${dim}· Skipping GitLab sync${reset}"
				return 0
			fi
		else
			echo -e "${yellow}⚠ Failed to fetch repos from GitLab${reset}"
			echo -e "${dim}$glab_response${reset}"
			return 0
		fi
	fi

	total_pages=$(echo "$glab_response" | grep -i '^x-total-pages:' | tr -d '[:space:]' | cut -d: -f2 || true)
	total_pages=${total_pages:-1}

	seq 1 "$total_pages" | xargs -P "$parallel_jobs" -I{} sh -c \
		'glab api "groups/'"$group_api"'/projects?per_page=100&page={}&include_subgroups=true&archived=false" 2>/dev/null > "$1/page_{}.json" && printf "."' _ "$tmpdir"
	echo ""

	if ! ls "$tmpdir"/page_*.json &>/dev/null; then
		echo -e "${yellow}⚠ Failed to fetch repos from GitLab${reset}"
		return 0
	fi
	remote_repos=$(jq -s 'add | .[] | select(.empty_repo == false) | .path_with_namespace' -r "$tmpdir"/page_*.json 2>/dev/null | sed "s|^$GITLAB_GROUP/||" | sort -u || true)
	if [[ -z "$remote_repos" ]]; then
		echo -e "${yellow}⚠ Failed to parse repo list from GitLab${reset}"
		return 0
	fi
	info "Found ${bold}$(_count_lines "$remote_repos")${reset}${dim} repos on GitLab"

	# Filter remote repos with the same exclusions used for local scanning
	if [[ -n "${GITLAB_EXCLUDE_DIRS:-}" ]]; then
		remote_repos=$(echo "$remote_repos" | grep -Ev "^($GITLAB_EXCLUDE_DIRS)/" || true)
	fi
	echo ""

	local repo_list local_repos
	repo_list=$(_find_repos)
	local_repos=$(echo "$repo_list" | sed "s|^$repos_dir/||" | sort)

	echo -e "${bold}› Cloning new repos${reset}"
	local new_repos
	new_repos=$(comm -13 <(echo "$local_repos") <(echo "$remote_repos"))

	if [[ -n "${GITLAB_PLACEHOLDERS_ONLY:-}" ]]; then
		# Only the cloning is off; the rest of the sync still runs.
		info "Skipped: ${bold}GITLAB_PLACEHOLDERS_ONLY${reset}${dim} is set, so ${bold}$(_count_lines "$new_repos")${reset}${dim} repo(s) stay uncloned"
	elif [[ -n "$new_repos" ]]; then
		action "Cloning ${bold}${green}$(_count_lines "$new_repos")${reset}${sky} new repos..."
		echo "$new_repos" | xargs -P "$parallel_jobs" -I{} sh -c \
			'"$1/sync/clone_repo.sh" "$2" "$3" "$4" 2>>"$5"' _ \
			"$SETUP" {} "$repos_dir" "$GITLAB_GROUP" "$clone_errors"
		if [[ -s "$clone_errors" ]]; then
			local fail_count
			fail_count=$(wc -l <"$clone_errors" | tr -d ' ')
			echo -e "${yellow}⚠ Failed to clone ${fail_count} repo(s):${reset}"
			# Group by reason (text after first ": ")
			sort -t: -k2 "$clone_errors" | while IFS= read -r line; do
				echo -e "  ${dim}$line${reset}"
			done
		fi
		repo_list=$(_find_repos)
	else
		echo -e "${dim}· None${reset}"
	fi
	echo ""

	# Must follow the clone pass, and read the refreshed repo_list, or a repo just
	# cloned would be mirrored and then immediately cleared.
	echo -e "${bold}› Placeholder directories${reset}"
	_reconcile_placeholders "$repos_dir" "$remote_repos" \
		"$(echo "$repo_list" | sed "s|^$repos_dir/||" | sort)" "$(_find_placeholders)"
	echo ""

	echo -e "${bold}› Checking for deleted repos${reset}"
	local deleted_repos deleted_count
	deleted_repos=$(comm -23 <(echo "$local_repos") <(echo "$remote_repos"))

	if [[ -n "$deleted_repos" ]]; then
		deleted_count=$(_count_lines "$deleted_repos")
		if [[ "$deleted_count" -gt 10 ]]; then
			echo -e "${yellow}⚠ About to delete ${bold}${deleted_count}${reset}${yellow} repos - this seems high!${reset}"
			echo -e "${dim}$deleted_repos${reset}"
			echo ""
			prompt "Type 'yes' to confirm mass deletion:"
			read -r confirm </dev/tty
			[[ "$confirm" == "yes" ]] || {
				info "Aborted."
				deleted_repos=""
			}
		else
			echo -e "${yellow}Repos no longer on GitLab:${reset}"
			echo -e "${dim}$deleted_repos${reset}"
			echo ""
			prompt "Delete these? [y/N]:"
			read -r -n 1 confirm </dev/tty
			echo ""
			[[ "$confirm" =~ ^[Yy]$ ]] || deleted_repos=""
		fi
		if [[ -n "$deleted_repos" ]]; then
			echo "$deleted_repos" | while IFS= read -r repo; do
				[[ -z "$repo" ]] && continue
				local target="$repos_dir/$repo"
				[[ "$target" == "$repos_dir"/* && -d "$target" ]] || continue
				# Worktrees first — their git entries point back into the clone, so
				# trashing the clone would leave them dangling and unremovable.
				local wt_target="$worktrees_dir/$repo"
				if [[ "$wt_target" == "$worktrees_dir"/* && -d "$wt_target" ]]; then
					echo -e "  ${dim}Removing worktrees for $repo${reset}"
					trash "$wt_target"
					_prune_empty_parents "$wt_target" "$worktrees_dir"
				fi
				trash "$target"
			done
			repo_list=$(_find_repos)
		fi
	else
		echo -e "${dim}· None${reset}"
	fi
	echo ""

	echo -e "${bold}› Syncing repos${reset}"
	echo "$repo_list" | xargs -P "$parallel_jobs" -I{} sh -c \
		'"$1/sync/sync_repo.sh" "$2" "$3" "$4" "$5" "$6" || echo "$2" >> "$7"' _ \
		"$SETUP" {} "$repos_dir" "$stale_branches_dir" "$active_branches_dir" \
		"$stale_worktrees_dir" "$sync_errors"
	if [[ -s "$sync_errors" ]]; then
		echo -e "${yellow}⚠ Failed to sync some repos:${reset}"
		sed 's|^'"$repos_dir"'/||; s/^/  /' "$sync_errors"
	fi
	echo ""

	cat "$stale_branches_dir"/* 2>/dev/null >"$stale_branches_file" || true
	cat "$active_branches_dir"/* 2>/dev/null >"$active_branches_file" || true

	if [[ -s "$stale_branches_file" ]]; then
		echo -e "${bold}› Stale branches (merged/deleted upstream)${reset}"
		local stale_count
		stale_count=$(wc -l <"$stale_branches_file" | tr -d ' ')
		info "Found ${bold}${yellow}${stale_count}${reset}${dim} stale branch(es)"
		_delete_all=false
		((stale_count > 1)) && _delete_all_hint
		echo ""
		# Third field is the worktree holding the branch, empty for mainline branches
		while IFS=: read -r repo branch wt; do
			if [[ -n "$wt" ]]; then
				printf -v question "${bold}Delete ${yellow}%s${reset}${bold} from ${coral}%s${reset} ${dim}(worktree)${reset}${bold}? [y/N/a]:${reset} " "$branch" "$repo"
			else
				printf -v question "${bold}Delete ${yellow}%s${reset}${bold} from ${coral}%s${reset}${bold}? [y/N/a]:${reset} " "$branch" "$repo"
			fi
			if _confirm_delete "$question"; then
				# The worktree has to go first: git refuses `branch -D` for a branch
				# that is checked out anywhere. Upstream is gone, so nothing to push.
				if [[ -n "$wt" && "$wt" == "$worktrees_dir"/* ]]; then
					git -C "$repos_dir/$repo" worktree remove --force "$wt" 2>/dev/null ||
						echo -e "  ${yellow}⚠ Failed to remove worktree $wt${reset}"
					_prune_empty_parents "$wt" "$worktrees_dir"
				fi
				git -C "$repos_dir/$repo" branch -D "$branch" 2>/dev/null &&
					echo -e "  ${green}✓ Deleted${reset}" ||
					echo -e "  ${yellow}⚠ Failed to delete${reset}"
			else
				echo -e "  ${dim}– Skipped${reset}"
			fi
		done <"$stale_branches_file"
		echo ""
	fi

	# Must follow the stale-branch pass, which already removed the worktrees
	# holding the branches it deleted. Vanished entries are dropped here rather
	# than in the loop, so the count and the prompts cannot disagree.
	{
		cat "$stale_worktrees_dir"/* 2>/dev/null || true
		_stale_worktree_dirs "$worktrees_dir" "$repos_dir"
	} | while IFS=: read -r reason repo branch ignored wt; do
		[[ "$wt" == "$worktrees_dir"/* && -d "$wt" ]] || continue
		printf '%s\t%s:%s:%s:%s:%s\n' "$(_delete_risk_class "$reason")" \
			"$reason" "$repo" "$branch" "$ignored" "$wt"
	done | sort | cut -f2- >"$stale_worktrees_file"
	if [[ -s "$stale_worktrees_file" ]]; then
		echo -e "${bold}› Stale worktrees (merged/orphaned)${reset}"
		local stale_wt_count risk_class last_risk_class=""
		stale_wt_count=$(wc -l <"$stale_worktrees_file" | tr -d ' ')
		info "Found ${bold}${yellow}${stale_wt_count}${reset}${dim} stale worktree(s)"
		((stale_wt_count > 1)) && _delete_all_hint
		echo ""
		# Path last so a colon in it cannot shift the fields that steer deletion
		while IFS=: read -r reason repo branch ignored wt; do
			# Safety: only ever touch the mirror's own worktree tree
			[[ "$wt" == "$worktrees_dir"/* && -d "$wt" ]] || continue
			risk_class=$(_delete_risk_class "$reason")
			if [[ "$risk_class" != "$last_risk_class" ]]; then
				_delete_all=false
				last_risk_class="$risk_class"
			fi
			case "$reason" in
			merged | no-commits)
				local note
				note="merged"
				[[ "$reason" == "no-commits" ]] && note="no commits of its own"
				# git's clean/dirty test ignores these, but `git wt` copies .env and
				# friends in, so say what else goes. Warned, not blocked: reproducible.
				[[ -n "$ignored" && "$ignored" != 0 ]] &&
					note="$note, ${ignored} ignored file(s) go too"
				printf -v question "${bold}Delete worktree ${yellow}%s${reset}${bold} from ${coral}%s${reset} ${dim}(%s)${reset}${bold}? [y/N/a]:${reset} " \
					"$branch" "$repo" "$note"
				;;
			repo-gone)
				printf -v question "${bold}Trash worktrees at ${yellow}%s${reset} ${dim}(repo no longer cloned, contents unknown to git)${reset}${bold}? [y/N/a]:${reset} " \
					"${wt#"$worktrees_dir"/}"
				;;
			leftover)
				printf -v question "${bold}Trash leftovers at ${yellow}%s${reset} ${dim}(no worktrees left in it)${reset}${bold}? [y/N/a]:${reset} " \
					"${wt#"$worktrees_dir"/}"
				;;
			*)
				# orphan: still there, but git cannot resolve it, so nothing can be
				# said about its contents
				printf -v question "${bold}Trash worktree ${yellow}%s${reset} ${dim}(no longer a git worktree, contents unknown to git)${reset}${bold}? [y/N/a]:${reset} " \
					"${wt#"$worktrees_dir"/}"
				;;
			esac
			if ! _confirm_delete "$question"; then
				echo -e "  ${dim}– Skipped${reset}"
				continue
			fi
			if [[ "$reason" == "merged" || "$reason" == "no-commits" ]]; then
				# The worktree goes first: git refuses `branch -D` for a branch
				# checked out anywhere. No --force, so git's own refusal stays as the
				# last check on a classification made before the prompt.
				if git -C "$repos_dir/$repo" worktree remove "$wt" 2>/dev/null; then
					git -C "$repos_dir/$repo" branch -D "$branch" >/dev/null 2>&1 || true
					echo -e "  ${green}✓ Deleted${reset}"
				else
					echo -e "  ${yellow}⚠ Failed to remove worktree $wt${reset}"
					echo -e "  ${dim}Something changed in it since the sync — left alone${reset}"
				fi
			else
				# No clone still owns this directory, so git cannot remove it
				if trash "$wt"; then
					echo -e "  ${green}✓ Trashed${reset}"
				else
					echo -e "  ${yellow}⚠ Failed to delete $wt${reset}"
				fi
				# A leftover directory is the clone's own; anything else is one
				# worktree inside it.
				local owner
				if [[ "$reason" == "leftover" ]]; then
					owner="$repos_dir/${wt#"$worktrees_dir"/}"
				else
					owner="$repos_dir/$(dirname "${wt#"$worktrees_dir"/}")"
				fi
				if [[ -d "$owner/.git" ]]; then
					git -C "$owner" worktree prune 2>/dev/null || true
				fi
			fi
			_prune_empty_parents "$wt" "$worktrees_dir"
		done <"$stale_worktrees_file"
		echo ""
	fi

	if [[ -s "$active_branches_file" ]]; then
		echo -e "${bold}› Active work${reset}"
		# Reported only, never offered for deletion: "dirty" marks uncommitted
		# changes, "+N" unpushed commits.
		while IFS=: read -r repo branch flags wt; do
			local kind="" mark=""
			[[ -n "$wt" ]] && printf -v kind " ${dim}(worktree)${reset}"
			[[ -n "$flags" ]] && printf -v mark " ${yellow}[%s]${reset}" "$flags"
			printf "  ${coral}%s${reset} → ${coral}%s${reset}%s%s\n" \
				"$repo" "$branch" "$kind" "$mark"
		done < <(sort "$active_branches_file")
		echo ""
	fi
}
