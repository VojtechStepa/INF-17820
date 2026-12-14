#!/usr/bin/env bats
## @file
## @brief Unit tests: run_one, run_all, main (against the fake claude).

load helpers

## @brief bats hook: fresh project tree, script sourced, globals pointing
## into the test tree.
setup() {
	setup_unit
	OUTPUT_DIR=$T/out
	INPUT_FILE=$PROJ/Data/document.pdf
	PROMPT_FILE=$SCRIPTS/prompt.txt
	TIME_LIMIT=""
	MAX_TOKEN=""
	PARALLEL=1
	REPETITIONS=1
}

# --- run_one -----------------------------------------------------------------------------

@test "run_one stores log with footer, session.json and stderr.txt" {
	run --separate-stderr run_one sonnet 3
	[ "$status" -eq 0 ]
	local d=$T/out/sonnet/3
	[ -f "$d/session.json" ]
	[ -f "$d/stderr.txt" ]
	[ "$(sed -n 1p "$d/log.txt")" = "ANSWER from sonnet" ]
	[ "$(sed -n 2p "$d/log.txt")" = sonnet ]
	[ "$(sed -n 4p "$d/log.txt")" = "tokens total: 110" ]
	[ "$(jq -r .type "$d/session.json")" = result ]
	[ "$(call_count)" -eq 1 ]
}

@test "run_one runs claude in a fresh workdir with the input copy" {
	run run_one haiku 1
	[ "$status" -eq 0 ]
	local c
	c=$(call_dirs)
	[[ $(cat "$c/cwd") == "$TMPDIR"/* ]]
	[ "$(cat "$c/workdir-listing")" = document.pdf ]
	cmp "$c/input-copy" "$INPUT_FILE"
	[ "$(sed -n 's/^OUTPUT=//p' "$c/prompt")" = "$(cat "$c/cwd")/log.txt" ]
	[ "$(sed -n 's/^INPUT=//p' "$c/prompt")" = "$(cat "$c/cwd")/document.pdf" ]
}

@test "run_one passes only the documented environment" {
	export UNRELATED=1 ANTHROPIC_API_KEY=x
	run run_one haiku 1
	[ "$status" -eq 0 ]
	local names
	names=$(cut -d= -f1 "$(call_dirs)/env" | sort | tr '\n' ' ')
	# the shell running the fake claude adds PWD, SHLVL and _
	for n in $names; do
		case $n in
		HOME | PATH | LANG | CLAUDE_CONFIG_DIR | CLAUDE_CODE_OAUTH_TOKEN | \
			DISABLE_AUTOUPDATER | PWD | OLDPWD | SHLVL | _) ;;
		*) echo "unexpected variable $n" >&2 && false ;;
		esac
	done
	grep -qx 'DISABLE_AUTOUPDATER=1' "$(call_dirs)/env"
	local home cfg
	home=$(sed -n 's/^HOME=//p' "$(call_dirs)/env")
	cfg=$(sed -n 's/^CLAUDE_CONFIG_DIR=//p' "$(call_dirs)/env")
	[[ $home == "$TMPDIR"/* && $cfg == "$TMPDIR"/* ]]
}

@test "run_one passes the documented claude arguments" {
	run run_one claude-opus-5-5 1
	[ "$status" -eq 0 ]
	local c
	c=$(call_dirs)
	grep -qx -- -p "$c/args"
	[ "$(arg_value "$c" --model)" = claude-opus-5-5 ]
	[ "$(arg_value "$c" --output-format)" = json ]
	[ "$(arg_value "$c" --tools)" = "$TOOLS" ]
	[ "$(arg_value "$c" --permission-mode)" = acceptEdits ]
	[ "$(arg_value "$c" --permission-prompts)" = none ]
	for f in --no-session-persistence --restricted --strict-mcp-config \
		--disable-slash-commands; do
		grep -qx -- "$f" "$c/args"
	done
	[ "$(jq -cS . "$c/settings.json")" = "$(build_settings "$T/out" | jq -cS .)" ]
	run ! grep -qx -- --max-budget-usd "$c/args"
}

@test "run_one passes --max-budget-usd from MAX_TOKEN" {
	MAX_TOKEN=2000000
	run run_one claude-sonnet-5-5 1
	[ "$status" -eq 0 ]
	[ "$(arg_value "$(call_dirs)" --max-budget-usd)" = \
		"$(tokens_to_budget 2000000 claude-sonnet-5-5)" ]
}

@test "run_one removes old results before running" {
	mkdir -p "$T/out/haiku/1"
	for f in log.txt session.json stderr.txt; do echo OLD >"$T/out/haiku/1/$f"; done
	mock_set mode nolog
	run --separate-stderr run_one haiku 1
	[ "$status" -eq 1 ]
	[ ! -e "$T/out/haiku/1/log.txt" ]
	run ! grep -q OLD "$T/out/haiku/1/session.json" "$T/out/haiku/1/stderr.txt"
}

@test "run_one fails with a message when log.txt is missing" {
	mock_set mode nolog
	run --separate-stderr run_one haiku 2
	[ "$status" -eq 1 ]
	[ -n "$stderr" ]
}

@test "run_one fails when claude exits non-zero and keeps its stderr" {
	mock_set mode fail
	run --separate-stderr run_one haiku 1
	[ "$status" -eq 1 ]
	[ -n "$stderr" ]
	grep -q boom "$T/out/haiku/1/stderr.txt"
}

@test "run_one fails when the result reports is_error" {
	mock_set mode is_error
	run --separate-stderr run_one haiku 1
	[ "$status" -eq 1 ]
	[ -n "$stderr" ]
}

@test "run_one fails when TIME_LIMIT is exceeded" {
	mock_set mode hang
	TIME_LIMIT=0.03
	local start=$SECONDS
	run --separate-stderr run_one haiku 1
	[ "$status" -eq 1 ]
	((SECONDS - start < 20))
}

@test "run_one always removes its temporary root" {
	run run_one haiku 1
	dir_empty "$TMPDIR"
	mock_set mode fail
	run run_one haiku 2
	[ "$status" -eq 1 ]
	dir_empty "$TMPDIR"
}

# --- run_all -------------------------------------------------------------------------------

@test "run_all runs models in order, each REPETITIONS times" {
	MODELS=(sonnet haiku)
	REPETITIONS=2
	mock_set sleep 0.05
	run --separate-stderr run_all
	[ "$status" -eq 0 ]
	local order
	order=$(for c in $(calls_in_order); do arg_value "$c" --model; done | paste -sd' ')
	[ "$order" = "sonnet sonnet haiku haiku" ]
	for m in sonnet haiku; do
		for r in 1 2; do
			[ -f "$T/out/$m/$r/log.txt" ]
		done
	done
	[ -n "$stderr" ]
}

@test "run_all stops starting sessions after a failure" {
	MODELS=(sonnet haiku)
	REPETITIONS=2
	mock_set mode.sonnet fail
	run --separate-stderr run_all
	[ "$status" -eq 1 ]
	[ "$(call_count)" -eq 1 ]
}

@test "run_all runs at most PARALLEL sessions at once" {
	MODELS=(sonnet haiku)
	REPETITIONS=3
	PARALLEL=4
	mock_set sleep 1
	run run_all
	[ "$status" -eq 0 ]
	[ "$(cat "$REC/max_active")" -eq 4 ]
	[ "$(call_count)" -eq 6 ]
}

@test "run_all lets running sessions finish after a failure" {
	MODELS=(sonnet haiku)
	REPETITIONS=2
	PARALLEL=3
	mock_set sleep.sonnet 1.5
	mock_set mode.haiku fail
	run run_all
	[ "$status" -eq 1 ]
	[ "$(calls_for_model haiku | wc -l)" -eq 1 ]
	[ -f "$T/out/sonnet/1/log.txt" ]
	[ -f "$T/out/sonnet/2/log.txt" ]
}

# --- main ------------------------------------------------------------------------------------

@test "main exits 0 when all sessions succeed" {
	run --separate-stderr main --repetition 2 --output "$T/main-out" </dev/null
	[ "$status" -eq 0 ]
	[ -f "$T/main-out/haiku/2/log.txt" ]
}

@test "main exits 0 for -h" {
	run --separate-stderr main -h </dev/null
	[ "$status" -eq 0 ]
	[ "$(call_count)" -eq 0 ]
}

@test "main exits 1 on a validation error without running anything" {
	run --separate-stderr main --input "$T/missing.pdf" </dev/null
	[ "$status" -eq 1 ]
	[ "$(call_count)" -eq 0 ]
}

@test "main exits 1 when the output directory exists and nobody confirms" {
	mkdir "$T/main-out"
	run --separate-stderr main --output "$T/main-out" </dev/null
	[ "$status" -eq 1 ]
	[ "$(call_count)" -eq 0 ]
}

@test "main exits 1 when a session fails" {
	mock_set mode nolog
	run --separate-stderr main --output "$T/main-out" </dev/null
	[ "$status" -eq 1 ]
}
