#!/opt/homebrew/bin/bash

# ------------------------------------------------------------------------------------ #
# !                                STAY AWAY, SECRETS!
# This file is committed to version control and used by both Bash and Zsh.
# Add secrets and device specific configuration to ~/.env.sh instead.
# Compatibility must be maintained with both Bash and Zsh.
# ------------------------------------------------------------------------------------ #

# Use modern GNU tools instead of Mac defaults
# Support both Apple Silicon (/opt/homebrew) and Intel (/usr/local) Macs
HOMEBREW_PREFIX="${HOMEBREW_PREFIX:-/opt/homebrew}"
export MANPATH="$HOMEBREW_PREFIX/opt/findutils/libexec/man:$MANPATH"
export MANPATH="$HOMEBREW_PREFIX/opt/gnu-indent/libexec/man:$MANPATH"
export MANPATH="$HOMEBREW_PREFIX/opt/make/libexec/man:$MANPATH"
export MANPATH="$HOMEBREW_PREFIX/opt/unzip/libexec/man:$MANPATH"
export PATH="$HOMEBREW_PREFIX/opt/findutils/libexec/gnubin:$PATH"
export PATH="$HOMEBREW_PREFIX/opt/gnu-indent/libexec/gnubin:$PATH"
export PATH="$HOMEBREW_PREFIX/opt/make/libexec/gnubin:$PATH"
export PATH="$HOMEBREW_PREFIX/opt/unzip/bin:$PATH"

# Where uv and the scripts/ helpers are installed
export PATH="$HOME/.local/bin:$PATH"

# Correct mistyped commands with "fuck". Interactive only, and needs the shell
# named explicitly since this file is sourced by both.
case $- in
*i*)
	if command -v pay-respects >/dev/null 2>&1; then
		if [ "${ZSH_VERSION:-}" != "" ]; then
			eval "$(pay-respects zsh --alias fuck)"
		elif [ "${BASH_VERSION:-}" != "" ]; then
			eval "$(pay-respects bash --alias fuck)"
		fi
	fi
	;;
esac

export SETUP=~/projects/setup
export DOTFILES=~/projects/setup/linked

# shellcheck disable=SC1091
source "$SETUP/lib/certs.sh"
if [ -f "$KEYCHAIN_CA_BUNDLE" ]; then
	export NODE_EXTRA_CA_CERTS="$KEYCHAIN_CA_BUNDLE"
fi

# shellcheck disable=SC1090 # Can't follow dynamic source path
source "$DOTFILES/shell_aliases.sh"

# shellcheck disable=SC1090 # Can't follow dynamic source path
source "$DOTFILES/shell_functions.sh"

# Changes not tracked in git
# shellcheck disable=SC1090 # Can't follow dynamic source path
source ~/.env.sh
