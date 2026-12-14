# shellcheck shell=bash
## @file
## @brief Shared setup for the run-tests.sh unit tests (bats).
##
## Reuses the throw-away project tree and fake claude of the integration
## tests (see ../integration/helpers.bash) and sources the script under
## test, so its functions and globals can be used directly.

load ../integration/helpers

## @brief Builds the project tree and sources the script under test.
setup_unit() {
	setup_project
	# shellcheck source=../../run-tests.sh
	source "$SCRIPTS/run-tests.sh"
}

## @brief Runs a command with PATH set to the given value (for the command
## only, so bats itself keeps working).
## @param $1 PATH value
## @param $@ command and its arguments
with_path() {
	local PATH=$1
	shift
	"$@"
}

## @brief Creates a directory holding executable stubs with the given names
## and prints its path.
## @param $@ command names
stub_dir() {
	local dir
	dir=$(mktemp -d "$T/stubs.XXXXXX")
	local name
	for name in "$@"; do
		printf '#!/bin/sh\nexit 0\n' >"$dir/$name"
		chmod +x "$dir/$name"
	done
	echo "$dir"
}

## @brief Runs confirm_output_dir in a pseudo-terminal and types an answer.
## Sets $status and $output like bats' run.
## @param $1 answer typed into the terminal (a newline is added)
## @param $2 directory passed to confirm_output_dir
confirm_with_answer() {
	cat >"$T/confirm.sh" <<EOF
source "$SCRIPTS/run-tests.sh"
confirm_output_dir "\$1"
EOF
	run bash -c 'printf "%s\n" "$1" | SHELL=/bin/bash script -qefc "bash $2 $3" /dev/null' \
		_ "$1" "$T/confirm.sh" "$2"
}

## @brief Prints the record directories of all fake claude calls in the
## order the calls started.
calls_in_order() {
	local d
	for d in $(call_dirs); do
		stat -c '%.9Y %n' "$d/args"
	done | sort -n | awk '{ print $2 }' | xargs -n1 dirname
}
