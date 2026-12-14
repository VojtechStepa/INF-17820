#!/usr/bin/env bats
## @file
## @brief Unit tests: read_models, model_min_rate, tokens_to_budget,
## count_occurrences, validate_prompt, render_prompt, check_dependencies,
## confirm_output_dir.

load helpers

## @brief bats hook: fresh project tree, script sourced.
setup() {
	setup_unit
}

## @brief Succeeds if two decimal numbers are equal within 1e-9.
## @param $1 first number
## @param $2 second number
num_eq() {
	awk -v a="$1" -v b="$2" 'BEGIN { d = a - b; exit !(d < 1e-9 && d > -1e-9) }'
}

# --- read_models -------------------------------------------------------------------

@test "read_models fills MODELS in file order" {
	printf 'sonnet\nhaiku\nclaude-opus-5-5\n' >"$T/m.txt"
	read_models "$T/m.txt"
	[ "${#MODELS[@]}" -eq 3 ]
	[ "${MODELS[0]}" = sonnet ]
	[ "${MODELS[1]}" = haiku ]
	[ "${MODELS[2]}" = claude-opus-5-5 ]
}

@test "read_models trims whitespace and CR, skips empty lines" {
	printf '\n  haiku \r\n\t\n\tsonnet\t\r\n\n' >"$T/m.txt"
	read_models "$T/m.txt"
	[ "${#MODELS[@]}" -eq 2 ]
	[ "${MODELS[0]}" = haiku ]
	[ "${MODELS[1]}" = sonnet ]
}

@test "read_models reads a last line without newline" {
	printf 'haiku\nsonnet' >"$T/m.txt"
	read_models "$T/m.txt"
	[ "${#MODELS[@]}" -eq 2 ]
	[ "${MODELS[1]}" = sonnet ]
}

@test "read_models rejects an unknown model naming it" {
	printf 'haiku\ngpt-5\n' >"$T/m.txt"
	run --separate-stderr read_models "$T/m.txt"
	[ "$status" -eq 1 ]
	[[ $stderr == *gpt-5* ]]
}

@test "read_models rejects a duplicate naming it" {
	printf 'opus\nhaiku\n opus\n' >"$T/m.txt"
	run --separate-stderr read_models "$T/m.txt"
	[ "$status" -eq 1 ]
	[[ $stderr == *opus* ]]
}

@test "read_models rejects a file without models naming the file" {
	printf '\n \n\r\n' >"$T/m.txt"
	run --separate-stderr read_models "$T/m.txt"
	[ "$status" -eq 1 ]
	[[ $stderr == *"$T/m.txt"* ]]
	: >"$T/empty.txt"
	run --separate-stderr read_models "$T/empty.txt"
	[ "$status" -eq 1 ]
	[[ $stderr == *"$T/empty.txt"* ]]
}

# --- model_min_rate -----------------------------------------------------------------

@test "model_min_rate prints the cache-read price of every known model" {
	local -A rate=(
		[fable]=0.20 [claude-fable-5-2]=0.20 [claude-fable-5-1]=0.25
		[claude-fable-5]=1 [opus]=0.20 [claude-opus-5-5]=0.20
		[claude-opus-5]=0.50 [claude-opus-4-8]=0.50 [claude-opus-4-7]=0.50
		[claude-opus-4-6]=0.50 [claude-opus-4-5]=0.50 [sonnet]=0.10
		[claude-sonnet-5-5]=0.10 [claude-sonnet-5]=0.20
		[claude-sonnet-4-6]=0.30 [haiku]=0.01 [claude-haiku-5-5]=0.01
		[claude-haiku-4-5]=0.10
	)
	local m
	for m in "${!rate[@]}"; do
		run --separate-stderr model_min_rate "$m"
		[ "$status" -eq 0 ]
		num_eq "$output" "${rate[$m]}"
	done
}

@test "model_min_rate fails silently for unknown models" {
	for m in gpt-5 "" Haiku HAIKU claude-mythos-5-2 claude-opus-4-1 \
		claude-sonnet-4-5 "haiku " claude; do
		run --separate-stderr model_min_rate "$m"
		[ "$status" -eq 1 ]
		[ -z "$output" ]
	done
}

# --- tokens_to_budget -----------------------------------------------------------------

@test "tokens_to_budget = tokens x rate / 1e6 with 6 decimal places" {
	run tokens_to_budget 2000000 claude-sonnet-5-5
	[ "$output" = 0.200000 ]
	run tokens_to_budget 1000000 haiku
	[ "$output" = 0.010000 ]
	run tokens_to_budget 123456 claude-opus-5
	[ "$output" = 0.061728 ]
	run tokens_to_budget 5000000 claude-fable-5
	[ "$output" = 5.000000 ]
}

# --- count_occurrences --------------------------------------------------------------

@test "count_occurrences counts literal non-overlapping occurrences" {
	local -a texts=('a$$$b' 'none' '' '$$$$$$' '$$$$' '$$$$$' $'x$$$\ny$$$\n' '$$ $$$ $$')
	local -a counts=(1 0 0 2 1 1 2 1)
	local i
	for i in "${!texts[@]}"; do
		printf '%s' "${texts[i]}" >"$T/f"
		run count_occurrences "$T/f" '$$$'
		[ "$status" -eq 0 ]
		[ "$output" -eq "${counts[i]}" ]
	done
}

@test "count_occurrences treats regex characters literally" {
	printf 'a.*b.*c' >"$T/f"
	run count_occurrences "$T/f" '.*'
	[ "$output" -eq 2 ]
	printf 'aaa' >"$T/f"
	run count_occurrences "$T/f" '.*'
	[ "$output" -eq 0 ]
	printf '%%%%%% and %%%%%%' >"$T/f"
	run count_occurrences "$T/f" '%%%'
	[ "$output" -eq 2 ]
}

# --- validate_prompt ------------------------------------------------------------------

@test "validate_prompt accepts exactly one \$\$\$ and one %%%" {
	printf 'Read %%%%%% and write $$$.\n' >"$T/p"
	run --separate-stderr validate_prompt "$T/p"
	[ "$status" -eq 0 ]
	[ -z "$stderr" ]
}

@test "validate_prompt rejects a missing or repeated \$\$\$" {
	for text in 'Read %%%%%% only' 'Read %%%%%% $$$ $$$'; do
		printf "$text" >"$T/p"
		run --separate-stderr validate_prompt "$T/p"
		[ "$status" -eq 1 ]
		[[ $stderr == *'$$$'* ]]
	done
}

@test "validate_prompt rejects a missing or repeated %%%" {
	for text in 'Write $$$ only' 'Write $$$ %%%%%% %%%%%%'; do
		printf "$text" >"$T/p"
		run --separate-stderr validate_prompt "$T/p"
		[ "$status" -eq 1 ]
		[[ $stderr == *'%%%'* ]]
	done
}

# --- render_prompt ----------------------------------------------------------------------

@test "render_prompt replaces both placeholders" {
	printf 'Read %%%%%%.\nWrite into $$$.\n' >"$T/p"
	render_prompt "$T/p" /w/log.txt /w/doc.pdf >"$T/out"
	printf 'Read /w/doc.pdf.\nWrite into /w/log.txt.\n' >"$T/expected"
	cmp "$T/out" "$T/expected"
}

@test "render_prompt keeps a missing trailing newline missing" {
	printf 'A %%%%%% B $$$' >"$T/p"
	render_prompt "$T/p" L I >"$T/out"
	printf 'A I B L' >"$T/expected"
	cmp "$T/out" "$T/expected"
}

@test "render_prompt inserts paths literally" {
	printf '[%%%%%%] [$$$]\n' >"$T/p"
	render_prompt "$T/p" '/a&b/\1/*/log $x.txt' '/c\d/&/?.pdf' >"$T/out"
	printf '%s\n' '[/c\d/&/?.pdf] [/a&b/\1/*/log $x.txt]' >"$T/expected"
	cmp "$T/out" "$T/expected"
}

@test "render_prompt leaves the rest of the text unchanged" {
	cat >"$T/p" <<'EOF'
Costs $5 and 50% off; $HOME, `cmd`, \n, *, &.
  indented line

IN=%%% OUT=$$$
EOF
	render_prompt "$T/p" /L /I >"$T/out"
	cat >"$T/expected" <<'EOF'
Costs $5 and 50% off; $HOME, `cmd`, \n, *, &.
  indented line

IN=/I OUT=/L
EOF
	cmp "$T/out" "$T/expected"
}

# --- check_dependencies -----------------------------------------------------------------

@test "check_dependencies passes when everything is available" {
	local d
	d=$(stub_dir claude jq bwrap socat)
	run --separate-stderr with_path "$d" check_dependencies
	[ "$status" -eq 0 ]
	[ -z "$stderr" ]
}

@test "check_dependencies names a missing command" {
	local missing d
	for missing in claude jq bwrap socat; do
		local -a others=()
		for c in claude jq bwrap socat; do
			[ "$c" = "$missing" ] || others+=("$c")
		done
		d=$(stub_dir "${others[@]}")
		run --separate-stderr with_path "$d" check_dependencies
		[ "$status" -eq 1 ]
		[[ $stderr == *"$missing"* ]]
	done
}

@test "check_dependencies needs timeout only with TIME_LIMIT" {
	local d
	d=$(stub_dir claude jq bwrap socat)
	TIME_LIMIT=""
	run --separate-stderr with_path "$d" check_dependencies
	[ "$status" -eq 0 ]
	TIME_LIMIT=1
	run --separate-stderr with_path "$d" check_dependencies
	[ "$status" -eq 1 ]
	[[ $stderr == *timeout* ]]
	d=$(stub_dir claude jq bwrap socat timeout)
	run --separate-stderr with_path "$d" check_dependencies
	[ "$status" -eq 0 ]
}

@test "check_dependencies requires a non-empty CLAUDE_CODE_OAUTH_TOKEN" {
	local d
	d=$(stub_dir claude jq bwrap socat)
	unset CLAUDE_CODE_OAUTH_TOKEN
	run --separate-stderr with_path "$d" check_dependencies
	[ "$status" -eq 1 ]
	[[ $stderr == *CLAUDE_CODE_OAUTH_TOKEN* ]]
	CLAUDE_CODE_OAUTH_TOKEN=""
	run --separate-stderr with_path "$d" check_dependencies
	[ "$status" -eq 1 ]
	[[ $stderr == *CLAUDE_CODE_OAUTH_TOKEN* ]]
}

# --- confirm_output_dir -------------------------------------------------------------------

@test "confirm_output_dir returns silently for a missing path" {
	run --separate-stderr confirm_output_dir "$T/not-there" </dev/null
	[ "$status" -eq 0 ]
	[ -z "$stderr" ]
	[ -z "$output" ]
}

@test "confirm_output_dir rejects an existing file" {
	touch "$T/file"
	run --separate-stderr confirm_output_dir "$T/file" </dev/null
	[ "$status" -eq 1 ]
	[[ $stderr == *"$T/file"* ]]
}

@test "confirm_output_dir warns and fails without a terminal" {
	mkdir "$T/out"
	run --separate-stderr confirm_output_dir "$T/out" </dev/null
	[ "$status" -eq 1 ]
	[[ $stderr == *"$T/out"* ]]
}

@test "confirm_output_dir continues on y / yes in any case" {
	mkdir "$T/out"
	for a in y Y yes YES Yes; do
		confirm_with_answer "$a" "$T/out"
		[ "$status" -eq 0 ]
		[[ $output == *"Continue? [y/N]"* ]]
	done
}

@test "confirm_output_dir aborts on any other answer" {
	mkdir "$T/out"
	for a in n N no "" maybe yy " "; do
		confirm_with_answer "$a" "$T/out"
		[ "$status" -eq 1 ]
		[[ $output == *aborted* ]]
	done
}
