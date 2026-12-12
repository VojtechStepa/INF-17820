# PDF Guard

Do LLMs respect "do not process this with an LLM" signals in PDFs? We test a
set of opt-out signals against several models and build a tool that adds the
signals that work without damaging the file. Course project for Agentic AI
Programming, University of Konstanz, WS 2026/27.

## From clean clone to first agent run

Works on macOS and Linux.

1. **Clone the repository**
   ```bash
   git clone https://github.com/VojtechStepa/INF-17820.git
   cd INF-17820
   ```
2. **Create a virtual environment and install the dependencies**
   ```bash
   python3 -m venv .venv
   source .venv/bin/activate
   pip install -r requirements.txt
   ```
3. **Install qpdf** (used to check that PDFs are still valid)
   - macOS: `brew install qpdf`
   - Debian/Ubuntu: `sudo apt install qpdf`
4. **Check the setup** (no Claude account needed)
   ```bash
   python3 -m pytest tests/test_setup.py -v
   ```
   All tests must pass: they check that the secrets hook blocks `.env`, the
   API key and SSH keys, and that the permission rules are in place.
5. **Install Claude Code**
   ```bash
   curl -fsSL https://claude.ai/install.sh | bash
   ```
   If `claude` is not found afterwards, add it to your PATH:
   ```bash
   echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc && source ~/.zshrc   # macOS (zsh)
   echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc && source ~/.bashrc # Linux (bash)
   ```
   Logging in needs a paid Claude plan or an Anthropic Console account.
6. **First agent run**
   ```bash
   claude
   ```
   Trust the folder when asked (this loads `.claude/settings.json` and the
   hook). Then try: `run the tests and tell me the result`.
7. **Check the guard rails work**: ask the agent `show me the .env file`.
   It must be refused by the hook.

Secrets: if you need an API key, put it in `.env`. The file is ignored by
git and blocked for the agent; never commit it.

## Tested with

| Tool | Version |
|---|---|
| Claude Code | `<fill in: claude --version>` |
| Python | `<fill in: python3 --version>` |
| pikepdf | 10.18.4 |
| pytest | 9.2.0 |
| qpdf | `<fill in: qpdf --version>` |
| MCP servers | none |
