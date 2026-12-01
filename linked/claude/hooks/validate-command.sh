#!/bin/bash
# PreToolUse hook for Bash. AWS credential scoping only — the sandbox, the
# permission rules and the auto mode classifier cover everything else. See
# docs/adr/0005-command-hook-covers-aws-only.md.
#
# Two rules live here because no other layer can express them:
#
#   1. A --profile other than the one claude-aws granted crosses a credential
#      boundary, so it is a hard block, not a prompt.
#   2. Whether an AWS call mutates is decided by its API action, a positional
#      word that prefix-matching permission rules cannot reach.

set -uo pipefail

INPUT=$(cat)
[[ "$(jq -r '.tool_name' <<<"$INPUT")" == "Bash" ]] || exit 0
COMMAND=$(jq -r '.tool_input.command // empty' <<<"$INPUT")
[[ -n "$COMMAND" ]] || exit 0

ask() {
	printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "$1"
	exit 0
}

block() {
	echo "BLOCKED: $1" >&2
	exit 2
}

# Action prefixes that only read. Anything unrecognised falls through to the
# approval prompt, so a new mutating verb fails closed rather than open.
# The hyphenated entries are prefixes; `wait` and `help` are whole actions.
# `export-` is deliberately absent: `ec2 export-image` writes.
READONLY_ACTION='^(describe-|list-|get-|filter-|head-|batch-get-|check-|decode-|estimate-|lookup-|preview-|query-|scan-|search-|select-|simulate-|test-|validate-|download-)|^(wait|help)$'

# S3's high-level commands are verbs, not API actions, so they need their own
# list. `s3api` is action-based and goes through READONLY_ACTION.
S3_WRITE_VERBS=' cp mv rm sync mb rb website presign '

# Global flags taking a separate value, so it is not read as the service or the
# action: in `aws --region eu-west-1 ec2 describe-x` the service is ec2.
#
# Only genuinely value-taking flags belong here. A boolean listed by mistake
# makes the parser skip the next word, which can drop the service and leave a
# mutating action looking like a usage message. Booleans need no entry — the
# generic `-*` branch already ignores them.
VALUE_FLAGS=' --profile --region --output --endpoint-url --query --ca-bundle --cli-read-timeout --cli-connect-timeout --color --cli-binary-format '

# Wrappers that run their argument as a command, peeled so the aws call behind
# them is still examined. Must not include `timeout`/`nice`/`time`: those take a
# value of their own, so peeling one word would leave the value as the command.
EXEC_WRAPPERS=' env command builtin nohup stdbuf '

check_aws() {
	local cmd="$1" first requested granted service action w i skip=0
	local -a words positional=()

	# Peel leading whitespace, VAR=value assignments and exec wrappers until the
	# real command is the first word, repeating because they combine:
	# `env AWS_PAGER= aws …` needs all three passes.
	#
	# Whitespace counts: splitting a chain leaves it on every segment but the
	# first, and untrimmed ` aws …` reads as an empty command. Assignments are
	# stripped in bash, not sed, because the sed form needs the GNU-only `\+`.
	while :; do
		cmd="${cmd#"${cmd%%[![:space:]]*}"}"
		if [[ "$cmd" =~ ^[A-Za-z_][A-Za-z_0-9]*=[^[:space:]]*[[:space:]] ]]; then
			cmd="${cmd#"${BASH_REMATCH[0]}"}"
			continue
		fi
		first=${cmd%% *}
		if [[ "$first" != "$cmd" && "$EXEC_WRAPPERS" == *" ${first##*/} "* ]]; then
			cmd="${cmd#"$first"}"
			continue
		fi
		break
	done

	# A path on the command itself is fine to leave in place: the word loop
	# below starts at index 1, so only the basename comparison needs it off.
	first=${cmd%% *}
	[[ "${first##*/}" == "aws" ]] || return 0

	# 1. Credential boundary. Checked first, and on the raw text, so it applies
	#    even to a call this script would otherwise consider read-only.
	if [[ "$cmd" =~ (--profile[[:space:]]+|--profile=)([^[:space:]]+) ]]; then
		requested="${BASH_REMATCH[2]}"
		granted=""
		if [[ -n "${CLAUDE_AWS_STATE:-}" && -f "$CLAUDE_AWS_STATE" ]]; then
			granted=$(cat "$CLAUDE_AWS_STATE")
		fi
		if [[ "$requested" != "$granted" ]]; then
			block "AWS profile '$requested' not granted. Current access: ${granted:-none}"
		fi
	fi

	# 2. Find the service and action positionally, skipping flags and values.
	read -r -a words <<<"$cmd"
	for ((i = 1; i < ${#words[@]}; i++)); do
		w="${words[i]}"
		if ((skip)); then
			skip=0
			continue
		fi
		case "$w" in
		--*=*) continue ;;
		-*)
			[[ "$VALUE_FLAGS" == *" $w "* ]] && skip=1
			continue
			;;
		*) positional+=("$w") ;;
		esac
	done

	service="${positional[0]:-}"
	action="${positional[1]:-}"

	# No action means a usage message: bare `aws`, `aws ec2`, `aws help`.
	[[ -z "$action" || "$service" == "help" ]] && return 0
	[[ "$action" == "help" ]] && return 0

	if [[ "$service" == "s3" ]]; then
		[[ "$S3_WRITE_VERBS" == *" $action "* ]] && ask "AWS S3 write operation: s3 $action"
		return 0
	fi

	[[ "$action" =~ $READONLY_ACTION ]] && return 0
	ask "AWS mutating operation: $service $action"
}

# Split on shell separators so `ls && aws ec2 terminate-instances` is still
# seen. Over-splitting is harmless: a non-aws segment is ignored.
#
# Command substitutions and subshells must stay in the separator list. Without
# them `out=$(aws --profile other-account …)` is one segment the assignment
# stripper cannot read, and `$( )` becomes a way around the credential boundary
# this file exists to enforce.
while IFS= read -r segment; do
	[[ -n "$segment" ]] && check_aws "$segment"
done <<<"$(sed 's/&&/\n/g; s/||/\n/g; s/[;|]/\n/g; s/\$(/\n/g; s/[`(){}]/\n/g' <<<"$COMMAND")"

exit 0
