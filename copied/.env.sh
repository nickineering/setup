#!/opt/homebrew/bin/bash

# ------------------------------------------------------------------------------------ #
# !                           Your secrets are safe with me
# Version control won't see us here. We're sourced in ~/.bash_profile and ~/.zshrc
# ------------------------------------------------------------------------------------ #

# GitLab syncing configuration (run.sh syncs repos to ~/work)
# export GITLAB_GROUP="your-group"
# Optional: exclude specific subdirectories from sync:
# export GITLAB_EXCLUDE_DIRS="unsynced|bugs"
# Optional: clone no new repos, mirroring them as placeholder directories.
# Same as passing --placeholders-only to a single run; see the README.
# export GITLAB_PLACEHOLDERS_ONLY=1

# Dock apps to ignore on this machine (pipe-separated).
# Suppresses "not found" warnings for apps not installed, and
# "not managed by setup" warnings for apps present but not in the managed list.
# export DOCK_IGNORE_APPS="NordVPN|Spotify"

# Login items to ignore on this machine (pipe-separated).
# Suppresses "not managed by setup" warnings for login items not in the managed list.
# export LOGIN_IGNORE_APPS="Slack|iTerm"
