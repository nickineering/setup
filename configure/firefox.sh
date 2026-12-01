# shellcheck shell=bash
# shellcheck disable=SC2154 # Variables like $yellow defined in lib/colors.sh
# Sourced by run.sh (requires lib/colors.sh, lib/backup.sh)

FIREFOX_FOLDER="$HOME/Library/Application Support/Firefox/Profiles"
if [ ! -d "$FIREFOX_FOLDER" ]; then
	# The profile folder appears on Firefox's first launch; run.sh says so at the end.
	export FIREFOX_NEEDS_SETUP=1
elif [ ! -r "$FIREFOX_FOLDER" ]; then
	# Without Full Disk Access the directory still stats, so -d passes above and
	# only the read fails. Reported, not hidden: the user can fix it.
	warn "Cannot read $FIREFOX_FOLDER - macOS is withholding access"
	echo -e "  ${dim}Grant your terminal Full Disk Access in System Settings > Privacy & Security, then re-run.${reset}"
else
	# A glob, not `find | head`: no pipeline for pipefail to trip over. nullglob
	# is restored afterwards because this file is sourced into run.sh.
	firefox_had_nullglob=0
	if shopt -q nullglob; then firefox_had_nullglob=1; fi
	shopt -s nullglob
	firefox_profiles=("$FIREFOX_FOLDER"/*.dev-edition-default)
	if ((firefox_had_nullglob == 0)); then shopt -u nullglob; fi

	if ((${#firefox_profiles[@]} == 0)); then
		info "Could not find Firefox profile folder. Skipping Firefox settings..."
	else
		FIREFOX_PROFILE="${firefox_profiles[0]}"
		backup_or_delete "$FIREFOX_PROFILE/user.js"
		if ! ln -sf "$DOTFILES/user.js" "$FIREFOX_PROFILE/user.js"; then
			warn "Failed to link Firefox user.js"
		fi
	fi
	unset firefox_had_nullglob firefox_profiles
fi
