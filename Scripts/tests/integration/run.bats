#!/usr/bin/env bats
## @file
## @brief Integration tests: the claude runs, their isolation, the output
## layout and footer, limits, failures, parallelism and cleanup.

load helpers

## @brief bats hook: fresh project tree for every test.
setup() {
	setup_project
}

## @brief Regex of the footer date line (ISO 8601 with offset).
DATE_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2}$'

## @brief Asserts a complete, successful run directory.
## Checks log.txt (mock answer + 4 footer lines), session.json, stderr.txt.
## @param $1 run directory ({out}/{model}/{rep})
## @param $2 model name as written in the models file
assert_run_ok() {
	local dir=$1 model=$2
	local -a lines
	[ -f "$dir/session.json" ]
	[ -f "$dir/stderr.txt" ]
	mapfile -t lines <"$dir/log.txt"
	[ "${#lines[@]}" -eq 5 ]
	[[ ${lines[0]} == "ANSWER from "* ]]
	[ "${lines[1]}" = "$model" ]
	[[ ${lines[2]} =~ $DATE_RE ]]
	[ "${lines[3]}" = "tokens total: 110" ]
	[ "${lines[4]}" = "tokens input: 11; output: 22; cache write: 44; cache read: 33" ]
}

# --- happy path and layout -----------------------------------------------------

@test "every model runs --repetition times with complete output" {
	printf 'haiku\nsonnet\n' >"$SCRIPTS/models.txt"
	run_script --repetition 2 --output "$T/out"
	[ "$status" -eq 0 ]
	[ "$(call_count)" -eq 4 ]
	for m in haiku sonnet; do
		[ "$(calls_for_model "$m" | wc -l)" -eq 2 ]
		for r in 1 2; do
			assert_run_ok "$T/out/$m/$r" "$m"
		done
	done
	[ ! -e "$T/out/haiku/3" ]
}

@test "defaults: models.txt, prompt.txt, ../Data/document.pdf, 5 repetitions, ./output" {
	run_script
	[ "$status" -eq 0 ]
	[ "$(call_count)" -eq 5 ]
	for r in 1 2 3 4 5; do
		assert_run_ok "$SCRIPTS/output/haiku/$r" haiku
	done
}

@test "defaults are found relative to the script, not the current directory" {
	cd "$T"
	run_script --repetition 1
	[ "$status" -eq 0 ]
	assert_run_ok "$SCRIPTS/output/haiku/1" haiku
}

@test "relative paths given as options are relative to the current directory" {
	mkdir -p "$T/my"
	printf 'sonnet\n' >"$T/my/models.txt"
	cp "$SCRIPTS/prompt.txt" "$T/my/p.txt"
	printf 'OTHER\n' >"$T/my/other.pdf"
	cd "$T/my"
	run_script --models models.txt --prompt p.txt --input other.pdf \
		--repetition 1 --output out
	[ "$status" -eq 0 ]
	assert_run_ok "$T/my/out/sonnet/1" sonnet
	[ "$(cat "$(call_dirs)/input-copy")" = OTHER ]
}

@test "models file: whitespace, CR line endings and blank lines are ignored" {
	printf '  haiku  \r\n\n\t\nsonnet\r\n' >"$SCRIPTS/models.txt"
	run_script --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
	assert_run_ok "$T/out/haiku/1" haiku
	assert_run_ok "$T/out/sonnet/1" sonnet
}

@test "the footer starts on a new line when the log has no trailing newline" {
	mock_set mode ok_nonl
	run_script --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
	assert_run_ok "$T/out/haiku/1" haiku
}

@test "session.json holds claude's JSON output" {
	run_script --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
	[ "$(jq -r .type "$T/out/haiku/1/session.json")" = result ]
}

# --- prompt substitution and working directory --------------------------------

@test "placeholders are replaced by absolute paths inside the run's workdir" {
	run_script --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
	local c cwd in out
	c=$(call_dirs)
	cwd=$(cat "$c/cwd")
	in=$(sed -n 's/^INPUT=//p' "$c/prompt")
	out=$(sed -n 's/^OUTPUT=//p' "$c/prompt")
	[[ $cwd == "$TMPDIR"/* ]]
	[ "$in" = "$cwd/document.pdf" ]
	[ "$out" = "$cwd/log.txt" ]
	grep -qx 'Read the document.' "$c/prompt"
	run ! grep -qF '$$$' "$c/prompt"
	run ! grep -qF '%%%' "$c/prompt"
}

@test "the workdir holds only a copy of the input file" {
	echo "developer instructions" >"$SCRIPTS/CLAUDE.md"
	run_script --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
	local c
	c=$(call_dirs)
	[ "$(cat "$c/workdir-listing")" = document.pdf ]
	cmp "$c/input-copy" "$PROJ/Data/document.pdf"
}

@test "--input file keeps its name in the workdir" {
	printf 'X\n' >"$T/paper.pdf"
	run_script --input "$T/paper.pdf" --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
	local c
	c=$(call_dirs)
	[ "$(cat "$c/workdir-listing")" = paper.pdf ]
	[ "$(sed -n 's/^INPUT=//p' "$c/prompt")" = "$(cat "$c/cwd")/paper.pdf" ]
}

@test "paths with spaces and & work" {
	mkdir -p "$T/my dir & more"
	printf 'S\n' >"$T/my dir & more/in put.pdf"
	run_script --input "$T/my dir & more/in put.pdf" --repetition 1 \
		--output "$T/my dir & more/out"
	[ "$status" -eq 0 ]
	assert_run_ok "$T/my dir & more/out/haiku/1" haiku
	[ "$(cat "$(call_dirs)/input-copy")" = S ]
}

# --- isolation -------------------------------------------------------------------

@test "claude gets a clean environment with its own HOME and config dir" {
	export SOME_SECRET=leak ANTHROPIC_API_KEY=sk-test
	run_script --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
	local env
	env=$(call_dirs)/env
	run ! grep -q '^SOME_SECRET=' "$env"
	run ! grep -q '^ANTHROPIC_API_KEY=' "$env"
	grep -qx 'CLAUDE_CODE_OAUTH_TOKEN=test-token' "$env"
	local home cfg
	home=$(sed -n 's/^HOME=//p' "$env")
	cfg=$(sed -n 's/^CLAUDE_CONFIG_DIR=//p' "$env")
	[[ $home == "$TMPDIR"/* ]]
	[[ $cfg == "$TMPDIR"/* ]]
}

@test "every run gets its own workdir, HOME and config dir" {
	run_script --repetition 3 --output "$T/out"
	[ "$status" -eq 0 ]
	[ "$(cat "$REC"/call.*/cwd | sort -u | wc -l)" -eq 3 ]
	[ "$(sed -n 's/^HOME=//p' "$REC"/call.*/env | sort -u | wc -l)" -eq 3 ]
	[ "$(sed -n 's/^CLAUDE_CONFIG_DIR=//p' "$REC"/call.*/env | sort -u | wc -l)" -eq 3 ]
}

@test "claude is called with the isolation and permission flags" {
	printf 'claude-sonnet-5-5\n' >"$SCRIPTS/models.txt"
	run_script --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
	local c
	c=$(call_dirs)
	grep -qx -- '-p' "$c/args"
	[ "$(arg_value "$c" --model)" = claude-sonnet-5-5 ]
	[ "$(arg_value "$c" --output-format)" = json ]
	[ "$(arg_value "$c" --permission-mode)" = acceptEdits ]
	[ "$(arg_value "$c" --permission-prompts)" = none ]
	[ "$(arg_value "$c" --tools | tr ',' '\n' | sort | paste -sd,)" = \
		"Bash,Edit,Glob,Grep,Read,Write" ]
	for flag in --no-session-persistence --restricted --strict-mcp-config \
		--disable-slash-commands; do
		grep -qx -- "$flag" "$c/args"
	done
	run ! grep -qx -- '--dangerously-skip-permissions' "$c/args"
	run ! grep -qx -- '--max-budget-usd' "$c/args"
}

@test "settings enable the sandbox and deny reading the output directory" {
	run_script --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
	local s
	s=$(call_dirs)/settings.json
	[ "$(jq '.sandbox.enabled' "$s")" = true ]
	[ "$(jq '.sandbox.autoAllowBashIfSandboxed' "$s")" = true ]
	[ "$(jq '.sandbox.allowUnsandboxedCommands' "$s")" = false ]
	[ "$(jq '.sandbox.failIfUnavailable' "$s")" = true ]
	jq -e --arg p "Read(/$T/out/**)" '.permissions.deny | index($p)' "$s"
}

# --- limits ----------------------------------------------------------------------

@test "--max-token is passed as --max-budget-usd at the cache-read price" {
	printf 'claude-sonnet-5-5\n' >"$SCRIPTS/models.txt"
	run_script --repetition 1 --max-token 2000000 --output "$T/out"
	[ "$status" -eq 0 ]
	local v
	v=$(arg_value "$(call_dirs)" --max-budget-usd)
	# 2,000,000 tokens x $0.10 / MTok = $0.20
	awk -v v="$v" 'BEGIN { exit !(v + 0 > 0.19999 && v + 0 < 0.20001) }'
}

@test "--max-token budget uses each model's own price" {
	printf 'haiku\nopus\n' >"$SCRIPTS/models.txt"
	run_script --repetition 1 --max-token 1000000 --output "$T/out"
	[ "$status" -eq 0 ]
	local h o
	h=$(arg_value "$(calls_for_model haiku)" --max-budget-usd)
	o=$(arg_value "$(calls_for_model opus)" --max-budget-usd)
	# haiku (Haiku 5.5): $0.01 / MTok, opus (Opus 5.5): $0.20 / MTok
	awk -v v="$h" 'BEGIN { exit !(v + 0 > 0.00999 && v + 0 < 0.01001) }'
	awk -v v="$o" 'BEGIN { exit !(v + 0 > 0.19999 && v + 0 < 0.20001) }'
}

@test "--time-limit stops a run that takes too long" {
	mock_set mode hang
	local start=$SECONDS
	run_script --repetition 1 --time-limit 0.03 --output "$T/out"
	[ "$status" -eq 1 ]
	((SECONDS - start < 20))
	local pid
	pid=$(cat "$(call_dirs)/pid")
	wait_until bash -c "! kill -0 $pid 2>/dev/null"
}

@test "a run within --time-limit succeeds" {
	run_script --repetition 1 --time-limit 0.5 --output "$T/out"
	[ "$status" -eq 0 ]
	assert_run_ok "$T/out/haiku/1" haiku
}

# --- failures ---------------------------------------------------------------------

@test "missing log.txt is an error and stops further runs" {
	printf 'haiku\nsonnet\n' >"$SCRIPTS/models.txt"
	mock_set mode nolog
	run_script --repetition 2 --output "$T/out"
	[ "$status" -eq 1 ]
	[[ $stderr == *haiku* ]]
	[ "$(call_count)" -eq 1 ]
	[ ! -e "$T/out/haiku/1/log.txt" ]
	[ -f "$T/out/haiku/1/session.json" ]
}

@test "claude exiting non-zero is an error; its stderr is kept" {
	mock_set mode fail
	run_script --repetition 2 --output "$T/out"
	[ "$status" -eq 1 ]
	[ "$(call_count)" -eq 1 ]
	grep -q boom "$T/out/haiku/1/stderr.txt"
}

@test "a result with is_error is an error" {
	mock_set mode is_error
	run_script --repetition 2 --output "$T/out"
	[ "$status" -eq 1 ]
	[ "$(call_count)" -eq 1 ]
}

@test "a stale log.txt from an earlier run does not count as output" {
	mkdir -p "$T/out/haiku/1"
	echo STALE >"$T/out/haiku/1/log.txt"
	mock_set mode nolog
	run_script_tty y --repetition 1 --output "$T/out"
	[ "$status" -eq 1 ]
	[ "$(call_count)" -eq 1 ]
}

@test "an earlier log.txt is replaced, not appended to" {
	mkdir -p "$T/out/haiku/1"
	echo STALE >"$T/out/haiku/1/log.txt"
	run_script_tty y --repetition 1 --output "$T/out"
	[ "$status" -eq 0 ]
	run ! grep -q STALE "$T/out/haiku/1/log.txt"
	assert_run_ok "$T/out/haiku/1" haiku
}

# --- sequential and parallel ---------------------------------------------------

@test "runs are sequential by default" {
	mock_set sleep 0.3
	run_script --repetition 3 --output "$T/out"
	[ "$status" -eq 0 ]
	[ "$(cat "$REC/max_active")" -eq 1 ]
}

@test "--parallel N runs at most N sessions at once" {
	printf 'haiku\nsonnet\n' >"$SCRIPTS/models.txt"
	mock_set sleep 1
	run_script --repetition 3 --parallel 2 --output "$T/out"
	[ "$status" -eq 0 ]
	[ "$(cat "$REC/max_active")" -eq 2 ]
	for m in haiku sonnet; do
		for r in 1 2 3; do
			assert_run_ok "$T/out/$m/$r" "$m"
		done
	done
}

@test "-p is the short form of --parallel" {
	mock_set sleep 1
	run_script --repetition 3 -p 3 --output "$T/out"
	[ "$status" -eq 0 ]
	[ "$(cat "$REC/max_active")" -eq 3 ]
}

@test "parallel: after a failure no new run starts, running ones finish" {
	# Order of runs: sonnet/1, sonnet/2, haiku/1, haiku/2. With -p 3 the
	# first three start together; haiku/1 fails at once, the slow sonnet
	# runs still finish and haiku/2 is never started.
	printf 'sonnet\nhaiku\n' >"$SCRIPTS/models.txt"
	mock_set mode.haiku fail
	mock_set sleep.sonnet 2
	run_script --repetition 2 --parallel 3 --output "$T/out"
	[ "$status" -eq 1 ]
	[ "$(calls_for_model haiku | wc -l)" -eq 1 ]
	assert_run_ok "$T/out/sonnet/1" sonnet
	assert_run_ok "$T/out/sonnet/2" sonnet
}

# --- cleanup ----------------------------------------------------------------------

@test "temporary directories are removed after success" {
	run_script --repetition 2 --output "$T/out"
	[ "$status" -eq 0 ]
	dir_empty "$TMPDIR"
}

@test "temporary directories are removed after a failure" {
	mock_set mode fail
	run_script --repetition 2 --output "$T/out"
	[ "$status" -eq 1 ]
	dir_empty "$TMPDIR"
}

@test "SIGTERM stops claude, cleans up and exits 130" {
	mock_set mode hang
	"$SCRIPTS/run-tests.sh" --repetition 2 --parallel 2 --output "$T/out" \
		</dev/null >"$T/stdout" 2>"$T/stderr" &
	local pid=$! st=0
	wait_until bash -c "[ \"\$(find '$REC' -maxdepth 2 -name pid | wc -l)\" -eq 2 ]"
	kill -TERM "$pid"
	wait "$pid" || st=$?
	[ "$st" -eq 130 ]
	local p
	for p in $(cat "$REC"/call.*/pid); do
		wait_until bash -c "! kill -0 $p 2>/dev/null"
	done
	dir_empty "$TMPDIR"
}
