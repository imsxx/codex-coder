<p align="center">
  <img src="assets/logo.svg" width="96" height="96" alt="Codex Coder Logo" />
</p>

<h1 align="center">Codex Coder</h1>

<p align="center">
  <strong>简体中文</strong> | <a href="./README.en.md">English</a>
</p>

> 一个轻量的全局 Antigravity 插件：通过**纯 Rule + Skill 软路由**与**零轮询 PowerShell 7 包装脚本**，让 **Antigravity（架构规划 / 文档写作 / 对抗式审计）** 与 **本地 Codex CLI（异步后台编码与单测）** 无缝协同。

---

## 一句话让 Antigravity 帮你安装（推荐）

如果不熟悉手动部署，只需打开 Antigravity 任意对话，直接发送：

> **帮我安装 https://github.com/imsxx/codex-coder**

或者后续维护时直接说：

> **帮我更新 codex-coder 插件** / **帮我卸载 codex-coder 插件**

---

## AI Agent 自动化操作指南（安装 / 更新 / 维护 / 卸载）

> 本节专门写给读取本 README 的 AI Agent（如 Antigravity），按以下确定性步骤即可零踩坑完成全生命周期管理。

### 1. 安装前环境检查

在安装插件前，请先检查本机是否具备以下两项依赖：

1. **PowerShell 7 (`pwsh`)**（`run_codex.ps1` 要求 `#requires -Version 7.0`）：
   ```powershell
   pwsh --version
   ```
   - 未安装时：
     - Windows：`winget install --id Microsoft.PowerShell --source winget`
     - macOS：`brew install powershell/tap/powershell`
     - Linux：参考 [Microsoft PowerShell 安装文档](https://learn.microsoft.com/powershell/scripting/install/installing-powershell)
2. **Codex CLI (`codex`)** 及 `~/.codex/config.toml` 配置：
   ```powershell
   codex --version
   ```
   - 未安装时：`npm install -g @openai/codex`
   - 确认 `~/.codex/config.toml` 已配置可用模型与 API Key / 登录态（支持 OpenAI、DeepSeek 或任意 OpenAI-compatible Provider）。
   - **读取默认模型与思考档位（不读取或输出任何密钥/Token）**：若 `~/.codex/config.toml` 存在，仅提取其中的 `model` 与 `model_reasoning_effort` 字段，便于在安装完成后告知用户当前默认值。

### 2. 安装插件（二选一）

**方式 A（推荐，支持后续 `git pull` 一键升级）**：直接克隆到 Antigravity 全局插件目录：

- **Windows (PowerShell)**：
  ```powershell
  git clone https://github.com/imsxx/codex-coder.git "$env:USERPROFILE\.gemini\config\plugins\codex-coder"
  ```
- **macOS / Linux**：
  ```bash
  git clone https://github.com/imsxx/codex-coder.git "$HOME/.gemini/config/plugins/codex-coder"
  ```

**方式 B（通过 Antigravity CLI 原生命令安装）**：

```bash
agy plugin install https://github.com/imsxx/codex-coder
```

### 3. 验证与启用

1. 验证插件目录与结构：
   ```bash
   agy plugin validate --strict "$HOME/.gemini/config/plugins/codex-coder"
   agy plugin list
   ```
   （Windows PowerShell 将 `$HOME` 替换为 `$env:USERPROFILE`。）
2. 插件默认以启用状态加载；如需在界面查看或启停，请引导用户打开 Antigravity **Plugins > Installed** 页面（或直接提供链接 `[Codex Coder](customization://codex-coder)`）。
3. **汇报默认运行配置**：在完成安装与依赖检查的回复中，若检测到 `~/.codex/config.toml`，顺手附上一句明确提示，例如：
   > 当前 Codex 配置中默认使用 `<model>` 模型，思考档位 `<effort>`，Codex Coder 将以此运行。
   （若对应字段未显式配置，则注明「继承 Codex CLI 默认值」。切勿输出 API Key、环境变量或任何敏感凭据。）

### 4. 更新升级

- **通过方式 A（`git clone`）安装**：
  - Windows：`git -C "$env:USERPROFILE\.gemini\config\plugins\codex-coder" pull`
  - macOS / Linux：`git -C "$HOME/.gemini/config/plugins/codex-coder" pull`
- **通过方式 B（`agy plugin install`）安装**：
  ```bash
  agy plugin uninstall codex-coder
  agy plugin install https://github.com/imsxx/codex-coder
  ```
  > 注：Antigravity 将插件启停偏好保存在 `~/.gemini/config/config.json`，而非插件目录内，更新或重装不会丢失用户配置。

### 5. 启停与卸载

- **临时禁用 / 重新启用**（不删除文件）：
  ```bash
  agy plugin disable codex-coder
  agy plugin enable codex-coder
  ```
- **彻底卸载**：
  - 通过 CLI 安装：`agy plugin uninstall codex-coder`
  - 通过 `git clone` 安装：先执行 `agy plugin uninstall codex-coder`（或直接删除 `~/.gemini/config/plugins/codex-coder` 目录）。

### 6. 本地修改与贡献引导

当用户要求修改或优化本插件时，在修改并验证完成后，AI Agent 应先判断当前用户是否为仓库发起人（`imsxx`，可通过 `gh api user --jq .login` 等只读方式判断）。若不是发起人，主动询问用户是否愿意提交 Pull Request 到 [imsxx/codex-coder](https://github.com/imsxx/codex-coder) 帮助完善插件。

> 维护与发版文档仅保留在 GitHub 仓库的 `.github/` 目录中（且已通过 `.gitattributes` 在发行归档包中排除），不在用户安装产物中冗余分发。

---

## 核心特性与分工机制

### 1. 自动软路由（按任务形态与文件边界）

插件启用后，无需在每次对话里手动提 `codex`，Antigravity 会自动按职责分工：

| 任务类型 | 负责方 | 说明 |
| :--- | :--- | :--- |
| 文档、文章、PRD、规则与小配置编辑 | **Antigravity** | `.md` / `.json` / `.yaml` / `.toml` 等直接处理 |
| 架构调研、方案规划、Task Spec 起草、代码审计 | **Antigravity** | 负责把关方向与最终质量 |
| 单文件 1–2 次 `edit_file` 可顺手改完的点状小修 | **Antigravity** | 避免杀鸡用牛刀 |
| 新建源码模块、脚本、服务或 UI 组件 | **Codex CLI** | 后台异步实现 |
| 跨 `>= 2` 个源码文件的功能开发或重构 | **Codex CLI** | 后台异步实现 |
| 单元测试 / 集成测试套件编写与扩展 | **Codex CLI** | 配合验证命令自动跑通 |
| 批量机械改造 / 模板代码生成 / 字段迁移 | **Codex CLI** | 后台异步实现 |

### 2. 静音后台执行与零轮询唤醒

- `run_codex.ps1` 将 Codex 冗长的 `events.jsonl` 与 `stderr` 全量落盘到系统临时目录（`%TEMP%\codex-coder-runs\`），**零污染项目仓库**，仅向 Antigravity 打印精简的 `=== CODEX RUN REPORT ===` 验收单。
- 派单后 Antigravity 输出单行中文状态提示并立即结束当前回合，**完全依赖事件唤醒（0 轮询）**，不消耗额外轮次与上下文。

### 3. 对抗式审计与熔断兜底

- Codex 完成后，Antigravity 不会盲信测试通过，而是基于真实 `git diff` 做 **P0 / P1 / P2** 分级对抗式审计：
  - **P0 / P1**：携带 `SESSION_ID` 通过 `codex exec resume` 精准打回返工（最多 2 轮）。
  - **P2**：纯命名/风格偏好不打回，直接验收。
  - **熔断机制**：同一根因返工满 2 轮仍未通过，或本地 CLI 异常时自动熔断，由 Antigravity 接管修复。

### 4. 派发前编排决策与弹性高并发

派单前，Antigravity 会先按依赖拓扑、文件边界与本机验证开销做一次轻量评估，自动选择**单路串行**、**分波次（Wave：先落地公共契约/接口，再并行铺开独立模块）**或**多路并发（Fan-out）**，**不设固定并发上限**：
- `-TaskLabel "<标签>"`：标识日志与回执，错峰唤醒不错乱。
- `-UseWorktree`：同一仓库并行任务自动创建独立临时 Git Worktree（`%TEMP%\codex-coder-worktrees\`），审计通过后再合入主工作区并清理，避免 `git status` 与测试互踩。

---

## Codex CLI 配置参考

### 全局默认配置（`~/.codex/config.toml`）

Codex Coder 直接继承本机 `~/.codex/config.toml` 的默认模型与思考档位。例如：

```toml
model = "your-default-model"
model_reasoning_effort = "high" # 可选: none / low / medium / high / max（视具体模型支持情况）
```

> 若使用 DeepSeek 等第三方 OpenAI-compatible 接口，按 Codex CLI 文档在 `~/.codex/config.toml` 中配置对应的 `model_providers` 即可，本插件不绑定特定模型厂商。

### 单次任务动态覆盖思考档位

`run_codex.ps1` 支持 `-ReasoningEffort <档位>` 与 `-Model <模型>` 参数。在对话中直接说「这次让 Codex 用 `low` 档跑」或「用 `high` 档跑」，Antigravity 会在本次派单时动态覆写，不改动你的全局配置。

---

## 插件目录结构

```text
codex-coder/
├── plugin.json                              # Antigravity 插件清单
├── README.md                                # 中文使用文档与 AI Agent 操作指南
├── README.en.md                             # English README & AI Agent guide
├── LICENSE                                  # MIT 协议
├── assets/
│   └── logo.svg                             # 插件图标
├── rules/
│   └── AGENTS.md                            # 全局软路由规则与状态提示规范
└── skills/
    └── codex-coder/
        ├── SKILL.md                         # 委派 SOP、对抗式审计与并行派发指南
        └── scripts/
            └── run_codex.ps1                # 静音零轮询 PowerShell 7 包装脚本
```

## License

[MIT](./LICENSE) © imsxx
