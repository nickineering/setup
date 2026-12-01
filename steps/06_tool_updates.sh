# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154
#
# Updates uv, tldr, Oh My Zsh, Claude Code, Go tools and the mermaid browser
# concurrently. Each prints its result on completion, so order varies by run.
# Output helpers come from lib/colors.sh via run.sh; subshells inherit them.

if command -v uv &>/dev/null; then
	(
		uv_output=$(uv tool upgrade --all 2>/dev/null) || {
			warn "uv tool upgrade failed"
			exit
		}
		if [[ -z "$uv_output" || "$uv_output" == "Nothing to upgrade" ]]; then
			info "uv tools: up to date"
		else
			success "uv tools: updated"
		fi
	) &
fi

if command -v tldr &>/dev/null; then
	(
		cache_dir="${HOME}/Library/Caches/tealdeer"
		before=$(stat -f %Sm -t %s "$cache_dir" 2>/dev/null || echo "0")
		tldr --update >/dev/null 2>&1 || {
			warn "tldr update failed"
			exit
		}
		after=$(stat -f %Sm -t %s "$cache_dir" 2>/dev/null || echo "0")
		if [[ "$before" != "$after" && "$before" != "0" ]]; then
			success "tldr: pages updated"
		else
			info "tldr: up to date"
		fi
	) &
fi

export ZSH="${ZSH:-$HOME/.oh-my-zsh}"
if [[ -d "$ZSH" && -x "$ZSH/tools/upgrade.sh" ]]; then
	(
		omz_output=$("$ZSH/tools/upgrade.sh" -v minimal 2>&1) || {
			warn "Oh My Zsh update failed"
			exit
		}
		if [[ "$omz_output" == *"already at the latest"* ]]; then
			info "Oh My Zsh: up to date"
		else
			success "Oh My Zsh: updated"
		fi
	) &
fi

(
	if command -v claude &>/dev/null; then
		before=$(claude --version 2>/dev/null)
		update_output=$(claude update 2>&1)
		if [[ $? -ne 0 ]]; then
			warn "Claude Code update failed: $update_output"
		else
			after=$(claude --version 2>/dev/null)
			if [[ "$before" != "$after" ]]; then
				success "Claude Code: updated ($after)"
			else
				info "Claude Code: up to date"
			fi
		fi
	else
		install_output=$(curl -fsSL https://claude.ai/install.sh 2>&1 | bash 2>&1)
		if [[ $? -ne 0 ]]; then
			warn "Claude Code install failed: $install_output"
		else
			success "Claude Code: installed"
		fi
	fi
) &

if command -v go &>/dev/null; then
	(
		gopls_before=$(gopls version 2>/dev/null | head -1 || echo "none")
		staticcheck_before=$(staticcheck -version 2>/dev/null | head -1 || echo "none")

		go install golang.org/x/tools/gopls@latest 2>/dev/null || warn "gopls update failed"
		go install honnef.co/go/tools/cmd/staticcheck@latest 2>/dev/null || warn "staticcheck update failed"

		gopls_after=$(gopls version 2>/dev/null | head -1 || echo "none")
		staticcheck_after=$(staticcheck -version 2>/dev/null | head -1 || echo "none")

		if [[ "$gopls_before" != "$gopls_after" || "$staticcheck_before" != "$staticcheck_after" ]]; then
			[[ "$gopls_before" != "$gopls_after" ]] && success "Updated: gopls"
			[[ "$staticcheck_before" != "$staticcheck_after" ]] && success "Updated: staticcheck"
		else
			info "Go tools: up to date"
		fi
	) &
fi

# The pin moves with every mermaid-cli upgrade, so it is read back rather than
# assumed to be @stable.
if command -v mmdc &>/dev/null; then
	(
		revisions=$(npm root -g 2>/dev/null)/@mermaid-js/mermaid-cli/node_modules/puppeteer-core/lib/puppeteer/revisions.js
		wanted=$(sed -n "s/.*'chrome-headless-shell': *'\([^']*\)'.*/\1/p" "$revisions" 2>/dev/null)

		if [[ -z "$wanted" ]]; then
			warn "mermaid browser: could not read pinned version"
			exit
		fi

		if [[ -d "$HOME/.cache/puppeteer/chrome-headless-shell/mac_arm-${wanted}" ]]; then
			info "mermaid browser: up to date"
			exit
		fi

		if npx --yes @puppeteer/browsers install "chrome-headless-shell@${wanted}" >/dev/null 2>&1; then
			success "mermaid browser: installed ${wanted}"
		else
			warn "mermaid browser: install failed (${wanted})"
		fi
	) &
fi

wait
echo ""
