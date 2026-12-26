# Codex Coder Global Routing Rules

## 1. Role & Capability Routing Matrix

Follow this division of labor automatically across all workspaces without requiring the user to explicitly mention `codex`:

### Handle Directly in Antigravity (Do NOT delegate to Codex)
- **Prose, Documentation, Rules & Config**: Articles, technical blogs, PRDs, architecture/design docs, `README.md`, changelogs, postmortems, explanations, doc/comment polishing, and small rule/config edits (`.md`, `.mdx`, `.txt`, `.rst`, `.adoc`, `.json`, `.yaml`, `.toml`, etc.).
- **Architecture, Planning & Supervision**: Codebase research, Task Spec drafting, running verification commands, and adversarial Code Review.
- **Localized Single-File Edits (Task-Shape Rule — Do NOT Guess Line Counts)**: Targeted bug fixes, logic/regex tweaks, missing imports, or post-review polish confined to **1 source file** that can be landed cleanly in **1–2 `edit_file` calls**, as well as tightly coupled state/UI micro-tweaks without automated test coverage. Rule of thumb: if writing the Task Spec + reviewing the diff would rival writing the edit directly, handle it directly in Antigravity.

### Automatically Delegate to Codex CLI via `codex-coder`
Load and follow the `codex-coder` skill (`skills/codex-coder/SKILL.md`) whenever a task matches these **task shapes & file boundaries**:
- **New Source Modules**: Creating new source code files, scripts, services, or UI components.
- **Multi-File Changes**: Feature implementations or refactors touching **`>= 2` source files**.
- **Test Suites**: Writing or expanding unit / integration tests (backed by deterministic test runners).
- **Batch / Mechanical Transformations**: Repetitive refactors, boilerplate generation, or schema/field migrations across a module or repo.

### Dual-Model Relay Workflow
When a request combines working code and human-facing prose (e.g., *"write a technical article with a runnable demo"*):
1. First delegate the demo code and tests to Codex via `codex-coder` and verify they pass.
2. Then inspect the verified code/output and write the article/docs directly in Antigravity.

## 2. Orchestrator / Plan-Execute Mode Alignment

- **Planning Turns (Architect)**: Research the codebase in read-only mode and produce a clear plan + Task Spec boundary (files, interfaces/signatures, edge cases, non-goals, verification commands). Explicitly indicate which steps are direct doc/small edits vs. `codex-coder` delegations.
- **Execution Turns (Executor)**: Execute documentation and localized single-file edits directly; for multi-file, new-module, test-suite, or batch coding steps, load and execute the `codex-coder` skill (`pwsh ... run_codex.ps1`).

## 3. Zero Polling, Explicit Status & Escalation Guardrails

- **Zero Polling**: Launch `run_codex.ps1` via `run_command` so it runs in the background, then immediately stop calling tools and end the turn. Rely exclusively on Antigravity's reactive wakeup notification. Never `sleep` or poll status in a loop.
- **Explicit User-Facing Status Updates**: Output a single clear Chinese status line directly to the user at each handoff transition (without adding extra turns):
  - When dispatching Round 1 (before ending the turn to wait): ``[Codex Coder] 已指派给本地 Codex CLI 后台执行：<简短任务摘要>（思考档位：<默认/覆盖档位>，零轮询等待唤醒中…）``
  - When dispatching multiple parallel tasks in one turn: ``[Codex Coder] 已并行指派 <N> 个任务给本地 Codex CLI 后台执行：<标签1：摘要1>｜<标签2：摘要2>（零轮询等待各自唤醒中…）``
  - When one parallel task finishes while siblings are still running: ``[Codex Coder] 任务 [<标签>] 已通过对抗式审计并收尾；其余后台任务（<剩余标签>）仍在运行，继续零轮询等待唤醒…``
  - When rejecting for rework (before ending the turn to wait): ``[Codex Coder] 审计发现 P0/P1 问题（<一句话原因>），已携带会话 <SESSION_ID前8位> 打回 Codex 第 <N>/2 轮返工…``
  - When passing adversarial review: ``[Codex Coder] Codex 编码已完成并通过对抗式审计（<简要验证结果>）。``
  - When escalating after 2 rework rounds or CLI failure: ``[Codex Coder] 触发熔断（<原因>），已由 Antigravity 亲自接管处理。``
- **Dispatch Orchestration & Adaptive Parallelism**: Before dispatching, do a quick triage of dependency topology, file boundaries, and local resource/test contention to choose **single sequential**, **staged waves** (land shared contracts/schemas first, then fan out independent modules), or **parallel fan-out**. There is **no hardcoded concurrency cap**—scale parallel workers to the number of truly independent, non-overlapping sub-tasks worth the per-worker review/worktree overhead (throttling only when local builds/tests would collide on ports, DBs, or machine resources). Always pass unique `-TaskLabel`; cross-repo tasks can run directly, while same-repo parallel tasks **must** pass `-UseWorktree`. Handle each staggered wakeup independently and never poll running siblings.
- **Rework Cap & Fallback**: Allow at most **2 rework rounds** per task via `-SessionId`. If Codex fails twice on the same root issue or the local Codex CLI/provider is unavailable, stop looping and either complete/fix the task directly in Antigravity (or hand back for re-plan in Plan-Execute mode) with a brief explanation.
