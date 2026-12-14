# shellcheck shell=bash
## @file
## @brief Shared setup for the run-tests.sh integration tests (bats).
##
## Every test gets a throw-away project tree in $BATS_TEST_TMPDIR:
##   $T/proj/Scripts/run-tests.sh   copy of the script under test
##   $T/proj/Scripts/prompt.txt     "INPUT=%%%" / "OUTPUT=$$$" test prompt
##   $T/proj/Scripts/models.txt     "haiku"
##   $T/proj/Data/document.pdf      fake input document
##   $T/bin/                        fake claude, bwrap and socat (first on PATH)
##   $T/rec/                        what the fake claude recorded
##   $T/tmp/                        TMPDIR for the script under test
## The working directory is $T/proj/Scripts.

bats_require_minimum_version 1.5.0

## @brief Absolute path of the script under test in the repository.
SCRIPT_SRC="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)/run-tests.sh"
## @brief Absolute path of the fake claude in the repository.
MOCK_SRC="$(cd "$BATS_TEST_DIRNAME/../mock" && pwd)/claude"

## @brief Builds the throw-away project tree and test environment.
setup_project() {
	T=$BATS_TEST_TMPDIR
	PROJ=$T/proj
	SCRIPTS=$PROJ/Scripts
	REC=$T/rec
	mkdir -p "$SCRIPTS" "$PROJ/Data" "$T/bin" "$REC" "$T/tmp"

	cp "$SCRIPT_SRC" "$SCRIPTS/run-tests.sh"
	chmod +x "$SCRIPTS/run-tests.sh"
	printf 'PDF-CONTENT-%s\n' "$RANDOM" >"$PROJ/Data/document.pdf"
	cat >"$SCRIPTS/prompt.txt" <<'EOF'
Read the document.
INPUT=%%%
OUTPUT=$$$
EOF
	printf 'haiku\n' >"$SCRIPTS/models.txt"

	cp "$MOCK_SRC" "$T/bin/claude"
	printf '#!/bin/sh\nexit 0\n' >"$T/bin/bwrap"
	printf '#!/bin/sh\nexit 0\n' >"$T/bin/socat"
	chmod +x "$T/bin/claude" "$T/bin/bwrap" "$T/bin/socat"
	echo "record_dir=$REC" >"$T/bin/mock.conf"

	export PATH="$T/bin:$PATH"
	export CLAUDE_CODE_OAUTH_TOKEN=test-token
	export TMPDIR=$T/tmp
	cd "$SCRIPTS" || return 1
}

## @brief Adds a key=value line to the fake claude's configuration.
## @param $1 key (e.g. mode, mode.haiku, sleep)
## @param $2 value
mock_set() {
	echo "$1=$2" >>"$T/bin/mock.conf"
}

## @brief Prints the number of fake claude calls recorded so far.
call_count() {
	find "$REC" -maxdepth 1 -name 'call.*' -type d | wc -l
}

## @brief Prints the record directories of all calls, one per line.
call_dirs() {
	find "$REC" -maxdepth 1 -name 'call.*' -type d | sort
}

## @brief Prints the record directories of the calls made with a model.
## @param $1 model name as passed to --model
calls_for_model() {
	local d
	for d in $(call_dirs); do
		if grep -qx -- "$1" "$d/args" && grep -qx -- '--model' "$d/args"; then
			echo "$d"
		fi
	done
}

## @brief Prints the value that follows an option in a recorded call.
## @param $1 call record directory
## @param $2 option name (e.g. --model)
arg_value() {
	awk -v o="$2" 'found { print; exit } $0 == o { found = 1 }' "$1/args"
}

## @brief Runs the script under test with stdin from /dev/null (no tty).
## @param $@ arguments for the script
run_script() {
	run --separate-stderr "$SCRIPTS/run-tests.sh" "$@" </dev/null
}

## @brief Runs the script in a pseudo-terminal and types an answer.
## Output of the script (stdout and stderr together) ends up in $output.
## @param $1 text typed into the terminal (a newline is added)
## @param $@ arguments for the script
run_script_tty() {
	local answer=$1
	shift
	local cmd
	cmd=$(printf '%q ' "$SCRIPTS/run-tests.sh" "$@")
	run bash -c "printf '%s\n' $(printf '%q' "$answer") \
		| SHELL=/bin/bash script -qefc $(printf '%q' "$cmd") /dev/null"
}

## @brief Builds a PATH in which one command is missing.
## Contains symlinks to everything in $T/bin and /usr/bin except the
## given command. Prints the new PATH value.
## @param $1 name of the command to hide
path_without() {
	local dir=$T/path-without-$1 f
	mkdir -p "$dir"
	for f in "$T"/bin/* /usr/bin/*; do
		local name=${f##*/}
		[[ $name == "$1" || $name == mock.conf || -e $dir/$name ]] && continue
		ln -s "$f" "$dir/$name"
	done
	# the fake claude resolves its symlink and reads mock.conf from $T/bin
	echo "$dir"
}

## @brief Waits until a condition command succeeds (max ~10 s).
## @param $@ command to evaluate
wait_until() {
	local i
	for ((i = 0; i < 100; i++)); do
		"$@" && return 0
		sleep 0.1
	done
	return 1
}

## @brief Succeeds if a directory has no entries.
## @param $1 directory
dir_empty() {
	[[ -z $(ls -A "$1") ]]
}
