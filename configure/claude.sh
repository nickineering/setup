# shellcheck shell=bash
# shellcheck disable=SC2154 # Variables like $green are defined in lib/colors.sh
# Sourced by run.sh

CLAUDE_DIR="$HOME/.claude"
CLAUDE_DOTFILES="$DOTFILES/claude"
CLAUDE_COPIED="$SETUP/copied/claude"

mkdir -p "$CLAUDE_DIR"

create_link "$CLAUDE_DOTFILES/settings.json" "$CLAUDE_DIR/settings.json" "claude/settings.json"
create_link "$CLAUDE_DOTFILES/CLAUDE.md" "$CLAUDE_DIR/CLAUDE.md" "claude/CLAUDE.md"
# Bedrock rates run 10% over API list and never change mid-lifecycle, so this
# only needs a new entry when a model launches.
create_link "$CLAUDE_DOTFILES/ccusage.json" "$CLAUDE_DIR/ccusage.json" "claude/ccusage.json"
create_link "$CLAUDE_DOTFILES/skills" "$CLAUDE_DIR/skills" "claude/skills"

# CLI tools (extensionless in ~/.local/bin for PATH access)
mkdir -p "$HOME/.local/bin"
create_link "$CLAUDE_DOTFILES/terminator.sh" "$HOME/.local/bin/terminator" "terminator"
create_link "$CLAUDE_DOTFILES/claude-aws.sh" "$HOME/.local/bin/claude-aws" "claude-aws"

# PATH wrappers (extensionless in bin/ — terminator prepends this to PATH)
mkdir -p "$CLAUDE_DOTFILES/bin"
for wrapper in "$CLAUDE_DOTFILES"/wrappers/*.sh; do
	[[ -f "$wrapper" ]] || continue
	name="$(basename "${wrapper%.sh}")"
	create_link "$wrapper" "$CLAUDE_DOTFILES/bin/$name" "bin/$name"
done

if [ ! -f "$CLAUDE_DIR/CLAUDE.local.md" ]; then
	cp "$CLAUDE_COPIED/CLAUDE.local.md" "$CLAUDE_DIR/CLAUDE.local.md"
	info "Claude Code: created local instructions template"
fi
