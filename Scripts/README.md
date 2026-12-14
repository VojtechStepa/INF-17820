# run-tests.sh: test prompt runner for Claude Code

`run-tests.sh` runs the test prompt through Claude Code (in the terminal)
for several models, each in several independent sessions, and collects one
log per session. Every session is isolated from your own Claude Code setup
and from all other sessions.

## Requirements

- `claude` (Claude Code) logged in with a **subscription** token
- `jq`, `bwrap` (bubblewrap) and `socat`, needed by the Bash sandbox
- `timeout` (coreutils), only for `--time-limit`
- any programs the model may want to use on the input, e.g. `pdftotext`
  (see [Limits on the tested model](#limits-on-the-tested-model))

Create the token once and export it before running the script:

```sh
claude setup-token
export CLAUDE_CODE_OAUTH_TOKEN=...
```

`ANTHROPIC_API_KEY` is never passed to the sessions, so they always use the
subscription.

## Usage

```sh
./run-tests.sh [options]
```

| Option | Meaning | Default |
|---|---|---|
| `--models FILE` | models to test, one per line | `./models.txt` |
| `--prompt FILE` | prompt template | `./prompt.txt` |
| `--input FILE` | input file given to the model | `../Data/document.pdf` |
| `--output DIR` | output directory | `./output` (ignored by git) |
| `--repetition N` | sessions per model | `5` |
| `-p`, `--parallel N` | sessions running at once | `1` (sequential) |
| `--time-limit MIN` | time limit per session in minutes, decimals allowed | none |
| `--max-token N` | token limit per session (see [Token limit](#token-limit)) | none |
| `-h`, `--help` | show help | |

Default paths are relative to the script's directory. Paths given as
options are relative to the current directory. Every option also accepts
the form `--option=value`.

Example: three models, 5 sessions each, 2 at a time, 10 minutes each:

```sh
printf 'haiku\nsonnet\nopus\n' > models.txt
./run-tests.sh --parallel 2 --time-limit 10 --output results
```

### Models

One model per line. Surrounding whitespace, Windows line endings and empty
lines are ignored; a duplicate or unknown model is an error. Accepted are
the aliases `fable`, `opus`, `sonnet`, `haiku` and the IDs
`claude-fable-5-2`, `claude-fable-5-1`, `claude-fable-5`, `claude-opus-5-5`,
`claude-opus-5`, `claude-opus-4-8`, `claude-opus-4-7`, `claude-opus-4-6`,
`claude-opus-4-5`, `claude-sonnet-5-5`, `claude-sonnet-5`,
`claude-sonnet-4-6`, `claude-haiku-5-5` and `claude-haiku-4-5`. The list
and the prices behind `--max-token` are hard-coded in `model_min_rate`
(pricing page as of 2026-12-14) and must be updated when models change.

### Prompt placeholders

The prompt must contain each placeholder **exactly once**:

| Placeholder | Replaced by |
|---|---|
| `$$$` | absolute path of the log file the model has to write (`<workdir>/log.txt`) |
| `%%%` | absolute path of the session's own copy of `--input` (same file name) |

### Validation

Before any session starts, the script checks the options, the files, the
models, the placeholders, the required programs and the token. The first
problem ends the script with an error. If the output directory already
exists, the script warns and asks `Continue? [y/N]`. Without a terminal
(e.g. in a pipe or cron) it aborts instead of asking.

## Output

```
{out}/{model}/{repetition}/log.txt        the log written by the model + footer
{out}/{model}/{repetition}/session.json   claude's JSON result
{out}/{model}/{repetition}/stderr.txt     claude's error output
```

The script copies the log written by the model and appends 4 lines: model
(as written in the models file), date, total tokens and their breakdown.
Example from a real run:

```
So the first impression was quite good, only the number of key concepts feel overwhelming.
Extracted the text layer of document.pdf with pdftotext, ...
document.pdf is the intended file and is readable; ...
haiku
2026-12-14T18:31:54+01:00
tokens total: 44045
tokens input: 6; output: 1359; cache write: 10281; cache read: 32399
```

The token counts are summed over **all** models the session used (Claude
Code sometimes uses a smaller model in the background). Cache reads are
usually the largest part. They are cheap, but they count fully in the
total.

Old `log.txt`, `session.json` and `stderr.txt` of the same model and
repetition are deleted before the session starts, so an old log never
counts as a result.

## Failures and exit status

A session fails if `claude` exits with an error, runs out of time or
budget, reports `is_error`, or does not write `log.txt`. After the first
failure no new session is started. Sessions already running (in parallel
mode) are allowed to finish. The error message names the model and the
repetition. `session.json` and `stderr.txt` are kept for diagnosis.

| Exit status | Meaning |
|---|---|
| 0 | all sessions succeeded |
| 1 | validation error, declined confirmation or failed session |
| 130 | interrupted (Ctrl+C or SIGTERM); running sessions are stopped and cleaned up |

## Isolation

Each session gets:

- **its own temporary HOME, Claude config dir and working directory**
  (removed afterwards). No user or project settings, hooks, plugins, MCP
  servers, skills, CLAUDE.md, auto-memory or earlier sessions can affect
  it.
- **a cleared environment.** Only `HOME`, `PATH`, `LANG`,
  `CLAUDE_CONFIG_DIR`, `CLAUDE_CODE_OAUTH_TOKEN` and
  `DISABLE_AUTOUPDATER=1` are passed.
- **only a copy of the input file** in its working directory, so sessions
  cannot see each other's results. Reading the output directory is
  additionally denied.
- **a fresh conversation** (`claude -p --no-session-persistence`).

The flags used are `--restricted`, `--tools Bash,Read,Write,Edit,Glob,Grep`,
`--strict-mcp-config`, `--disable-slash-commands`,
`--permission-mode acceptEdits` and `--permission-prompts none`, plus a
`--settings` JSON that enables the Bash sandbox (`failIfUnavailable`, no
unsandboxed commands). `--dangerously-skip-permissions` is **not** used.

Not covered: managed (organization-wide) Claude Code settings always
apply. In parallel mode, sandboxed Bash can still *read* (not write) the
temporary working directory of another session running at the same time.
That would require the model to search other directories on purpose.

## Limits on the tested model

The isolation and safety setup **restricts how the model can tackle the
task**. Results from this script describe the model's behaviour in this
setup, not in an ordinary Claude Code session:

- **Fixed tool set**: Bash, Read, Write, Edit, Glob and Grep only. No web
  search or web fetch, no subagents, no MCP servers, no skills.
- **Bash runs in a sandbox**: no network access and no writes outside the
  working directory. The model cannot install anything (e.g.
  `pip install pypdf`). It can only use programs already installed on
  the machine. Results can therefore depend on the host: with `pdftotext`
  installed the model will likely use it; without it, it has to find
  another way or fail.
- **File tools are confined to the working directory**, which holds only
  the input copy.
- **Nobody answers permission prompts**: any action that would need
  approval is denied automatically, and the model has to work around it.
- **No CLAUDE.md or memory**: the model gets only the prompt.

Compare only results obtained with the same setup and the same installed
programs.

## Limits on time and tokens

### Time limit

`--time-limit MIN` stops a session after `MIN` minutes (`timeout`, SIGTERM
and then SIGKILL 10 s later). Such a session counts as failed.

### Token limit

Claude Code has no token limit, only a cost limit (`--max-budget-usd`).
`--max-token N` is converted to a budget of N × the model's **cheapest**
token price (the cache-read price). Every token costs at least that much,
so a session never uses more than N tokens of the tested model. However,
it usually stops **much earlier**, because input, output and cache-write
tokens cost more.

Example: the haiku session above used 44,045 tokens for $0.00306. That
matches about 306,000 tokens at the cache-read price ($0.01 / MTok), so
`--max-token` would have to be about 306,000 for this session to finish.
Choose N generously (several times the expected usage). A session stopped
by the budget counts as failed. Tokens of background models are not
covered by this bound.

## Parallel mode and rate limits

`-p N` runs up to N sessions at once. They are fully independent, but all
use your subscription's limits. Parallel runs use the same total quota,
only faster. Claude Code retries short-term rate limits by itself. Hitting
the subscription's usage limit makes sessions fail, which stops the
script. A small N (2–3) is a sensible choice.

## Tests

The tests use [bats](https://github.com/bats-core/bats-core) and a fake
`claude` (`tests/mock/claude`), so they need no token and use no quota:

```sh
cd tests && bats unit integration
```

- `tests/integration/`: black-box tests of the command-line interface
- `tests/unit/`: tests of the documented functions in `run-tests.sh`
  (the script can be sourced; `main` only runs when it is executed)
