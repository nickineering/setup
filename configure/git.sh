# shellcheck shell=bash
# shellcheck disable=SC2154 # Variables like $dim defined in lib/colors.sh

# Routes credentials for a self-hosted GitLab through glab, so a rotated token is
# picked up automatically. See docs/adr/0004-gitlab-credentials-via-glab.md.
# gitlab.com is skipped: glab writes its own entry for the host it logs in to.
configure_gitlab_credential_helper() {
	local host="${GITLAB_HOST:-}" glab_bin key want
	[[ -n "$host" && "$host" != "gitlab.com" ]] || return 0

	glab_bin=$(command -v glab 2>/dev/null) || return 0

	key="credential.https://$host.helper"
	want="$glab_bin auth git-credential"

	# glab writes the `!`-prefixed form itself on login; both are correct.
	case "$(git config --global --get "$key" '.' 2>/dev/null)" in
	"$want" | '!glab auth git-credential')
		info "GitLab credential helper already configured for $host"
		return 0
		;;
	esac

	# The empty value first resets git's helper list, so the system gitconfig's
	# osxkeychain cannot run ahead of glab and replay a pre-rotation password.
	git config --global --replace-all "$key" ""
	git config --global --add "$key" "$want"
	info "Routed $host git credentials through glab"
}

configure_gitlab_credential_helper

# Points stray hostnames for the same instance back at GITLAB_HOST. Done with
# git's own insteadOf, which rewrites before the credential lookup, so every tool
# that follows an API-supplied URL is covered. README: "GitLab Sync".
configure_gitlab_url_aliases() {
	local host="${GITLAB_HOST:-}" aliases="${GITLAB_URL_ALIASES:-}" key alias current want
	[[ -n "$host" ]] || return 0

	key="url.https://$host/.insteadOf"
	want=$(echo "$aliases" | tr '|' '\n' | sed '/^$/d' | sort)
	current=$(git config --global --get-all "$key" 2>/dev/null | sort || true)

	[[ -z "$current" && -z "$want" ]] && return 0
	if [[ "$current" == "$want" ]]; then
		info "GitLab URL aliases already point at $host"
		return 0
	fi

	# Rebuilt, not appended to, so dropping an alias from the variable removes the
	# rewrite rather than leaving it behind.
	git config --global --unset-all "$key" 2>/dev/null || true
	if [[ -z "$want" ]]; then
		info "Cleared GitLab URL aliases for $host"
		return 0
	fi

	while IFS= read -r alias; do
		[[ -n "$alias" ]] || continue
		git config --global --add "$key" "$alias"
	done <<<"$want"
	info "Rewrote $(echo "$want" | wc -l | tr -d ' ') alias host(s) to $host"
}

configure_gitlab_url_aliases

configure_remote_head_tracking() {
	local key="remote.origin.followRemoteHEAD" want="always"
	if [[ "$(git config --global --get "$key" 2>/dev/null)" == "$want" ]]; then
		info "origin/HEAD already follows the remote default branch"
		return 0
	fi
	git config --global "$key" "$want"
	info "origin/HEAD now follows the remote default branch on every fetch"
}

configure_remote_head_tracking

if ! git config --global user.name &>/dev/null; then
	echo -e "${bold}Git identity not configured. Setting up...${reset}"
	prompt "Enter your full name for git commits:"
	read -r git_name </dev/tty
	prompt "Enter your email for git commits:"
	read -r git_email </dev/tty
	git config --global user.name "$git_name"
	git config --global user.email "$git_email"
	info "Git identity configured"
else
	info "Git identity already configured"
fi
