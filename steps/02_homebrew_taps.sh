# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154
#
# Registers third-party taps from state file, removes taps deleted from state.
# Must run before install/upgrade so packages from these taps are resolvable.
# For why trust is granted before tapping and narrowed per formula, see
# docs/adr/0002-narrow-homebrew-tap-trust.md.

: "${SETUP:?}" "${removed_taps?}"

desired_taps=$(parse_state_file "$SETUP/state/brew_taps.txt")
trusted_formulae=$(parse_state_file "$SETUP/state/brew_trusted_formulae.txt" || true)
installed_taps=$(brew tap 2>/dev/null)
missing_taps=$(set_difference "$desired_taps" "$installed_taps")

# Prefix-matched rather than grepped, so a tap name is never read as a pattern.
narrow_trust_for() {
	local tap="$1" entry
	while IFS= read -r entry; do
		[[ -z "$entry" ]] && continue
		# `if` not `&&`: a non-matching last line would fail the loop under set -e
		if [[ "$entry" == "${tap}/"* ]]; then echo "$entry"; fi
	done <<<"$trusted_formulae"
}

# brew trust exits 0 for names that don't exist, so the only failure this
# surfaces is a brew too old for the command.
run_trust() {
	local output
	output=$(brew "$@" 2>&1) || {
		warn "Failed: brew ${*}"
		echo "    ${output//$'\n'/$'\n'    }"
	}
}

grant_trust() {
	local tap="$1" narrow formula
	narrow=$(narrow_trust_for "$tap")
	if [[ -z "$narrow" ]]; then
		run_trust trust --tap "$tap"
		return 0
	fi
	# Drop any wholesale trust a previous run left behind
	brew untrust --tap "$tap" &>/dev/null || true
	while IFS= read -r formula; do
		run_trust trust --formula "$formula"
	done <<<"$narrow"
}

# Entries come from the trust store, not the state file, which by now may no
# longer list the tap being revoked.
revoke_trust() {
	local tap="$1" entry
	brew untrust --tap "$tap" &>/dev/null || true
	while IFS= read -r entry; do
		[[ -z "$entry" ]] && continue
		brew untrust --formula "$entry" &>/dev/null || true
	done <<<"$(trusted_formulae_in_store "$tap")"
}

trusted_formulae_in_store() {
	brew trust --json v1 2>/dev/null |
		jq -r --arg prefix "${1}/" '.formulae // [] | .[] | select(startswith($prefix))' 2>/dev/null || true
}

# Must stay ahead of the tap loop below: brew tap parses what it already trusts.
while IFS= read -r tap <&3; do
	[[ -z "$tap" ]] && continue
	grant_trust "$tap"
done 3<<<"$desired_taps"

taps_added=0
if [[ -n "$missing_taps" ]]; then
	while IFS= read -r tap <&3; do
		[[ -z "$tap" ]] && continue
		action "Adding tap: ${tap}"
		tap_output=$(brew tap "$tap" 2>&1 </dev/null) || {
			warn "Failed to tap ${tap}"
			echo "    ${tap_output//$'\n'/$'\n'    }"
			# Leaves no pre-trust behind for a name that becomes real later.
			revoke_trust "$tap"
		}
		((taps_added++)) || true
	done 3<<<"$missing_taps"
fi

if [[ -n "$removed_taps" ]]; then
	while IFS= read -r tap <&3; do
		[[ -z "$tap" ]] && continue
		action "Removing tap: ${tap}"
		brew untap "$tap" 2>/dev/null || warn "Failed to untap ${tap}"
		revoke_trust "$tap"
	done 3<<<"$removed_taps"
fi

if [[ $taps_added -eq 0 && -z "$removed_taps" ]]; then
	info "All taps already configured"
fi
echo ""
