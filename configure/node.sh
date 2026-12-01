# shellcheck shell=bash
# shellcheck disable=SC2154 # Variables like $yellow defined in lib/colors.sh
# Sourced by run.sh after verifying nvm exists

mkdir -p ~/.nvm
export NVM_DIR="$HOME/.nvm"

NVM_SCRIPT="$(brew --prefix)/opt/nvm/nvm.sh"

# nvm.sh has unset variables, so temporarily disable strict mode
set +u
# shellcheck disable=SC1090 # Can't follow dynamic source path
\. "$NVM_SCRIPT"

PREVIOUS_NODE_VERSION=$(nvm current)
output=$(nvm install --lts 2>&1) || {
	set -u
	warn "Failed to install Node LTS" >&2
	return 0
}
if [[ "$output" != *"already installed"* ]]; then
	echo "$output"
fi

NEW_NODE_VERSION=$(nvm current)
if [ "$PREVIOUS_NODE_VERSION" != "$NEW_NODE_VERSION" ] && [ "$PREVIOUS_NODE_VERSION" != "none" ] && [ "$PREVIOUS_NODE_VERSION" != "system" ]; then
	prompt "Uninstall old Node version ${PREVIOUS_NODE_VERSION}? [y/N]:"
	read -r -n 1 confirm </dev/tty
	echo ""
	if [[ "$confirm" =~ ^[Yy]$ ]]; then
		nvm uninstall "$PREVIOUS_NODE_VERSION" || warn "Failed to uninstall previous Node version"
	else
		info "Kept ${PREVIOUS_NODE_VERSION}"
	fi
fi
set -u

npm install -g --fund=false --audit=false npm >/dev/null 2>&1 || warn "Failed to upgrade npm"

NPM_STATE_FILE="$SETUP/state/npm_packages.txt"
if [[ -f "$NPM_STATE_FILE" ]]; then
	desired_npm=$(parse_state_file "$NPM_STATE_FILE")
	installed_npm=$(get_installed_npm_packages)
	missing_npm=$(set_difference "$desired_npm" "$installed_npm")
	if [[ -n "$missing_npm" ]]; then
		install_missing npm "$missing_npm"
		# npm allow-scripts blocks Puppeteer's postinstall, so the browsers
		# mermaid-cli renders with have to be fetched by hand.
		if echo "$missing_npm" | grep -q "@mermaid-js/mermaid-cli"; then
			# Clear corrupted cache entries (folder exists but binary missing)
			for browser_dir in "$HOME/.cache/puppeteer"/chrome-headless-shell/*/chrome-headless-shell-*/; do
				[[ -d "$browser_dir" ]] || continue
				[[ -x "${browser_dir}chrome-headless-shell" ]] || rm -rf "$(dirname "$browser_dir")"
			done
			npx --yes puppeteer browsers install chrome chrome-headless-shell >/dev/null 2>&1 || warn "Failed to install Puppeteer browsers"
		fi
	fi

	while IFS= read -r pkg; do
		[[ -z "$pkg" ]] && continue
		npm update -g --fund=false --audit=false "$pkg" >/dev/null 2>&1 || warn "Failed to update $pkg"
	done <<<"$desired_npm"
fi
