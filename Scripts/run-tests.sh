#!/usr/bin/env bash
## @file
## @brief Runs a test prompt through Claude Code for several models, each in
## several independent, isolated sessions, and collects one log per session.
##
## For every model in the models file and every repetition 1..N the script:
##   1. creates a fresh temporary HOME, Claude config dir and working dir,
##   2. copies the input file into the working dir,
##   3. replaces `$$$` in the prompt with `<workdir>/log.txt` and `%%%` with
##      `<workdir>/<input file name>` (both absolute),
##   4. runs `claude -p` there with a cleared environment, restricted tools,
##      the Bash sandbox and no access outside the working dir,
##   5. checks that the session wrote log.txt, copies it to
##      `{out}/{model}/{rep}/log.txt` and appends a footer: model, date,
##      total tokens and the token breakdown,
##   6. keeps claude's JSON output (`session.json`) and stderr (`stderr.txt`).
##
## Authentication uses the subscription token in CLAUDE_CODE_OAUTH_TOKEN
## (create it with `claude setup-token`).
##
## The script can be sourced (e.g. by unit tests): `main` only runs when the
## file is executed directly.

## @brief Absolute directory of this script; default paths are relative to it.
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

## @brief Path of the models file (--models). Absolute after parse_args.
MODELS_FILE="$SCRIPT_DIR/models.txt"
## @brief Path of the prompt template (--prompt). Absolute after parse_args.
PROMPT_FILE="$SCRIPT_DIR/prompt.txt"
## @brief Path of the input file copied into each run (--input).
## Absolute after parse_args.
INPUT_FILE="$SCRIPT_DIR/../Data/document.pdf"
## @brief Output directory (--output). Absolute after parse_args.
OUTPUT_DIR="$SCRIPT_DIR/output"
## @brief Number of sessions per model (--repetition).
REPETITIONS=5
## @brief Maximum number of sessions running at once (-p/--parallel).
PARALLEL=1
## @brief Time limit per session in minutes (--time-limit); empty = none.
TIME_LIMIT=""
## @brief Token limit per session (--max-token); empty = none.
MAX_TOKEN=""
## @brief Models to run, in file order. Filled by read_models.
MODELS=()
## @brief Built-in Claude Code tools available to every session.
TOOLS="Bash,Read,Write,Edit,Glob,Grep"

## @brief Prints an error message to stderr and exits with status 1.
## The message is printed as "Error: <message>".
## @param $1 message
die() {
	printf 'Error: %s\n' "$1" >&2
	exit 1
}

## @brief Prints the help text (usage, all options with their defaults,
## placeholders, output layout, authentication) to stdout.
usage() {
	cat <<'EOF'
Usage: run-tests.sh [options]

Runs the test prompt through Claude Code for every listed model, each in
several independent, isolated sessions, and collects one log per session.

Options:
  --models FILE        models to test, one per line   (default: ./models.txt)
  --prompt FILE        prompt template                 (default: ./prompt.txt)
  --input FILE         input file given to the model   (default: ../Data/document.pdf)
  --output DIR         output directory                (default: ./output)
  --repetition N       sessions per model              (default: 5)
  -p, --parallel N     sessions running at once        (default: 1 = sequential)
  --time-limit MIN     time limit per session in minutes, e.g. 10 or 0.5
                                                       (default: none)
  --max-token N        token limit per session, enforced through
                       --max-budget-usd at the model's cache-read price
                       (conservative: usually stops well before N tokens)
                                                       (default: none)
  -h, --help           show this help

Default paths are relative to the script's directory; paths given as
options are relative to the current directory. Options also accept the
form --option=value.

Prompt placeholders (each must occur exactly once):
  $$$   replaced by the absolute path of the log file the model must write
  %%%   replaced by the absolute path of the session's copy of --input

Output:
  {out}/{model}/{repetition}/log.txt       the model's log plus 4 lines:
                                           model, date, total tokens,
                                           token breakdown
  {out}/{model}/{repetition}/session.json  claude's JSON result
  {out}/{model}/{repetition}/stderr.txt    claude's error output

Every session runs in a fresh temporary HOME, Claude config dir and working
directory (no user settings, hooks, plugins, MCP servers, CLAUDE.md or
memory), with the tools Bash, Read, Write, Edit, Glob and Grep only, Bash
inside the sandbox, and file access limited to the working directory.

Authentication: export a subscription token created by `claude setup-token`
  export CLAUDE_CODE_OAUTH_TOKEN=...
Requires: claude, jq, bwrap, socat (and timeout for --time-limit).

Exit status: 0 all sessions succeeded, 1 error, 130 interrupted.
EOF
}

## @brief Stores the absolute form of a path in a variable.
## Absolute paths are kept as they are; relative paths are prefixed with
## the current directory.
## @param $1 name of the variable to set
## @param $2 path
set_abs_path() {
	if [[ $2 == /* ]]; then
		printf -v "$1" '%s' "$2"
	else
		printf -v "$1" '%s' "$PWD/$2"
	fi
}

## @brief Parses the command line into the configuration globals.
##
## Options: --models F, --prompt F, --input F, --output D, --repetition N,
## -p/--parallel N, --time-limit MIN, --max-token N, -h/--help. Every option
## with a value also accepts the form --option=value.
## Relative paths given as option values are made absolute relative to the
## current directory. Numeric values are checked with require_positive_int /
## require_positive_number. Files are not checked here.
## -h/--help prints usage and exits 0. An unknown option, a positional
## argument or a missing value calls die (naming the offending argument).
## @param $@ command-line arguments
parse_args() {
	local opt val
	while (($# > 0)); do
		opt=$1
		shift
		case $opt in
		-h | --help)
			usage
			exit 0
			;;
		--models | --prompt | --input | --output | --repetition | -p | --parallel | \
			--time-limit | --max-token)
			(($# > 0)) || die "option $opt requires a value (see --help)"
			val=$1
			shift
			;;
		--models=* | --prompt=* | --input=* | --output=* | --repetition=* | \
			--parallel=* | --time-limit=* | --max-token=*)
			val=${opt#*=}
			opt=${opt%%=*}
			;;
		-*) die "unknown option '$opt' (see --help)" ;;
		*) die "unexpected argument '$opt' (see --help)" ;;
		esac

		case $opt in
		--models) set_abs_path MODELS_FILE "$val" ;;
		--prompt) set_abs_path PROMPT_FILE "$val" ;;
		--input) set_abs_path INPUT_FILE "$val" ;;
		--output) set_abs_path OUTPUT_DIR "$val" ;;
		--repetition)
			require_positive_int "$opt" "$val"
			REPETITIONS=$val
			;;
		-p | --parallel)
			require_positive_int "$opt" "$val"
			PARALLEL=$val
			;;
		--time-limit)
			require_positive_number "$opt" "$val"
			TIME_LIMIT=$val
			;;
		--max-token)
			require_positive_int "$opt" "$val"
			MAX_TOKEN=$val
			;;
		esac
	done
}

## @brief Checks that a value is a positive integer (digits only, no sign,
## no leading zero, at least 1).
## Calls die with a message naming the option and the value otherwise.
## @param $1 option name used in the message (e.g. --repetition)
## @param $2 value to check
require_positive_int() {
	[[ $2 =~ ^[1-9][0-9]*$ ]] || die "$1 must be a positive integer, got '$2'"
}

## @brief Checks that a value is a positive decimal number (digits with an
## optional fractional part, e.g. 5 or 0.5; no sign, no exponent; > 0).
## Calls die with a message naming the option and the value otherwise.
## @param $1 option name used in the message (e.g. --time-limit)
## @param $2 value to check
require_positive_number() {
	# a decimal number is > 0 exactly when it contains a non-zero digit
	[[ $2 =~ ^[0-9]+(\.[0-9]+)?$ && $2 =~ [1-9] ]] ||
		die "$1 must be a positive number, got '$2'"
}

## @brief Checks that a path is an existing, readable regular file.
## Calls die with a message naming the option and the path otherwise.
## @param $1 option name used in the message (e.g. --prompt)
## @param $2 path to check
require_readable_file() {
	[[ -f $2 && -r $2 ]] || die "$1: file '$2' does not exist or is not readable"
}

## @brief Reads the models file into MODELS.
##
## Each line holds one model. A trailing CR and surrounding whitespace are
## removed; empty lines are skipped. Calls die (naming the model or file) if
## a model is unknown (see model_min_rate), appears twice, or if the file
## contains no model at all.
## @param $1 path of the models file
read_models() {
	local line
	local -A seen=()
	MODELS=()
	while IFS= read -r line || [[ -n $line ]]; do
		# trim surrounding whitespace ([[:space:]] includes the CR)
		line=${line#"${line%%[![:space:]]*}"}
		line=${line%"${line##*[![:space:]]}"}
		[[ -z $line ]] && continue
		model_min_rate "$line" >/dev/null || die "unknown model '$line' in $1"
		[[ -z ${seen[$line]:-} ]] || die "model '$line' is listed twice in $1"
		seen[$line]=1
		MODELS+=("$line")
	done <"$1"
	((${#MODELS[@]} > 0)) || die "no model found in $1"
}

## @brief Prints the price of a model's cheapest token type, the cache read,
## in USD per million tokens (from the Claude pricing page, 2026-12-14).
##
## Known models: the aliases fable, opus, sonnet, haiku (priced as Fable 5.2,
## Opus 5.5, Sonnet 5.5, Haiku 5.5) and the IDs claude-fable-5-2,
## claude-fable-5-1, claude-fable-5, claude-opus-5-5, claude-opus-5,
## claude-opus-4-8, claude-opus-4-7, claude-opus-4-6, claude-opus-4-5,
## claude-sonnet-5-5, claude-sonnet-5, claude-sonnet-4-6, claude-haiku-5-5,
## claude-haiku-4-5. This list is also the list of accepted models.
## @param $1 model name
## @return 0 and the price on stdout for a known model; 1 and no output
##         for an unknown one
model_min_rate() {
	case $1 in
	fable | claude-fable-5-2) echo 0.20 ;;
	claude-fable-5-1) echo 0.25 ;;
	claude-fable-5) echo 1.00 ;;
	opus | claude-opus-5-5) echo 0.20 ;;
	claude-opus-5 | claude-opus-4-8 | claude-opus-4-7 | claude-opus-4-6 | \
		claude-opus-4-5) echo 0.50 ;;
	sonnet | claude-sonnet-5-5) echo 0.10 ;;
	claude-sonnet-5) echo 0.20 ;;
	claude-sonnet-4-6) echo 0.30 ;;
	haiku | claude-haiku-5-5) echo 0.01 ;;
	claude-haiku-4-5) echo 0.10 ;;
	*) return 1 ;;
	esac
}

## @brief Converts a token limit into the USD budget for --max-budget-usd.
##
## budget = tokens x model_min_rate(model) / 1,000,000, printed as a decimal
## number with 6 decimal places. Every token of the model costs at least
## its cache-read price, so a session stopped at this budget used at most
## `tokens` tokens of that model (it usually stops much earlier). Tokens of a
## cheaper model that Claude Code uses in the background are not covered by
## this bound.
## @param $1 token limit (positive integer)
## @param $2 model name (known model)
tokens_to_budget() {
	local rate
	rate=$(model_min_rate "$2") || return 1
	LC_ALL=C awk -v t="$1" -v r="$rate" 'BEGIN { printf "%.6f\n", t * r / 1000000 }'
}

## @brief Prints how many times a literal string occurs in a file, counting
## non-overlapping occurrences from left to right (so `$$$$$$` holds `$$$`
## twice and `$$$$` once).
## @param $1 path of the file
## @param $2 literal string to count
count_occurrences() {
	local rest n=0
	rest=$(<"$1")
	while [[ -n $2 && $rest == *"$2"* ]]; do
		# drop everything up to and including the leftmost occurrence
		rest=${rest#*"$2"}
		n=$((n + 1))
	done
	echo "$n"
}

## @brief Checks that the prompt template contains `$$$` exactly once and
## `%%%` exactly once. Calls die naming the placeholder otherwise.
## @param $1 path of the prompt template
validate_prompt() {
	local placeholder n
	for placeholder in '$$$' '%%%'; do
		n=$(count_occurrences "$1" "$placeholder")
		((n == 1)) ||
			die "prompt $1 must contain $placeholder exactly once (found $n)"
	done
}

## @brief Checks the tools and authentication the runs need.
##
## Calls die (naming what is missing) unless claude, jq, bwrap and socat are
## on PATH, timeout is on PATH when TIME_LIMIT is set, and
## CLAUDE_CODE_OAUTH_TOKEN is set and not empty.
check_dependencies() {
	local cmd
	for cmd in claude jq bwrap socat; do
		command -v "$cmd" >/dev/null || die "required command '$cmd' not found on PATH"
	done
	if [[ -n $TIME_LIMIT ]] && ! command -v timeout >/dev/null; then
		die "required command 'timeout' not found on PATH (needed by --time-limit)"
	fi
	[[ -n ${CLAUDE_CODE_OAUTH_TOKEN:-} ]] ||
		die "CLAUDE_CODE_OAUTH_TOKEN is not set; create a token with 'claude setup-token' and export it"
}

## @brief Asks before reusing an existing output directory.
##
## Returns at once if the path does not exist. Calls die if it exists but is
## not a directory. For an existing directory it prints a warning (files may
## be overwritten) to stderr; if stdin is not a terminal it calls die,
## otherwise it asks "Continue? [y/N]" and returns on y/yes (any case),
## and calls die ("aborted") on any other answer.
## @param $1 output directory path
confirm_output_dir() {
	[[ -e $1 ]] || return 0
	[[ -d $1 ]] || die "output path '$1' exists and is not a directory"
	echo "Warning: output directory '$1' already exists; files in it may be overwritten." >&2
	[[ -t 0 ]] ||
		die "cannot ask for confirmation without a terminal; remove '$1' or choose another --output"
	local answer=""
	read -r -p "Continue? [y/N] " answer || answer=""
	case ${answer,,} in
	y | yes) return 0 ;;
	esac
	die "aborted"
}

## @brief Prints the prompt template with the placeholders replaced.
##
## `$$$` becomes the log path and `%%%` the input path, taken literally
## (characters such as &, \ or * have no special meaning). Everything else is
## printed unchanged, including a trailing newline if the file has one.
## @param $1 path of the prompt template
## @param $2 log path to put in place of `$$$`
## @param $3 input path to put in place of `%%%`
render_prompt() {
	local text="" before after
	# read -d '' keeps trailing newlines (it returns 1 at end of file)
	IFS= read -r -d '' text <"$1" || true
	if [[ $text != *'$$$'* ]]; then
		printf '%s' "${text//'%%%'/"$3"}"
		return
	fi
	# split at $$$ first, so a log path containing %%% stays untouched
	before=${text%%'$$$'*}
	after=${text#*'$$$'}
	before=${before//'%%%'/"$3"}
	after=${after//'%%%'/"$3"}
	printf '%s' "$before$2$after"
}

## @brief Prints the Claude Code settings JSON used by every session.
##
## sandbox: enabled, autoAllowBashIfSandboxed, failIfUnavailable = true,
## allowUnsandboxedCommands = false. permissions.deny contains
## "Read(/<out_dir>/**)" (`//` marks an absolute path in Claude Code rules),
## so no session can read the results of other sessions.
## @param $1 absolute output directory
build_settings() {
	jq -n --arg rule "Read(/$1/**)" '{
		sandbox: {
			enabled: true,
			autoAllowBashIfSandboxed: true,
			allowUnsandboxedCommands: false,
			failIfUnavailable: true
		},
		permissions: { deny: [$rule] }
	}'
}

## @brief Prints the token usage of a session as
## "<total> <input> <output> <cache write> <cache read>".
##
## Sums inputTokens, outputTokens, cacheCreationInputTokens and
## cacheReadInputTokens over all models in .modelUsage of claude's JSON
## result. If .modelUsage is missing or empty, .usage (input_tokens,
## output_tokens, cache_creation_input_tokens, cache_read_input_tokens) is
## used instead. Missing fields count as 0. total is the sum of the four.
## @param $1 path of the session JSON file
## @return 0 on success; 1 and no output if the file is not valid JSON
sum_usage() {
	local line
	line=$(jq -r '
		def n: . // 0;
		(if ((.modelUsage // {}) | length) > 0
		 then [.modelUsage[] | [(.inputTokens | n), (.outputTokens | n),
		       (.cacheCreationInputTokens | n), (.cacheReadInputTokens | n)]]
		 else [(.usage // {}) | [(.input_tokens | n), (.output_tokens | n),
		       (.cache_creation_input_tokens | n), (.cache_read_input_tokens | n)]]
		 end)
		| transpose | map(add) as [$i, $o, $w, $r]
		| "\($i + $o + $w + $r) \($i) \($o) \($w) \($r)"' "$1" 2>/dev/null) || return 1
	[[ -n $line ]] || return 1
	echo "$line"
}

## @brief Appends the 4 footer lines to a log file.
##
## If the file is not empty and does not end with a newline, a newline is
## added first. Then: the model name; the current date as ISO 8601 with
## seconds and UTC offset (e.g. 2026-12-14T18:05:00+01:00);
## "tokens total: <total>"; and
## "tokens input: <i>; output: <o>; cache write: <w>; cache read: <r>".
## @param $1 path of the log file
## @param $2 model name
## @param $3 usage as printed by sum_usage
append_footer() {
	local total input output write read
	read -r total input output write read <<<"$3"
	{
		# $(tail -c1) is empty when the last byte is a newline
		if [[ -s $1 && -n $(tail -c1 "$1") ]]; then
			echo
		fi
		printf '%s\n' "$2" \
			"$(date +%Y-%m-%dT%H:%M:%S%:z)" \
			"tokens total: $total" \
			"tokens input: $input; output: $output; cache write: $write; cache read: $read"
	} >>"$1"
}

## @brief Runs one isolated Claude Code session and stores its results.
##
## Prepares {OUTPUT_DIR}/{model}/{rep}/ (removing an old log.txt,
## session.json and stderr.txt), creates a private temporary root (in
## TMPDIR) with its own HOME, CLAUDE_CONFIG_DIR and working dir, copies
## INPUT_FILE into the working dir and runs, in that dir, with an environment
## holding only HOME, PATH, LANG, CLAUDE_CONFIG_DIR, CLAUDE_CODE_OAUTH_TOKEN
## and DISABLE_AUTOUPDATER:
##   claude -p --model <model> --output-format json --no-session-persistence
##     --restricted --tools TOOLS --strict-mcp-config --disable-slash-commands
##     --permission-mode acceptEdits --permission-prompts none
##     --settings <build_settings> [--max-budget-usd <tokens_to_budget>]
## with the rendered prompt on stdin, under `timeout` if TIME_LIMIT is set.
## claude's stdout goes to session.json and its stderr to stderr.txt.
##
## The run fails if claude exits non-zero (including by timeout), the JSON
## reports is_error, or log.txt was not written. On success log.txt is
## copied to the result dir and append_footer is applied to it.
## The temporary root is always removed. SIGTERM/SIGINT stop claude first.
## @param $1 model name
## @param $2 repetition number
## @return 0 on success; 1 on failure, with a message on stderr
run_one() {
	local model=$1 rep=$2
	local result_dir="$OUTPUT_DIR/$model/$rep"
	local root work input_name settings rc=0 error="" usage=""
	local cpid=""

	if ! mkdir -p "$result_dir"; then
		echo "Error: [$model/$rep] cannot create $result_dir" >&2
		return 1
	fi
	rm -f "$result_dir/log.txt" "$result_dir/session.json" "$result_dir/stderr.txt"

	if ! root=$(mktemp -d "${TMPDIR:-/tmp}/run-tests.XXXXXX"); then
		echo "Error: [$model/$rep] cannot create a temporary directory" >&2
		return 1
	fi
	work=$root/work
	input_name=$(basename "$INPUT_FILE")
	mkdir -p "$work" "$root/home/.claude"
	cp "$INPUT_FILE" "$work/$input_name"
	render_prompt "$PROMPT_FILE" "$work/log.txt" "$work/$input_name" >"$root/prompt.txt"
	settings=$(build_settings "$OUTPUT_DIR")

	local -a env_vars=(
		"HOME=$root/home"
		"PATH=$PATH"
		"CLAUDE_CONFIG_DIR=$root/home/.claude"
		"CLAUDE_CODE_OAUTH_TOKEN=$CLAUDE_CODE_OAUTH_TOKEN"
		"DISABLE_AUTOUPDATER=1"
	)
	[[ -n ${LANG:-} ]] && env_vars+=("LANG=$LANG")

	local -a cmd=(
		claude -p --model "$model"
		--output-format json --no-session-persistence
		--restricted --tools "$TOOLS"
		--strict-mcp-config --disable-slash-commands
		--permission-mode acceptEdits --permission-prompts none
		--settings "$settings"
	)
	[[ -n $MAX_TOKEN ]] && cmd+=(--max-budget-usd "$(tokens_to_budget "$MAX_TOKEN" "$model")")
	[[ -n $TIME_LIMIT ]] && cmd=(timeout --kill-after=10 "${TIME_LIMIT}m" "${cmd[@]}")

	# On SIGTERM/SIGINT: stop claude, clean up, report the interruption.
	trap 'if [[ -n $cpid ]]; then kill -TERM "$cpid" 2>/dev/null; wait "$cpid" 2>/dev/null; fi
		rm -rf "$root"; exit 130' TERM INT

	# claude runs in the background so that the trap above can fire while
	# waiting; the subshell becomes env -> timeout -> claude via exec.
	(cd "$work" && exec env -i "${env_vars[@]}" "${cmd[@]}") \
		<"$root/prompt.txt" >"$result_dir/session.json" 2>"$result_dir/stderr.txt" &
	cpid=$!
	wait "$cpid" || rc=$?
	cpid=""

	if ((rc == 124)) && [[ -n $TIME_LIMIT ]]; then
		error="time limit of $TIME_LIMIT min exceeded"
	elif ((rc != 0)); then
		error="claude exited with status $rc (see $result_dir/stderr.txt)"
	elif jq -e '.is_error == true' "$result_dir/session.json" >/dev/null 2>&1; then
		error="session reported an error: $(jq -r '.subtype // "unknown"' "$result_dir/session.json")"
	elif [[ ! -f $work/log.txt ]]; then
		error="the session did not write log.txt"
	elif ! usage=$(sum_usage "$result_dir/session.json"); then
		error="cannot read token usage from $result_dir/session.json"
	else
		cp "$work/log.txt" "$result_dir/log.txt"
		append_footer "$result_dir/log.txt" "$model" "$usage"
	fi

	rm -rf "$root"
	trap - TERM INT
	if [[ -n $error ]]; then
		echo "Error: [$model/$rep] $error" >&2
		return 1
	fi
	return 0
}

## @brief Runs all sessions: for each model in MODELS (in order), the
## repetitions 1..REPETITIONS, with at most PARALLEL sessions at once.
##
## Prints progress to stderr. After the first failed session no new session
## is started; sessions already running are allowed to finish.
## @return 0 if all sessions succeeded, 1 otherwise
run_all() {
	local -a queue=()
	local model rep
	for model in "${MODELS[@]}"; do
		for ((rep = 1; rep <= REPETITIONS; rep++)); do
			queue+=("$model/$rep")
		done
	done

	local -A labels=()
	local next=0 running=0 failed=0 done_count=0 pid st label
	local total=${#queue[@]}
	while true; do
		while ((failed == 0 && running < PARALLEL && next < total)); do
			label=${queue[next]}
			next=$((next + 1))
			echo "[$label] started" >&2
			# every session runs in its own background subshell, so its
			# traps and variables never touch this shell
			run_one "${label%/*}" "${label##*/}" &
			labels[$!]=$label
			running=$((running + 1))
		done
		((running > 0)) || break

		pid=""
		st=0
		wait -n -p pid || st=$?
		[[ -n $pid && -n ${labels[$pid]:-} ]] || continue
		label=${labels[$pid]}
		unset "labels[$pid]"
		running=$((running - 1))
		if ((st == 0)); then
			done_count=$((done_count + 1))
			echo "[$label] done ($done_count/$total)" >&2
		else
			failed=1
			echo "[$label] FAILED" >&2
			((running == 0)) || echo "Waiting for $running running session(s) to finish..." >&2
		fi
	done

	((failed == 0))
}

## @brief SIGINT/SIGTERM handler of the main shell: stops all running
## sessions (each one stops its claude and removes its temporary root),
## waits for them and exits with status 130.
on_interrupt() {
	trap '' INT TERM
	echo "Interrupted; stopping running sessions..." >&2
	local pids
	pids=$(jobs -p)
	# shellcheck disable=SC2086
	[[ -z $pids ]] || kill -TERM $pids 2>/dev/null
	wait
	exit 130
}

## @brief Entry point: parse_args, validation (files, models, prompt,
## dependencies, output directory; the first problem ends the script),
## then run_all.
##
## Exit status: 0 when all sessions succeeded, 1 on a validation error,
## a declined confirmation or a failed session, 130 when interrupted by
## SIGINT or SIGTERM (running sessions are stopped and cleaned up).
## @param $@ command-line arguments
main() {
	set -o pipefail
	parse_args "$@"
	require_readable_file --models "$MODELS_FILE"
	require_readable_file --prompt "$PROMPT_FILE"
	require_readable_file --input "$INPUT_FILE"
	read_models "$MODELS_FILE"
	validate_prompt "$PROMPT_FILE"
	check_dependencies
	confirm_output_dir "$OUTPUT_DIR"
	mkdir -p "$OUTPUT_DIR" || die "cannot create output directory '$OUTPUT_DIR'"

	trap on_interrupt INT TERM
	echo "Running ${#MODELS[@]} model(s) x $REPETITIONS repetition(s)," \
		"at most $PARALLEL at once; output: $OUTPUT_DIR" >&2
	if run_all; then
		echo "All sessions succeeded." >&2
		return 0
	fi
	echo "Error: stopped after a failed session (see messages above)." >&2
	return 1
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
	main "$@"
fi
