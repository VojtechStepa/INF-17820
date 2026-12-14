#!/usr/bin/env bats
## @file
## @brief Unit tests: die, usage, parse_args, require_positive_int,
## require_positive_number, require_readable_file.

load helpers

## @brief bats hook: fresh project tree, script sourced.
setup() {
	setup_unit
}

# --- die -------------------------------------------------------------------------

@test "die prints 'Error: <message>' to stderr and exits 1" {
	run --separate-stderr die "something broke"
	[ "$status" -eq 1 ]
	[ "$stderr" = "Error: something broke" ]
	[ -z "$output" ]
}

# --- usage -----------------------------------------------------------------------

@test "usage prints every option to stdout" {
	run --separate-stderr usage
	[ "$status" -eq 0 ]
	for opt in --models --prompt --input --output --repetition -p --parallel \
		--time-limit --max-token -h --help; do
		[[ $output == *"$opt"* ]]
	done
}

@test "usage shows the defaults, placeholders, output layout and token variable" {
	run --separate-stderr usage
	for text in models.txt prompt.txt ../Data/document.pdf output 5 \
		'$$$' '%%%' log.txt CLAUDE_CODE_OAUTH_TOKEN; do
		[[ $output == *"$text"* ]]
	done
}

# --- parse_args: values -------------------------------------------------------------

@test "parse_args without arguments keeps the defaults" {
	parse_args
	[ "$MODELS_FILE" = "$SCRIPTS/models.txt" ]
	[ "$PROMPT_FILE" = "$SCRIPTS/prompt.txt" ]
	[ "$(realpath -m "$INPUT_FILE")" = "$PROJ/Data/document.pdf" ]
	[ "$OUTPUT_DIR" = "$SCRIPTS/output" ]
	[ "$REPETITIONS" = 5 ]
	[ "$PARALLEL" = 1 ]
	[ -z "$TIME_LIMIT" ]
	[ -z "$MAX_TOKEN" ]
}

@test "parse_args sets every option" {
	parse_args --models /m.txt --prompt /p.txt --input /i.pdf --output /o \
		--repetition 3 --parallel 4 --time-limit 2.5 --max-token 1000
	[ "$MODELS_FILE" = /m.txt ]
	[ "$PROMPT_FILE" = /p.txt ]
	[ "$INPUT_FILE" = /i.pdf ]
	[ "$OUTPUT_DIR" = /o ]
	[ "$REPETITIONS" = 3 ]
	[ "$PARALLEL" = 4 ]
	[ "$TIME_LIMIT" = 2.5 ]
	[ "$MAX_TOKEN" = 1000 ]
}

@test "parse_args accepts --option=value" {
	parse_args --models=/m.txt --prompt=/p.txt --input=/i.pdf --output=/o \
		--repetition=3 --parallel=4 --time-limit=2 --max-token=7
	[ "$MODELS_FILE" = /m.txt ]
	[ "$PROMPT_FILE" = /p.txt ]
	[ "$INPUT_FILE" = /i.pdf ]
	[ "$OUTPUT_DIR" = /o ]
	[ "$REPETITIONS" = 3 ]
	[ "$PARALLEL" = 4 ]
	[ "$TIME_LIMIT" = 2 ]
	[ "$MAX_TOKEN" = 7 ]
}

@test "parse_args: -p is the short form of --parallel" {
	parse_args -p 6
	[ "$PARALLEL" = 6 ]
}

@test "parse_args makes relative paths absolute from the current directory" {
	mkdir -p "$T/cwd"
	cd "$T/cwd"
	parse_args --models m.txt --prompt sub/p.txt --input ../i.pdf --output out
	[ "$MODELS_FILE" = "$T/cwd/m.txt" ]
	[ "$PROMPT_FILE" = "$T/cwd/sub/p.txt" ]
	[[ $INPUT_FILE == /* ]]
	[ "$(cd "$(dirname "$INPUT_FILE")" && pwd)/i.pdf" = "$T/i.pdf" ]
	[ "$OUTPUT_DIR" = "$T/cwd/out" ]
}

@test "parse_args does not check that files exist" {
	parse_args --models /does/not/exist --prompt /nope --input /nope.pdf
	[ "$MODELS_FILE" = /does/not/exist ]
}

@test "parse_args: the last occurrence of an option wins" {
	parse_args --repetition 2 --repetition 9
	[ "$REPETITIONS" = 9 ]
}

# --- parse_args: help and errors ------------------------------------------------------

@test "parse_args -h and --help print usage and exit 0" {
	local expected
	expected=$(usage)
	for h in -h --help; do
		run --separate-stderr parse_args --repetition 2 "$h"
		[ "$status" -eq 0 ]
		[ "$output" = "$expected" ]
	done
}

@test "parse_args rejects an unknown option naming it" {
	run --separate-stderr parse_args --bogus
	[ "$status" -eq 1 ]
	[[ $stderr == *--bogus* ]]
}

@test "parse_args rejects a positional argument naming it" {
	run --separate-stderr parse_args something
	[ "$status" -eq 1 ]
	[[ $stderr == *something* ]]
}

@test "parse_args rejects an option without value naming it" {
	for opt in --models --prompt --input --output --repetition --parallel -p \
		--time-limit --max-token; do
		run --separate-stderr parse_args "$opt"
		[ "$status" -eq 1 ]
		[[ $stderr == *"$opt"* ]]
	done
}

@test "parse_args rejects invalid numbers naming the option" {
	local -a cases=("--repetition 0" "--parallel x" "-p -1" "--max-token 1.5"
		"--time-limit 0" "--time-limit abc")
	local c
	for c in "${cases[@]}"; do
		# shellcheck disable=SC2086
		run --separate-stderr parse_args $c
		[ "$status" -eq 1 ]
		[[ $stderr == *"${c%% *}"* ]]
	done
}

# --- require_positive_int ------------------------------------------------------------

@test "require_positive_int accepts positive integers" {
	for v in 1 5 10 123 999999; do
		run --separate-stderr require_positive_int --n "$v"
		[ "$status" -eq 0 ]
		[ -z "$stderr" ]
	done
}

@test "require_positive_int rejects everything else naming option and value" {
	for v in 0 00 01 007 -1 +1 1.5 1e3 abc "" " 1" "1 " "1,000"; do
		run --separate-stderr require_positive_int --opt-name "$v"
		[ "$status" -eq 1 ]
		[[ $stderr == *--opt-name* ]]
		[[ $stderr == *"$v"* ]]
	done
}

# --- require_positive_number ----------------------------------------------------------

@test "require_positive_number accepts positive decimal numbers" {
	for v in 1 5 0.5 12.75 0.01 007 10.0; do
		run --separate-stderr require_positive_number --t "$v"
		[ "$status" -eq 0 ]
		[ -z "$stderr" ]
	done
}

@test "require_positive_number rejects everything else naming the option" {
	for v in 0 0.0 00 -1 +1 1e3 .5 5. abc "" 1m " 1" "1,5"; do
		run --separate-stderr require_positive_number --time-x "$v"
		[ "$status" -eq 1 ]
		[[ $stderr == *--time-x* ]]
	done
}

# --- require_readable_file ------------------------------------------------------------

@test "require_readable_file accepts an existing readable file" {
	echo x >"$T/f.txt"
	run --separate-stderr require_readable_file --f "$T/f.txt"
	[ "$status" -eq 0 ]
	[ -z "$stderr" ]
}

@test "require_readable_file rejects a missing file naming option and path" {
	run --separate-stderr require_readable_file --prompt "$T/missing.txt"
	[ "$status" -eq 1 ]
	[[ $stderr == *--prompt* ]]
	[[ $stderr == *"$T/missing.txt"* ]]
}

@test "require_readable_file rejects a directory" {
	mkdir "$T/d"
	run --separate-stderr require_readable_file --input "$T/d"
	[ "$status" -eq 1 ]
	[[ $stderr == *"$T/d"* ]]
}

@test "require_readable_file rejects an unreadable file" {
	[ "$(id -u)" -ne 0 ] || skip "root can read everything"
	echo x >"$T/secret"
	chmod 000 "$T/secret"
	run --separate-stderr require_readable_file --input "$T/secret"
	[ "$status" -eq 1 ]
	[[ $stderr == *"$T/secret"* ]]
}
