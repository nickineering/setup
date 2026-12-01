# shellcheck shell=bash
# shellcheck disable=SC2154 # Variables like $yellow defined in lib/colors.sh

# Sourced by run.sh. Depends on: lib/colors.sh, lib/backup.sh

links_created=0

create_link() {
	local source="$1" target="$2" label="${3:-}"
	local target_dir
	target_dir=$(dirname "$target")
	[[ -d "$target_dir" ]] || return 0

	if [[ -L "$target" && "$(readlink "$target")" == "$source" ]]; then
		return 0
	fi

	if ! backup_or_delete "$target"; then
		warn "Not linking $(basename "$target"): it could not be backed up" >&2
		return 0
	fi
	if ln -sfn "$source" "$target"; then
		if [[ -n "$label" ]]; then
			success "Linked: ${label}"
		else
			success "Linked: $(basename "$target")"
		fi
		((links_created++)) || true
	else
		warn "Failed to link $(basename "$target")" >&2
	fi
}
