---
name: codex-coder
description: >-
  Delegates multi-file edits, new source modules, unit/integration test suites, and batch refactors
  to the local Codex CLI using a silent zero-polling PowerShell 7 wrapper, followed by
  adversarial P0/P1/P2 code review. Activate automatically whenever a task matches the codex-coder
  task-shape and file-boundary routing rules, even if the user does not mention Codex.
---

# Codex Coder Delegation SOP

Use this workflow to delegate coding implementation to local Codex CLI without polling or flooding Antigravity's context window.

## Prerequisites & Script Path

- Wrapper script (located under `scripts/run_codex.ps1` alongside this `SKILL.md`):
  - Windows (PowerShell): `"$env:USERPROFILE\.gemini\config\plugins\codex-coder\skills\codex-coder\scripts\run_codex.ps1"`
  - macOS / Linux: `"$HOME/.gemini/config/plugins/codex-coder/skills/codex-coder/scripts/run_codex.ps1"`
  - If the plugin was installed into a custom directory, resolve `scripts/run_codex.ps1` relative to this `SKILL.md`.
- Runtime: PowerShell 7 (`pwsh`) + local `codex` CLI
- Temporary run artifacts directory: `%TEMP%\codex-coder-runs\` (or `$TMPDIR/codex-coder-runs/` on Unix; never pollute the target workspace with spec/log files)

---

## Step 1: Prepare a Self-Contained Task Spec File

1. Inspect the relevant workspace files (read-only) so your specification matches the real codebase.
2. Write a self-contained UTF-8 Task Spec file in `$env:TEMP\codex-coder-runs\spec_<timestamp>.md` (or `[System.IO.Path]::GetTempPath()`) containing:
   - **Goal & Context**: What problem this change solves.
   - **Target Files**: Exact relative paths to create or modify.
   - **Interface & Behavior Contract**: Function/class names, signatures, types, return values, and expected logic.
   - **Edge Cases & Error Handling**: Boundary conditions, null/empty inputs, exceptions, concurrency/resource constraints.
   - **Non-Goals / Off-Limits**: Files or public contracts Codex must NOT alter. **Always explicitly state: do NOT run `git commit` or `git push`** (Antigravity handles Git closeout after adversarial review).
   - **Verification**: Exact test/build command Codex should satisfy (e.g., `pytest`, `npm test`, `python -m unittest`).

---

## Step 2: Launch Silent Background Run (Zero Polling)

Invoke `run_codex.ps1` via `run_command` with **`WaitMsBeforeAsync: 500`** (do **NOT** set `IsDaemon: true`) so the command immediately transitions to a managed background task:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.gemini\config\plugins\codex-coder\skills\codex-coder\scripts\run_codex.ps1" -WorkDir "<ABS_WORK_DIR>" -PromptFile "<SPEC_FILE_PATH>" -VerifyCmd "<OPTIONAL_VERIFY_CMD>"
```

Optional flags:
- `-TaskLabel "<LABEL>"`: Short ASCII identifier included in the log/worktree folder name and printed as `TASK_LABEL` in the report header (strongly recommended, mandatory when dispatching multiple workers in parallel).
- `-UseWorktree`: Creates an isolated detached git worktree under `<TEMP>/codex-coder-worktrees/<runId>` before launching Codex (required when running parallel tasks inside the **same** repository). Never combine with `-SessionId`; for rework in a worktree, pass the reported `WORKTREE_PATH` as `-WorkDir` instead. After accepting and landing changes, clean up with `git worktree remove --force "<WORKTREE_PATH>"`.
- `-SessionId "<SESSION_ID>"`: Required for rework rounds (`codex exec resume`), paired with a focused fix spec in `-PromptFile`.
- `-ReasoningEffort "<EFFORT>"`: Optional per-run override for `model_reasoning_effort` (e.g., `none`, `low`, `medium`, `high`, `max`, `ultra` — depending on what the configured model supports). Omit to inherit the default from `~/.codex/config.toml`.
- `-Model "<MODEL>"`: Override the default Codex model only if explicitly needed.
- `-SandboxMode "danger-full-access"`: Default sandbox policy (`danger-full-access`, paired with `approval_policy="never"` to avoid both interactive prompts and Codex auto-approval overhead; still accepts `"read-only"` or `"workspace-write"` if isolation is explicitly needed).
- `-BypassSandbox`: Opt-in fallback (`--dangerously-bypass-approvals-and-sandbox`) only if OS sandbox restrictions block headless execution (note its use to the user).

**CRITICAL — ZERO POLLING & EXPLICIT STATUS RULE**:
Once `run_command` returns that the command is running in the background, send the one-line status update to the user and **call NO more tools, ending your turn immediately**. Antigravity will wake you up automatically when `run_codex.ps1` exits. Never use `sleep`, `manage_task` polling loops, or `schedule` to check progress.

Required Round 1 status line before ending the turn:
`[Codex Coder] 已指派给本地 Codex CLI 后台执行：<简短任务摘要>（思考档位：<默认 / 指定档位>，零轮询等待唤醒中…）`

---

## Step 3: Adversarial Code Review (P0 / P1 / P2)

When woken up:
1. Read ONLY the compact `=== CODEX RUN REPORT ===` printed to stdout first. Do NOT inspect raw `events.jsonl` or `stderr.log` in `LOG_DIR` unless Codex exited non-zero with an empty/unclear summary.
2. Inspect the real code changes selectively using `run_command` (`git diff -- <file>`) or `read_file` on changed/new files.
3. Apply **adversarial review**:
   > Do NOT assume the implementation is correct just because tests pass. Assume the diff contains at least one subtle defect, missing edge case, or spec deviation, and verify each requirement in the Spec against the actual code.
4. Classify findings strictly into three tiers:
   - **P0 — MUST Reject & Rework**: Spec deviation, missing requirement, logic/null/boundary/concurrency/exception bug, security flaw, broken existing behavior/tests, or hardcoded test cheating.
   - **P1 — MUST Reject & Rework**: Clear performance regression (e.g., redundant I/O inside loops), severe code duplication or architectural violation, or missing critical unit tests.
   - **P2 — NEVER Reject for Rework**: Pure naming preferences, comment wording, or minor stylistic differences. Accept directly (you may optionally apply a quick localized single-file polish yourself or mention briefly).

---

## Step 4: Targeted Rework or Escalation

- **If no P0/P1 issues exist and verification passed**: Accept the work (optionally apply quick localized single-file polish directly) and lead your reply with:
  `[Codex Coder] Codex 编码已完成并通过对抗式审计（<简要验证结果>）。`
- **If P0/P1 issues exist AND rework round < 2**:
  1. Write a concise fix spec file (`$env:TEMP\codex-coder-runs\fix_<timestamp>.md`) citing exact file paths, line numbers, test/diff evidence, and expected fixes.
  2. Call `run_codex.ps1` with `-SessionId "<SESSION_ID_FROM_REPORT>"` and `-PromptFile "<FIX_SPEC>"` (`WaitMsBeforeAsync: 500`), print the rework status line, and end the turn to wait for wakeup:
     `[Codex Coder] 审计发现 P0/P1 问题（<一句话原因>），已携带会话 <SESSION_ID前8位> 打回 Codex 第 <N>/2 轮返工…`
- **Escalation Circuit Breaker (Max 2 Rework Rounds)**:
  If Codex still fails on the same root issue after **2 rework rounds** (3 total attempts), or fails due to local CLI/provider unavailability, **stop retrying Codex**. Inform the user with:
  `[Codex Coder] 触发熔断（<原因>），已由 Antigravity 亲自接管处理。`
  Then take over and fix the issue directly in Antigravity (or hand back for re-plan if running inside Plan-Execute mode and a design decision is needed).

---

## Step 5: Dispatch Orchestration & Adaptive Parallelism

Before dispatching Codex workers, perform a quick **pre-dispatch triage** to pick the right execution topology and worker count:
1. **Execution Topology**:
   - **Single Sequential**: Changes are tightly coupled in the same core path/files, or total scope is small enough that splitting adds more worktree/review overhead than it saves.
   - **Staged Waves (Sequential → Parallel)**: Shared interfaces, types, or schemas must land first (Wave 1: single worker or direct Antigravity edit); once verified, fan out all independent consumers/modules in Wave 2.
   - **Parallel Fan-Out**: Sub-tasks have completely disjoint target files and settled interfaces — dispatch all independent tasks together in the same turn.
2. **Isolation & Adaptive Concurrency (No Hard Cap)**:
   - **Cross-repo parallel** (different repositories): Safe to launch directly with distinct `-WorkDir` and `-TaskLabel`.
   - **Same-repo parallel** (same repository): **MUST** pass `-UseWorktree` on every parallel call and ensure target file sets are completely disjoint.
   - **Adaptive Sizing**: Do **not** impose an arbitrary numeric cap on parallel workers; size concurrency to the number of genuinely independent sub-tasks worth the per-worker review overhead. Only batch/throttle when local verification would collide (e.g., shared local ports/databases or heavy parallel builds saturating local CPU/memory).
3. **Simultaneous Launch (Zero Polling)**:
   - Write one self-contained `-PromptFile` per task, each with a unique `-TaskLabel`.
   - Invoke `run_codex.ps1` via `run_command` (`WaitMsBeforeAsync: 500`, never `IsDaemon: true`) in parallel tool calls during the same turn.
   - Output the parallel dispatch status line and end the turn immediately without calling more tools.
4. **Staggered Wakeups & Incremental Closeout**:
   - Each background worker wakes Antigravity independently as soon as it finishes.
   - Match the waking report by `TASK_LABEL`, run Step 3 adversarial review (and any verification / merge / `git worktree remove --force "<WORKTREE_PATH>"`) **only for that finished task**.
   - **Do NOT poll still-running sibling tasks**. If sibling tasks are still active, print the staggered status line and end the turn immediately to wait for the next wakeup (or dispatch rework with `-SessionId` + `WORK_DIR` if P0/P1 issues are found).
