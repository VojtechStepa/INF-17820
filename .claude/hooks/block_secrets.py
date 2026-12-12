#!/usr/bin/env python3
"""PreToolUse hook: stop the agent from touching secrets.

Claude Code sends the planned tool call as JSON on stdin. If the call's
input mentions a secret (the .env file, the API key variable, SSH keys) or
tries to dump the environment, we exit with code 2. Exit code 2 blocks the
call, and the text on stderr is shown to the agent as the reason.

This is a second line of defence next to the deny rules in settings.json:
deny rules match tool calls by pattern, this hook also catches secrets
mentioned inside longer shell commands (e.g. `cd x && cat ../.env`).
"""
import json
import re
import sys

SECRET_PATTERN = re.compile(
    r"(?<![\w-])\.env(?![\w-])"   # the .env file, also .env.local etc.
    r"|ANTHROPIC_API_KEY"          # the API key variable
    r"|id_rsa|id_ed25519"          # SSH private keys
    r"|\bprintenv\b"               # dumping all environment variables
)


def main() -> int:
    try:
        data = json.load(sys.stdin)
    except (json.JSONDecodeError, ValueError):
        # Fail closed: if we cannot read the call, we do not allow it.
        print("Blocked by hook: could not read the tool call.", file=sys.stderr)
        return 2

    tool_input = json.dumps(data.get("tool_input", {}))
    match = SECRET_PATTERN.search(tool_input)
    if match:
        print(
            f"Blocked by hook: '{match.group(0)}' is a secret. "
            "Secrets are off-limits in this repo.",
            file=sys.stderr,
        )
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
