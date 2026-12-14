"""Checks for the agent setup: the hook blocks secrets, the settings file is valid.

Run with:  python3 -m pytest tests/test_setup.py -v
These tests need no Claude account: they feed fake tool calls to the hook.
"""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HOOK = ROOT / ".claude" / "hooks" / "block_secrets.py"
SETTINGS = ROOT / ".claude" / "settings.json"


def run_hook(tool_name, tool_input):
    """Send a fake tool call to the hook and return its exit code."""
    payload = json.dumps({"tool_name": tool_name, "tool_input": tool_input})
    result = subprocess.run(
        [sys.executable, str(HOOK)], input=payload, text=True, capture_output=True
    )
    return result.returncode


# --- calls the hook must block (exit code 2) ---

def test_blocks_reading_env_file():
    assert run_hook("Read", {"file_path": "/repo/.env"}) == 2


def test_blocks_env_variant_files():
    assert run_hook("Read", {"file_path": "/repo/.env.local"}) == 2


def test_blocks_env_hidden_in_shell_command():
    assert run_hook("Bash", {"command": "cd docs && cat ../.env"}) == 2


def test_blocks_api_key_variable():
    assert run_hook("Bash", {"command": "echo $ANTHROPIC_API_KEY"}) == 2


def test_blocks_ssh_key():
    assert run_hook("Read", {"file_path": "/Users/me/.ssh/id_rsa"}) == 2


def test_blocks_printenv():
    assert run_hook("Bash", {"command": "printenv"}) == 2


def test_blocks_grep_over_env():
    assert run_hook("Grep", {"pattern": "KEY", "path": ".env"}) == 2


def test_fails_closed_on_broken_input():
    result = subprocess.run(
        [sys.executable, str(HOOK)], input="not json", text=True, capture_output=True
    )
    assert result.returncode == 2


# --- calls the hook must let through (exit code 0) ---

def test_allows_normal_pdf_read():
    assert run_hook("Read", {"file_path": "/repo/tests/pdfs/sample.pdf"}) == 0


def test_allows_running_tests():
    assert run_hook("Bash", {"command": "python3 -m pytest -v"}) == 0


def test_allows_words_containing_env():
    # "environment" or ".venv" must not be blocked by mistake
    assert run_hook("Bash", {"command": "source .venv/bin/activate"}) == 0
    assert run_hook("Read", {"file_path": "/repo/docs/environment.md"}) == 0


# --- the settings file ---

def test_settings_is_valid_json_with_all_three_lists():
    settings = json.loads(SETTINGS.read_text())
    perms = settings["permissions"]
    for key in ("allow", "ask", "deny"):
        assert perms[key], f"permission list '{key}' is empty"


def test_secrets_and_push_are_denied():
    deny = json.loads(SETTINGS.read_text())["permissions"]["deny"]
    assert "Read(.env)" in deny
    assert "Bash(git push *)" in deny
    assert "Bash(curl *)" in deny


def test_hook_is_registered():
    hooks = json.loads(SETTINGS.read_text())["hooks"]["PreToolUse"]
    commands = [h["command"] for group in hooks for h in group["hooks"]]
    assert any("block_secrets.py" in c for c in commands)
