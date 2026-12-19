# Release Guide (Maintainer Only)

> 本文档仅保留在 GitHub 仓库 `.github/` 目录中供维护者使用，并已通过 `.gitattributes` 在发行归档包与 Release Zip 中排除。

## 1. 版本与双语规范 / Versioning & Bilingual Policy

采用语义化版本（SemVer）：`MAJOR.MINOR.PATCH`

- **PATCH**：文档修正、兼容修复、提示文案微调
- **MINOR**：新增可选参数、流程优化、向后兼容的能力增强
- **MAJOR**：破坏性变更（目录结构、脚本必填参数或默认行为重大调整）

版本唯一真相源为根目录 `plugin.json` 中的 `version` 字段，Git Tag 必须为 `v<version>`（例如 `v1.2.0`）。

**双语规范 / Bilingual Policy**：
- 仓库 README 保持双语同步：`README.md`（默认中文）与 `README.en.md`（English），顶部均放置居中 Logo 与语言切换链接。
- 后续所有的**项目介绍与 Release 发版说明均采用中英双语**（中文 + English）。

## 2. 发版前检查

1. 更新 `plugin.json` 中的 `"version"` 字段。
2. 确认本地 PowerShell 语法与清单文件合法：
   ```powershell
   $pj = Get-Content ./plugin.json -Raw | ConvertFrom-Json
   $errors = $null
   [void][System.Management.Automation.Language.Parser]::ParseFile(
     (Resolve-Path ./skills/codex-coder/scripts/run_codex.ps1),
     [ref]$null,
     [ref]$errors
   )
   if ($errors) { throw ($errors | Out-String) }
   ```
3. 提交更改并确认工作区干净（`git status`）。

## 3. 触发自动发版

打标签并推送到 GitHub，`.github/workflows/release.yml` 会自动执行校验、打包纯净 ZIP 并创建 GitHub Release：

```bash
git tag -a v1.2.1 -m "Release v1.2.1"
git push origin main
git push origin v1.2.1
```

## 4. 自动发版流水线说明

`.github/workflows/release.yml` 在推送 `v*.*.*` 标签时自动完成：

1. 校验 `plugin.json` 合法性及必填插件文件存在。
2. 校验 `plugin.json` 的 `version` 与 Git Tag 一致（去掉前缀 `v`）。
3. 校验 `skills/codex-coder/scripts/run_codex.ps1` 的 PowerShell 语法。
4. 生成纯净发行包 `codex-coder-<tag>.zip`（排除 `.git`、`.github`、`.gitattributes`、`.gitignore`、`*.log`、`_tmp`）。
5. 使用 `gh release create` 生成包含中英双语头部说明的 Release（并附带自动生成的变更记录）以及纯净压缩包。

如需为某次发版编写定制的双语 Release Notes，可在发布后通过 `gh release edit vX.Y.Z --notes-file notes.md` 更新（模板见下）：

```markdown
## 中文说明
- 新增 / 优化：...
- 修复：...

## English Notes
- Added / Improved: ...
- Fixed: ...
```
