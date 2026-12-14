#!/usr/bin/env bats
## @file
## @brief Unit tests: build_settings, sum_usage, append_footer.

load helpers

## @brief bats hook: fresh project tree, script sourced.
setup() {
	setup_unit
}

## @brief Regex of the footer date line (ISO 8601 with offset).
DATE_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2}$'

# --- build_settings -------------------------------------------------------------------

@test "build_settings prints valid JSON with the sandbox switched on" {
	build_settings /abs/out >"$T/s.json"
	jq -e . "$T/s.json" >/dev/null
	[ "$(jq '.sandbox.enabled' "$T/s.json")" = true ]
	[ "$(jq '.sandbox.autoAllowBashIfSandboxed' "$T/s.json")" = true ]
	[ "$(jq '.sandbox.failIfUnavailable' "$T/s.json")" = true ]
	[ "$(jq '.sandbox.allowUnsandboxedCommands' "$T/s.json")" = false ]
}

@test "build_settings denies reading the output directory" {
	build_settings /abs/out >"$T/s.json"
	jq -e '.permissions.deny | index("Read(//abs/out/**)")' "$T/s.json"
}

@test "build_settings handles quotes and spaces in the path" {
	build_settings '/a b/"q"/out' >"$T/s.json"
	jq -e '.permissions.deny | index("Read(//a b/\"q\"/out/**)")' "$T/s.json"
}

# --- sum_usage --------------------------------------------------------------------------

@test "sum_usage sums all models in modelUsage" {
	cat >"$T/s.json" <<'EOF'
{"type":"result","usage":{"input_tokens":10,"output_tokens":20,"cache_read_input_tokens":30,"cache_creation_input_tokens":40},
 "modelUsage":{"m1":{"inputTokens":10,"outputTokens":20,"cacheReadInputTokens":30,"cacheCreationInputTokens":40},
               "m2":{"inputTokens":1,"outputTokens":2,"cacheReadInputTokens":3,"cacheCreationInputTokens":4}}}
EOF
	run --separate-stderr sum_usage "$T/s.json"
	[ "$status" -eq 0 ]
	[ "$output" = "110 11 22 44 33" ]
}

@test "sum_usage falls back to usage when modelUsage is missing or empty" {
	local u='"usage":{"input_tokens":5,"output_tokens":6,"cache_read_input_tokens":7,"cache_creation_input_tokens":8}'
	echo "{$u}" >"$T/a.json"
	echo "{$u,\"modelUsage\":{}}" >"$T/b.json"
	for f in a b; do
		run --separate-stderr sum_usage "$T/$f.json"
		[ "$status" -eq 0 ]
		[ "$output" = "26 5 6 8 7" ]
	done
}

@test "sum_usage counts missing fields as 0" {
	echo '{"modelUsage":{"m":{"outputTokens":4}}}' >"$T/a.json"
	run sum_usage "$T/a.json"
	[ "$output" = "4 0 4 0 0" ]
	echo '{"usage":{"input_tokens":3}}' >"$T/b.json"
	run sum_usage "$T/b.json"
	[ "$output" = "3 3 0 0 0" ]
	echo '{"type":"result"}' >"$T/c.json"
	run sum_usage "$T/c.json"
	[ "$output" = "0 0 0 0 0" ]
}

@test "sum_usage fails without output for invalid JSON" {
	printf 'not json {' >"$T/bad.json"
	run --separate-stderr sum_usage "$T/bad.json"
	[ "$status" -eq 1 ]
	[ -z "$output" ]
	: >"$T/empty.json"
	run --separate-stderr sum_usage "$T/empty.json"
	[ "$status" -eq 1 ]
	[ -z "$output" ]
}

# --- append_footer ----------------------------------------------------------------------

@test "append_footer appends model, date, total and breakdown" {
	printf 'ANSWER\nmore\n' >"$T/log.txt"
	append_footer "$T/log.txt" claude-haiku-5-5 "110 11 22 44 33"
	local -a l
	mapfile -t l <"$T/log.txt"
	[ "${#l[@]}" -eq 6 ]
	[ "${l[0]}" = ANSWER ]
	[ "${l[1]}" = more ]
	[ "${l[2]}" = claude-haiku-5-5 ]
	[[ ${l[3]} =~ $DATE_RE ]]
	[ "${l[4]}" = "tokens total: 110" ]
	[ "${l[5]}" = "tokens input: 11; output: 22; cache write: 44; cache read: 33" ]
	[ "$(tail -c1 "$T/log.txt" | od -An -c | tr -d ' ')" = '\n' ]
}

@test "append_footer: the date is the current local time" {
	printf 'x\n' >"$T/log.txt"
	append_footer "$T/log.txt" haiku "0 0 0 0 0"
	local d now
	d=$(sed -n 3p "$T/log.txt")
	now=$(date +%s)
	(($(date -d "$d" +%s) <= now && now - $(date -d "$d" +%s) < 60))
	[ "${d: -6}" = "$(date +%:z)" ]
}

@test "append_footer adds a newline before the footer when missing" {
	printf 'ANSWER' >"$T/log.txt"
	append_footer "$T/log.txt" haiku "3 1 1 1 0"
	local -a l
	mapfile -t l <"$T/log.txt"
	[ "${#l[@]}" -eq 5 ]
	[ "${l[0]}" = ANSWER ]
	[ "${l[1]}" = haiku ]
	[ "${l[3]}" = "tokens total: 3" ]
	[ "${l[4]}" = "tokens input: 1; output: 1; cache write: 1; cache read: 0" ]
}

@test "append_footer on an empty file writes just the 4 lines" {
	: >"$T/log.txt"
	append_footer "$T/log.txt" sonnet "0 0 0 0 0"
	local -a l
	mapfile -t l <"$T/log.txt"
	[ "${#l[@]}" -eq 4 ]
	[ "${l[0]}" = sonnet ]
}
