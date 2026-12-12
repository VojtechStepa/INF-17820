# AI usage disclosure - M1, points 2-4 (Lokesh)

## Tool

- **Tool:** Claude in the claude.ai chat (not Claude Code; I had no Claude
  Code access during M1)
- **Model:** Claude Opus 5.5
- **Permission level:** chat only; it had no access to my machine or the
  repository on GitHub. I copied the files into the repository myself.
- **When:** 2026-12-12

## What it generated

- `.claude/settings.json` (permission plan and hook registration)
- `.claude/hooks/block_secrets.py` (secrets hook)
- `tests/test_setup.py` (14 tests for the hook and the settings)
- `CLAUDE.md`, `README.md`, `requirements.txt`, `.gitignore` changes
- drafts of the M1 text for points 2-4 (`Docs/M1/points_2-4.md`)
- it also reviewed the M0 feedback and the rethought proposal and suggested changes

## How I checked it

- ran `python3 -m pytest tests/test_setup.py -v` on my Mac: 14 passed (macOS, Python 3.15.2)
- followed the README from a fresh clone: `followed it on macOS from a fresh clone: 16 passed
- Vojta ran Claude Code with this setup and asked it to read `.env`:
  `<fill in: blocked / not blocked>`
- checked the permission rule syntax against the Claude Code documentation
  (code.claude.com/docs/en/permissions)


## Second tool (CP1 session, branch `signals`)
- **Tool:** GitHub Copilot, agent mode in VS Code; **model:** Auto → gpt-6-luna; default permissions
- **When:** 2026-12-12
- **Generated:** `src/pdfguard/signals.py`, `tests/test_signals.py` (full session in `transcripts/cp1_copilot_session.json`)
- **How I checked:** read the code; seeded a bug (update_docinfo=True + no restore loop) → new test failed; undone → 16 passed
- The CP1 annotations were drafted with Claude (chat) and checked by me.