#!/usr/bin/env bats
# Tests for steps/01_update_repo.sh: the pull, the removed_* diff, and the
# re-exec required by docs/adr/0006-the-run-reexecs-after-a-pull.md.
#
# The fixture is a throwaway origin plus a clone of it wired to a minimal run.sh,
# so each "start:" line in the output counts one more process.

load test_helper

setup() {
	# bats creates and removes $BATS_TEST_TMPDIR itself. mktemp -d is blocked in
	# Claude sessions, and no teardown means no rm for the wrapper to refuse.
	TEST_DIR="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
	# Brings the snapshot dir the step itself mktemps under the same umbrella.
	export TMPDIR="$TEST_DIR"

	export GIT_CONFIG_GLOBAL="$TEST_DIR/.gitconfig"
	export GIT_CONFIG_NOSYSTEM=1
	printf '[user]\n\tname = Test\n\temail = test@example.com\n[commit]\n\tgpgsign = false\n[init]\n\tdefaultBranch = master\n' \
		>"$GIT_CONFIG_GLOBAL"

	ORIGIN="$TEST_DIR/origin"
	CLONE="$TEST_DIR/clone"

	mkdir -p "$ORIGIN/state" "$ORIGIN/steps" "$ORIGIN/lib"
	printf 'alpha\nbeta\n' >"$ORIGIN/state/brew_packages.txt"
	local kind
	for kind in brew_casks vscode_extensions npm_packages linked_files brew_taps; do
		: >"$ORIGIN/state/$kind.txt"
	done
	cp "$REPO_ROOT/steps/01_update_repo.sh" "$ORIGIN/steps/"
	cp "$REPO_ROOT/lib/colors.sh" "$REPO_ROOT/lib/packages.sh" "$ORIGIN/lib/"
	write_harness "$ORIGIN/run.sh"

	git -C "$ORIGIN" init --quiet
	git -C "$ORIGIN" add -A
	git -C "$ORIGIN" commit --quiet -m initial
	git clone --quiet "$ORIGIN" "$CLONE"
}

# Stands in for run.sh: supplies the $SETUP and $RUN_ARGS the step file reads.
write_harness() {
	cat >"$1" <<-'EOF'
		#!/opt/homebrew/bin/bash
		set -euo pipefail
		SETUP="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
		export SETUP
		RUN_ARGS=("$@")
		cd "$SETUP"
		source lib/colors.sh
		source lib/packages.sh
		echo "start:${RUN_ARGS[*]:-}"
		source steps/01_update_repo.sh
		echo "removed_packages:${removed_packages//$'\n'/,}"
		echo "snapshot:${SETUP_PRE_PULL_STATE:-cleared}"
	EOF
	chmod +x "$1"
}

commit_upstream() {
	git -C "$ORIGIN" add -A
	git -C "$ORIGIN" commit --quiet -m "$1"
}

count_lines() {
	grep -c "$1" <<<"$output" || true
}

@test "a pull that lands commits re-execs the run" {
	printf 'alpha\n' >"$ORIGIN/state/brew_packages.txt"
	commit_upstream "drop beta"

	run "$CLONE/run.sh"
	[[ "$status" -eq 0 ]]
	[[ "$(count_lines '^start:')" -eq 2 ]]
}

@test "the re-exec replays the original arguments" {
	printf 'alpha\n' >"$ORIGIN/state/brew_packages.txt"
	commit_upstream "drop beta"

	run "$CLONE/run.sh" --clean --only 1
	[[ "$status" -eq 0 ]]
	[[ "$(count_lines '^start:--clean --only 1$')" -eq 2 ]]
}

@test "state removed upstream is detected across the re-exec" {
	printf 'alpha\n' >"$ORIGIN/state/brew_packages.txt"
	commit_upstream "drop beta"

	run "$CLONE/run.sh"
	[[ "$status" -eq 0 ]]
	[[ "$output" == *"removed_packages:beta"* ]]
}

@test "state added upstream is not reported as removed" {
	printf 'alpha\nbeta\ngamma\n' >"$ORIGIN/state/brew_packages.txt"
	commit_upstream "add gamma"

	run "$CLONE/run.sh"
	[[ "$status" -eq 0 ]]
	[[ "$output" == *"removed_packages:"* ]]
	[[ "$output" != *"removed_packages:gamma"* ]]
}

@test "nothing to pull means no re-exec" {
	run "$CLONE/run.sh"
	[[ "$status" -eq 0 ]]
	[[ "$(count_lines '^start:')" -eq 1 ]]
	[[ "$(strip_ansi "$output")" == *"Up to date"* ]]
}

@test "the pre-pull snapshot is cleared before later steps run" {
	printf 'alpha\n' >"$ORIGIN/state/brew_packages.txt"
	commit_upstream "drop beta"

	run "$CLONE/run.sh"
	[[ "$status" -eq 0 ]]
	[[ "$output" == *"snapshot:cleared"* ]]
	[[ "$output" != *"snapshot:$TMPDIR"* ]]
	run find "$TMPDIR" -maxdepth 1 -name 'setup-state.*'
	[[ "$output" == "" ]]
}

@test "run.sh captures its arguments for the re-exec" {
	grep -qF 'RUN_ARGS=("$@")' "$REPO_ROOT/run.sh"
}
