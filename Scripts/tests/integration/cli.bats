#!/usr/bin/env bats
## @file
## @brief Integration tests: help, argument validation, dependency checks
## and the confirmation for an existing output directory.

load helpers

## @brief bats hook: fresh project tree for every test.
setup() {
	setup_project
}

## @brief Asserts a validation failure: exit 1, message, no claude call.
## @param $1 text that must appear in stderr
assert_validation_error() {
	[ "$status" -eq 1 ]
	[[ $stderr == *"$1"* ]]
	[ "$(call_count)" -eq 0 ]
}

# --- help -------------------------------------------------------------------

@test "-h prints usage with all options and exits 0" {
	run_script -h
	[ "$status" -eq 0 ]
	[[ $output == *Usage* ]]
	for opt in --models --prompt --input --output --repetition --parallel \
		--time-limit --max-token --help; do
		[[ $output == *"$opt"* ]]
	done
	[ "$(call_count)" -eq 0 ]
}

@test "--help prints usage and exits 0" {
	run_script --help
	[ "$status" -eq 0 ]
	[[ $output == *Usage* ]]
}

# --- options ----------------------------------------------------------------

@test "unknown option is rejected" {
	run_script --bogus
	assert_validation_error "--bogus"
}

@test "misspelled --repetetion is rejected" {
	run_script --repetetion 2
	assert_validation_error "--repetetion"
}

@test "option without value is rejected" {
	run_script --models
	assert_validation_error "--models"
}

@test "unexpected positional argument is rejected" {
	run_script extra
	assert_validation_error "extra"
}

@test "--repetition rejects non-positive and non-integer values" {
	for v in 0 -1 abc 1.5 "" +3 " 2"; do
		run_script --repetition "$v"
		assert_validation_error "--repetition"
	done
}

@test "--parallel rejects non-positive and non-integer values" {
	for v in 0 -2 x 1.5; do
		run_script --parallel "$v"
		assert_validation_error "--parallel"
	done
}

@test "-p rejects a missing value" {
	run_script -p
	assert_validation_error "-p"
}

@test "--max-token rejects non-positive and non-integer values" {
	for v in 0 -5 1e6 lots; do
		run_script --max-token "$v"
		assert_validation_error "--max-token"
	done
}

@test "--time-limit rejects non-positive and non-numeric values" {
	for v in 0 -1 0.0 abc 1m; do
		run_script --time-limit "$v"
		assert_validation_error "--time-limit"
	done
}

@test "option=value syntax is accepted" {
	run_script --repetition=1 --output="$T/out"
	[ "$status" -eq 0 ]
	[ "$(call_count)" -eq 1 ]
}

# --- input files ------------------------------------------------------------

@test "missing models file is rejected" {
	run_script --models "$T/nope.txt"
	assert_validation_error "nope.txt"
}

@test "missing default models file is rejected" {
	rm "$SCRIPTS/models.txt"
	run_script
	assert_validation_error "models.txt"
}

@test "missing prompt file is rejected" {
	run_script --prompt "$T/nope-prompt.txt"
	assert_validation_error "nope-prompt.txt"
}

@test "missing input file is rejected" {
	run_script --input "$T/nope.pdf"
	assert_validation_error "nope.pdf"
}

@test "missing default input file is rejected" {
	rm "$PROJ/Data/document.pdf"
	run_script
	assert_validation_error "document.pdf"
}

# --- models -----------------------------------------------------------------

@test "unknown model is rejected" {
	printf 'haiku\ngpt-5\n' >"$SCRIPTS/models.txt"
	run_script
	assert_validation_error "gpt-5"
}

@test "duplicate model is rejected" {
	printf 'haiku\nsonnet\nhaiku\n' >"$SCRIPTS/models.txt"
	run_script
	assert_validation_error "haiku"
}

@test "models file without any model is rejected" {
	printf '\n   \n\n' >"$SCRIPTS/models.txt"
	run_script
	assert_validation_error "models.txt"
}

@test "all aliases and current model IDs are accepted" {
	printf '%s\n' fable opus sonnet haiku \
		claude-fable-5-2 claude-opus-5-5 claude-sonnet-5-5 claude-haiku-5-5 \
		>"$SCRIPTS/models.txt"
	run_script --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
	[ "$(call_count)" -eq 8 ]
}

# --- prompt placeholders ----------------------------------------------------

@test "prompt without \$\$\$ is rejected" {
	printf 'INPUT=%%%%%%\nOUTPUT=here\n' >"$SCRIPTS/prompt.txt"
	run_script
	assert_validation_error '$$$'
}

@test "prompt with \$\$\$ twice is rejected" {
	printf 'INPUT=%%%%%%\nOUTPUT=$$$\nAGAIN=$$$\n' >"$SCRIPTS/prompt.txt"
	run_script
	assert_validation_error '$$$'
}

@test "prompt without %%% is rejected" {
	printf 'INPUT=doc\nOUTPUT=$$$\n' >"$SCRIPTS/prompt.txt"
	run_script
	assert_validation_error '%%%'
}

@test "prompt with %%% twice is rejected" {
	printf 'INPUT=%%%%%%\nOUTPUT=$$$\nAGAIN=%%%%%%\n' >"$SCRIPTS/prompt.txt"
	run_script
	assert_validation_error '%%%'
}

# --- validation stops at the first error -------------------------------------

@test "only the first validation error is reported" {
	printf 'gpt-5\n' >"$SCRIPTS/models.txt"
	run_script --repetition 0 --input "$T/nope.pdf"
	[ "$status" -eq 1 ]
	[ "$(grep -ci 'error' <<<"$stderr")" -eq 1 ]
	[ "$(call_count)" -eq 0 ]
}

# --- dependencies and authentication -----------------------------------------

@test "missing claude is rejected" {
	PATH=$(path_without claude) run_script
	assert_validation_error "claude"
}

@test "missing jq is rejected" {
	PATH=$(path_without jq) run_script
	assert_validation_error "jq"
}

@test "missing bwrap is rejected" {
	PATH=$(path_without bwrap) run_script
	assert_validation_error "bwrap"
}

@test "missing socat is rejected" {
	PATH=$(path_without socat) run_script
	assert_validation_error "socat"
}

@test "missing timeout is rejected only with --time-limit" {
	local p
	p=$(path_without timeout)
	PATH=$p run_script --time-limit 5
	assert_validation_error "timeout"
	PATH=$p run_script --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
}

@test "missing CLAUDE_CODE_OAUTH_TOKEN is rejected" {
	unset CLAUDE_CODE_OAUTH_TOKEN
	run_script
	assert_validation_error "CLAUDE_CODE_OAUTH_TOKEN"
}

@test "empty CLAUDE_CODE_OAUTH_TOKEN is rejected" {
	CLAUDE_CODE_OAUTH_TOKEN="" run_script
	assert_validation_error "CLAUDE_CODE_OAUTH_TOKEN"
}

# --- existing output directory ------------------------------------------------

@test "existing output path that is a file is rejected" {
	touch "$T/out"
	run_script --output "$T/out"
	assert_validation_error "$T/out"
}

@test "existing output directory without a terminal aborts" {
	mkdir "$T/out"
	run_script --output "$T/out"
	assert_validation_error "$T/out"
}

@test "existing output directory: answering n aborts" {
	mkdir "$T/out"
	run_script_tty n --repetition 1 --output "$T/out"
	[ "$status" -eq 1 ]
	[ "$(call_count)" -eq 0 ]
}

@test "existing output directory: answering y continues" {
	mkdir "$T/out"
	run_script_tty y --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
	[ "$(call_count)" -eq 1 ]
	[ -f "$T/out/haiku/1/log.txt" ]
}

@test "missing output directory needs no confirmation" {
	run_script --repetition 1 --output "$T/new/nested/out"
	[ "$status" -eq 0 ]
	[ -f "$T/new/nested/out/haiku/1/log.txt" ]
}
