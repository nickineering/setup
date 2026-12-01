# shellcheck shell=bash
# shellcheck disable=SC2154 # Variables like $dim defined in lib/colors.sh
# Sourced by run.sh, lib/links.sh, configure/firefox.sh, configure/after_signin.sh

if [[ -z "${reset:-}" ]]; then
	# shellcheck source=SCRIPTDIR/colors.sh
	source "$(dirname "${BASH_SOURCE[0]}")/colors.sh"
fi

BACKUPS=~/Documents/backups
mkdir -p "$BACKUPS"

backup_or_delete() {
	if [ "${1:-}" = "" ]; then
		echo "Error: backup_or_delete requires a path argument" >&2
		return 1
	fi

	# Checked literally first: resolving "/" yields "//", which matches no pattern.
	case "$1" in
	/ | /etc | /usr | /System | /Applications | "$HOME")
		echo "Error: refusing to backup_or_delete critical path: $1" >&2
		return 1
		;;
	esac
	local resolved
	resolved=$(cd "$(dirname "$1")" 2>/dev/null && pwd)/$(basename "$1") || resolved="$1"
	case "$resolved" in
	/etc/* | /usr/* | /System/* | "$HOME/")
		echo "Error: refusing to backup_or_delete critical path: $1" >&2
		return 1
		;;
	esac

	if [ -e "$1" ] || [ -h "$1" ]; then
		if [[ ! -L $1 ]]; then
			local FILE TIMESTAMP BACKUP_PATH
			FILE=$(basename "$1")
			TIMESTAMP=$(date +%Y-%m-%d_%H%M%S)
			BACKUP_PATH="$BACKUPS/${FILE}.backup.${TIMESTAMP}"
			if ! mv "$1" "$BACKUP_PATH"; then
				echo "Error: Failed to backup $1" >&2
				return 1
			fi
			info "Backed up $1 at $BACKUP_PATH"
		else
			trash "$1"
		fi
	fi
}
