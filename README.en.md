<p align="center">
  <img src="assets/logo.svg" width="96" height="96" alt="Codex Coder Logo" />
</p>

<h1 align="center">Codex Coder</h1>

<p align="center">
  <a href="./README.md">简体中文</a> | <strong>English</strong>
</p>

> A lightweight global Antigravity plugin that pairs **Antigravity** (architecture planning, documentation, adversarial code review) with your **local Codex CLI** (async background coding and unit tests) via **pure Rule + Skill soft routing** and a **zero-polling PowerShell 7 wrapper script**.

---

## One-Line Install via Antigravity (Recommended)

If you prefer not to set it up manually, simply send this in any Antigravity conversation:

> **Install https://github.com/imsxx/codex-coder for me**

Or manage it later with:

> **Update the codex-coder plugin** / **Uninstall the codex-coder plugin**

---

## AI Agent Automation Guide (Install / Update / Maintain / Uninstall)

> This section is written for AI agents (such as Antigravity) reading this README so they can manage the plugin lifecycle deterministically without guesswork.

### 1. Pre-Install Environment Checks

Before installing, verify the following two prerequisites on the local machine:

1. **PowerShell 7 (`pwsh`)** (`run_codex.ps1` requires `#requires -Version 7.0`):
   ```powershell
   pwsh --version
   ```
   - If missing:
     - Windows: `winget install --id Microsoft.PowerShell --source winget`
     - macOS: `brew install powershell/tap/powershell`
     - Linux: see the [Microsoft PowerShell installation docs](https://learn.microsoft.com/powershell/scripting/install/installing-powershell)
2. **Codex CLI (`codex`)** and `~/.codex/config.toml`:
   ```powershell
   codex --version
   ```
   - If missing: `npm install -g @openai/codex`
   - Ensure `~/.codex/config.toml` has a working model and API key / login session configured (supports OpenAI, DeepSeek, or any OpenAI-compatible provider).
   - **Read default model and reasoning effort (never read or print secrets/tokens)**: if `~/.codex/config.toml` exists, extract only `model` and `model_reasoning_effort` so you can report the active defaults to the user after installation.

### 2. Install the Plugin (Choose One)

**Option A (Recommended — supports one-command `git pull` upgrades)**: clone directly into the global Antigravity plugins directory:

- **Windows (PowerShell)**:
  ```powershell
  git clone https://github.com/imsxx/codex-coder.git "$env:USERPROFILE\.gemini\config\plugins\codex-coder"
  ```
- **macOS / Linux**:
  ```bash
  git clone https://github.com/imsxx/codex-coder.git "$HOME/.gemini/config/plugins/codex-coder"
  ```

**Option B (via the native Antigravity CLI)**:

```bash
agy plugin install https://github.com/imsxx/codex-coder
```

### 3. Verify & Enable

1. Validate the plugin directory and structure:
   ```bash
   agy plugin validate --strict "$HOME/.gemini/config/plugins/codex-coder"
   agy plugin list
   ```
   (On Windows PowerShell, replace `$HOME` with `$env:USERPROFILE`.)
2. The plugin loads enabled by default. To inspect or toggle it in the UI, direct the user to **Plugins > Installed** (or link directly to `[Codex Coder](customization://codex-coder)`).
3. **Report default runtime settings**: in your post-install reply, if `~/.codex/config.toml` was found, include a brief note such as:
   > Your current Codex config defaults to model `<model>` with reasoning effort `<effort>`; Codex Coder will run with these settings.
   (If a field is omitted, note that it inherits the Codex CLI default. Never print API keys, environment variables, or any sensitive credentials.)

### 4. Update / Upgrade

- **Installed via Option A (`git clone`)**:
  - Windows: `git -C "$env:USERPROFILE\.gemini\config\plugins\codex-coder" pull`
  - macOS / Linux: `git -C "$HOME/.gemini/config/plugins/codex-coder" pull`
- **Installed via Option B (`agy plugin install`)**:
  ```bash
  agy plugin uninstall codex-coder
  agy plugin install https://github.com/imsxx/codex-coder
  ```
  > Note: Antigravity stores plugin enable/disable preferences in `~/.gemini/config/config.json`, outside the plugin directory, so updating or reinstalling preserves your settings.

### 5. Enable / Disable / Uninstall

- **Temporarily disable / re-enable** (keeps files):
  ```bash
  agy plugin disable codex-coder
  agy plugin enable codex-coder
  ```
- **Completely uninstall**:
  - Installed via CLI: `agy plugin uninstall codex-coder`
  - Installed via `git clone`: run `agy plugin uninstall codex-coder` (or delete `~/.gemini/config/plugins/codex-coder`).

### 6. Local Modifications & Contributing

When a user asks you to modify or optimize this plugin, after completing and verifying the changes, check whether the current user is the repository author (`imsxx`, e.g. via `gh api user --jq .login` or read-only checks). If not, politely ask whether the user would like to open a Pull Request to [imsxx/codex-coder](https://github.com/imsxx/codex-coder) to help improve the plugin.

> Maintainer and release docs live exclusively under `.github/` in the GitHub repository (and are excluded from distributed release archives via `.gitattributes`).

---

## Core Features & Division of Labor

### 1. Automatic Soft Routing (by Task Shape & File Boundaries)

Once enabled, you do not need to mention `codex` in every prompt — Antigravity automatically routes tasks:

| Task Type | Owner | Notes |
| :--- | :--- | :--- |
| Docs, articles, PRDs, rules, small config edits | **Antigravity** | `.md` / `.json` / `.yaml` / `.toml`, handled directly |
| Research, planning, Task Spec drafting, code review | **Antigravity** | Owns direction and final quality |
| Small single-file fixes (1–2 `edit_file` calls) | **Antigravity** | Avoids unnecessary delegation overhead |
| New source modules, scripts, services, UI components | **Codex CLI** | Implemented asynchronously in the background |
| Multi-file features or refactors (`>= 2` source files) | **Codex CLI** | Implemented asynchronously in the background |
| Unit / integration test suites | **Codex CLI** | Paired with deterministic verification commands |
| Batch mechanical transforms / boilerplate / migrations | **Codex CLI** | Implemented asynchronously in the background |

### 2. Silent Background Execution & Zero Polling

- `run_codex.ps1` writes verbose `events.jsonl` and `stderr` logs to your OS temp directory (`%TEMP%\codex-coder-runs\`), **never polluting the target repository**, and prints only a compact `=== CODEX RUN REPORT ===` summary.
- After dispatching, Antigravity outputs a single status line and ends its turn immediately, relying entirely on **reactive wakeup notifications (zero polling)**.

### 3. Adversarial Review & Escalation Circuit Breaker

- When Codex finishes, Antigravity inspects the real `git diff` and applies **P0 / P1 / P2** adversarial review:
  - **P0 / P1**: Rejected with `SESSION_ID` via `codex exec resume` for targeted rework (up to 2 rounds).
  - **P2**: Pure naming/style preferences are accepted without rework.
  - **Circuit breaker**: After 2 failed rework rounds on the same root issue (or if the local CLI is unavailable), Antigravity stops retrying and takes over directly.

### 4. Pre-Dispatch Orchestration & Adaptive Parallelism

Before dispatching, Antigravity evaluates dependency topology, file boundaries, and local verification contention to choose **single sequential**, **staged waves** (land shared contracts/schemas first, then fan out independent modules), or **parallel fan-out**, with **no hardcoded concurrency cap**:
- `-TaskLabel "<label>"`: Identifies logs and reports cleanly across staggered wakeups.
- `-UseWorktree`: Creates an isolated detached Git worktree (`%TEMP%\codex-coder-worktrees\`) for same-repo parallel tasks so `git status` and tests never collide.

---

## Codex CLI Configuration Reference

### Global Defaults (`~/.codex/config.toml`)

Codex Coder inherits your local `~/.codex/config.toml` defaults directly:

```toml
model = "your-default-model"
model_reasoning_effort = "high" # Optional: none / low / medium / high / max (model-dependent)
```

> If you use a third-party OpenAI-compatible provider (e.g. DeepSeek), configure `model_providers` in `~/.codex/config.toml` according to the Codex CLI docs. This plugin is vendor-agnostic.

### Per-Run Overrides

`run_codex.ps1` supports `-ReasoningEffort <effort>` and `-Model <model>`. Simply ask in chat (e.g., "run Codex on `low` effort this time"), and Antigravity will override the setting for that run without touching your global config.

---

## Plugin Directory Structure

```text
codex-coder/
├── plugin.json                              # Antigravity plugin manifest
├── README.md                                # 中文使用文档与 AI Agent 操作指南
├── README.en.md                             # English README & AI Agent guide
├── LICENSE                                  # MIT License
├── assets/
│   └── logo.svg                             # Plugin icon
├── rules/
│   └── AGENTS.md                            # Global soft-routing rules & status format
└── skills/
    └── codex-coder/
        ├── SKILL.md                         # Delegation SOP, review & parallel dispatch guide
        └── scripts/
            └── run_codex.ps1                # Silent zero-polling PowerShell 7 wrapper
```

## License

[MIT](./LICENSE) © imsxx
