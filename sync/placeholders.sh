# shellcheck shell=bash
# Sourced by sync/repos.sh and sync/clone_repo.sh
#
# Placeholder directories for repos that are on GitLab but not cloned here.
#
# With GITLAB_PLACEHOLDERS_ONLY set, the sync clones nothing new and leaves one
# of these at every path it would have cloned into, so ~/work mirrors GitLab's
# structure whether or not a repo was actually taken — which is the point of
# only cloning a few: the tree still tells you where everything lives.
#
# A placeholder is a directory holding nothing but PLACEHOLDER_FILE, and it is
# recognised by PLACEHOLDER_MARKER rather than by that name alone: .gitkeep is a
# convention, and a cloned repo can perfectly well track one of its own.

PLACEHOLDER_FILE=".gitkeep"
PLACEHOLDER_MARKER="# Not cloned - placeholder written by the setup GitLab sync"

# Finder writes this into any directory it is pointed at. Counting it as content
# would make a placeholder unremovable and its clone fail for good.
PLACEHOLDER_IGNORED=".DS_Store"

# True when $1 holds nothing that means it is in use. $2 is one extra name to
# tolerate alongside PLACEHOLDER_IGNORED.
_dir_is_empty() {
	local entry name
	for entry in "$1"/* "$1"/.*; do
		name="${entry##*/}"
		case "$name" in
		. | .. | "$PLACEHOLDER_IGNORED") continue ;;
		esac
		[[ "$name" == "${2:-}" ]] && continue
		# An unmatched glob is left as the pattern itself, which exists as nothing
		[[ -e "$entry" || -L "$entry" ]] && return 1
	done
	return 0
}

# Says nothing about whether a clone has since landed on top: callers that care
# ask about .git themselves, because the two cases want opposite treatment.
_is_placeholder() {
	[[ -f "$1/$PLACEHOLDER_FILE" ]] &&
		grep -qxF "$PLACEHOLDER_MARKER" "$1/$PLACEHOLDER_FILE" 2>/dev/null
}

# Writes the placeholder for repo $2 into $1/$2. Returns 1 rather than write
# over a directory holding anything else, leaving the caller to report the path.
_write_placeholder() {
	local dir="$1/$2" rel="$2" group="${GITLAB_GROUP:-<group>}" here tilde='~'
	# ~ for the clone instructions below, which are meant to be pasted
	here="${1/#"$HOME"/"$tilde"}/$2"
	if [[ -d "$dir" ]]; then
		# Tolerated only once the marker proves the file is ours: a hand-written
		# .gitkeep is somebody's work, and claiming it makes it ours to delete.
		local tolerated=""
		_is_placeholder "$dir" && tolerated="$PLACEHOLDER_FILE"
		_dir_is_empty "$dir" "$tolerated" || return 1
	else
		mkdir -p "$dir" || return 1
	fi
	cat >"$dir/$PLACEHOLDER_FILE" <<EOF
$PLACEHOLDER_MARKER
#
# This repo is on GitLab but is not cloned here, because GITLAB_PLACEHOLDERS_ONLY
# is set. The directory is kept so the tree still mirrors GitLab:
#
#   $rel
#
# git refuses to clone into a directory that is not empty, so to take this one
# repo by hand, clear the placeholder first:
#
#   trash $here/$PLACEHOLDER_FILE && rmdir $here
#   glab repo clone $group/$rel $here
#
# Unset GITLAB_PLACEHOLDERS_ONLY and re-run devenv to clone everything. Either
# way, the next run removes this file once a clone is in its place.
EOF
}

# Drops the marker but keeps the directory, for a repo cloned since.
_clear_placeholder() {
	[[ -f "$1/$PLACEHOLDER_FILE" ]] || return 1
	trash "$1/$PLACEHOLDER_FILE" >/dev/null
}

# Removes the marker and its directory, for a repo gone from GitLab or to clear
# the way for a clone. Checked empty first, then taken whole in one move: losing
# the marker but not the directory would leave something no later run can
# recognise as a placeholder.
_remove_placeholder() {
	_is_placeholder "$1" || return 1
	_dir_is_empty "$1" "$PLACEHOLDER_FILE" || return 1
	trash "$1" >/dev/null
}
