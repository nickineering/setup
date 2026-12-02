# shellcheck shell=bash
# shellcheck disable=SC2154 # Colors like $bold/$dim come from lib/colors.sh
# Sourced by run.sh. Requires lib/colors.sh for error().

# Order and length must match the run_step calls in run.sh.
STEP_NAMES=(
	"update repo"
	"homebrew taps"
	"homebrew upgrade"
	"homebrew install"
	"cache cleanup"
	"tool updates"
	"vscode extensions"
	"symlinks"
	"configure tools"
	"macos"
	"gitlab sync"
	"privileged ops"
	"software update"
)
STEP_TOTAL=${#STEP_NAMES[@]}

# Column-major, so run order reads down each column rather than across.
step_table() {
	local cols=3 n=${#STEP_NAMES[@]} rows
	rows=$(((n + cols - 1) / cols))
	local r c i line has_next_column
	for ((r = 0; r < rows; r++)); do
		line=""
		for ((c = 0; c < cols; c++)); do
			i=$((c * rows + r))
			((i < n)) || continue
			has_next_column=$((i + rows < n))
			if ((has_next_column)); then
				line+="$(printf '%2d %-20s' "$((i + 1))" "${STEP_NAMES[i]}")"
			else
				line+="$(printf '%2d %s' "$((i + 1))" "${STEP_NAMES[i]}")"
			fi
		done
		printf '  %s\n' "$line"
	done
}

step_error() {
	local value="$1" reason="$2"
	if [[ -n "$value" ]]; then
		error "${bold}${value}${reset}${red} $reason"
	else
		error "$reason"
	fi
	{
		echo ""
		echo -e "  ${bold}Valid steps are 1-${STEP_TOTAL}:${reset}"
		echo ""
		step_table
		echo ""
		echo -e "  ${dim}Separate numbers with commas, spaces or both:${reset}"
		echo -e "  ${dim}  --skip 1,2   --skip 1, 2   --skip 1 2   --skip=1,2${reset}"
		echo ""
	} >&2
}

parse_step_list() {
	local -n out="$2"
	local -a items=()
	IFS=', ' read -ra items <<<"$1"
	((${#items[@]})) || {
		step_error "" "no step numbers given"
		return 1
	}
	local n
	for n in "${items[@]}"; do
		# read -ra yields an empty field for a doubled separator ("1,,2").
		[[ -n "$n" ]] || {
			step_error "" "empty step number (check for a doubled comma)"
			return 1
		}
		[[ "$n" =~ ^-[0-9]+$ ]] && {
			step_error "'$n'" "is negative; steps are numbered 1-$STEP_TOTAL"
			return 1
		}
		[[ "$n" =~ ^[0-9]+$ ]] || {
			step_error "'$n'" "is not a number"
			return 1
		}
		((10#$n >= 1 && 10#$n <= STEP_TOTAL)) || {
			step_error "'$n'" "is not a step number (1-$STEP_TOTAL)"
			return 1
		}
		out+="$((10#$n)),"
	done
}

# The lists are comma-terminated; the leading comma makes the first entry match.
step_disabled() {
	if [[ -n "$ONLY_STEPS" ]]; then
		[[ ",$ONLY_STEPS" != *",$1,"* ]]
	else
		[[ ",$SKIP_STEPS" == *",$1,"* ]]
	fi
}
