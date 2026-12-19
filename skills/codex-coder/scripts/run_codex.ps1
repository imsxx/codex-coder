#requires -Version 7.0
<#
.SYNOPSIS
    Silent PowerShell 7 wrapper for non-interactive `codex exec` and `codex exec resume`.
.DESCRIPTION
    Redirects noisy Codex JSONL event streams and stderr to %TEMP%\codex-coder-runs\<runId>\
    and outputs only a compact verification report to stdout to avoid flooding the parent agent's context.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$WorkDir,

    [string]$PromptFile,
    [string]$Prompt,
    [string]$SessionId,
    [string]$VerifyCmd,
    [string]$Model,

    [ValidateSet("", "none", "low", "medium", "high", "max", "ultra")]
    [string]$ReasoningEffort = "",

    [ValidateSet("read-only", "workspace-write", "danger-full-access")]
    [string]$SandboxMode = "danger-full-access",

    [string]$TaskLabel = "",
    [switch]$UseWorktree,

    [switch]$BypassSandbox
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $false

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = $utf8NoBom
[Console]::OutputEncoding = $utf8NoBom
$OutputEncoding = $utf8NoBom

function Get-TailLines {
    param(
        [string]$Path,
        [int]$Count = 30
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        return @()
    }
    return @(Get-Content -LiteralPath $Path -Encoding utf8 -Tail $Count -ErrorAction SilentlyContinue)
}

function Extract-SessionIdFromEvents {
    param(
        [string]$EventsPath,
        [string]$FallbackSessionId
    )
    if (Test-Path -LiteralPath $EventsPath) {
        foreach ($line in [System.IO.File]::ReadLines($EventsPath, $utf8NoBom)) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            $obj = $null
            try {
                $obj = $line | ConvertFrom-Json -ErrorAction Stop
            } catch {
                continue
            }
            if ($null -eq $obj) { continue }
            foreach ($prop in @("thread_id", "session_id", "conversation_id")) {
                $val = $obj.PSObject.Properties[$prop]?.Value
                if (-not [string]::IsNullOrWhiteSpace([string]$val)) {
                    return [string]$val
                }
            }
            $threadId = $obj.PSObject.Properties["thread"]?.Value?.PSObject.Properties["id"]?.Value
            if (-not [string]::IsNullOrWhiteSpace([string]$threadId)) {
                return [string]$threadId
            }
            $sessionObjId = $obj.PSObject.Properties["session"]?.Value?.PSObject.Properties["id"]?.Value
            if (-not [string]::IsNullOrWhiteSpace([string]$sessionObjId)) {
                return [string]$sessionObjId
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($FallbackSessionId)) {
        return $FallbackSessionId
    }
    return "UNKNOWN"
}

function Extract-LastMessageFromEvents {
    param([string]$EventsPath)
    if (-not (Test-Path -LiteralPath $EventsPath)) {
        return ""
    }
    $lastText = ""
    foreach ($line in [System.IO.File]::ReadLines($EventsPath, $utf8NoBom)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $obj = $null
        try {
            $obj = $line | ConvertFrom-Json -ErrorAction Stop
        } catch {
            continue
        }
        if ($null -eq $obj) { continue }
        $item = $obj.PSObject.Properties["item"]?.Value
        if ($null -ne $item) {
            $itemType = [string]($item.PSObject.Properties["type"]?.Value)
            $itemText = [string]($item.PSObject.Properties["text"]?.Value)
            if ($itemType -in @("agent_message", "assistant_message", "message") -and -not [string]::IsNullOrWhiteSpace($itemText)) {
                $lastText = $itemText
            }
        }
        $msg = [string]($obj.PSObject.Properties["last_agent_message"]?.Value)
        if (-not [string]::IsNullOrWhiteSpace($msg)) {
            $lastText = $msg
        }
    }
    return $lastText
}

function Truncate-Text {
    param(
        [string]$Text,
        [int]$MaxChars = 2000,
        [string]$LogDir
    )
    if ([string]::IsNullOrWhiteSpace($Text)) {
        return "(empty)"
    }
    $trimmed = $Text.Trim()
    if ($trimmed.Length -le $MaxChars) {
        return $trimmed
    }
    return $trimmed.Substring(0, $MaxChars) + "`n... [truncated; full output saved in $LogDir]"
}

# Validate WorkDir and mutually exclusive flags
if ($UseWorktree -and -not [string]::IsNullOrWhiteSpace($SessionId)) {
    Write-Error "-UseWorktree cannot be combined with -SessionId. For rework inside an isolated worktree, pass the reported WORKTREE_PATH as -WorkDir without -UseWorktree." -ErrorAction Continue
    exit 2
}
if (-not (Test-Path -LiteralPath $WorkDir -PathType Container)) {
    Write-Error "WorkDir does not exist: $WorkDir" -ErrorAction Continue
    exit 2
}
$resolvedWorkDir = (Resolve-Path -LiteralPath $WorkDir).Path

# Resolve Prompt text
$promptText = ""
if (-not [string]::IsNullOrWhiteSpace($PromptFile)) {
    if (-not (Test-Path -LiteralPath $PromptFile -PathType Leaf)) {
        Write-Error "PromptFile does not exist: $PromptFile" -ErrorAction Continue
        exit 2
    }
    $promptText = [System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $PromptFile).Path, $utf8NoBom)
} elseif (-not [string]::IsNullOrWhiteSpace($Prompt)) {
    $promptText = $Prompt
}

if ([string]::IsNullOrWhiteSpace($promptText)) {
    Write-Error "Either -PromptFile or -Prompt must provide non-empty instructions." -ErrorAction Continue
    exit 2
}

# Ensure codex CLI exists
$codexCmd = Get-Command codex -ErrorAction SilentlyContinue
if ($null -eq $codexCmd) {
    Write-Error "Codex CLI ('codex') was not found in PATH." -ErrorAction Continue
    exit 2
}

# Prepare isolated log directory in %TEMP%
$runsRoot = Join-Path $env:TEMP "codex-coder-runs"
$sanitizedLabel = ""
if (-not [string]::IsNullOrWhiteSpace($TaskLabel)) {
    $sanitizedLabel = ($TaskLabel.Trim() -replace '[^a-zA-Z0-9_-]', '-').Trim('-')
    if ($sanitizedLabel.Length -gt 32) {
        $sanitizedLabel = $sanitizedLabel.Substring(0, 32).TrimEnd('-')
    }
}
$guidShort = [Guid]::NewGuid().ToString("N").Substring(0, 6)
$stamp = Get-Date -Format "yyyyMMdd_HHmmss"
$runId = if ([string]::IsNullOrWhiteSpace($sanitizedLabel)) {
    "{0}_{1}" -f $stamp, $guidShort
} else {
    "{0}_{1}_{2}" -f $stamp, $sanitizedLabel, $guidShort
}

# Optional isolated git worktree for same-repo parallel dispatch
$executionWorkDir = $resolvedWorkDir
$worktreePath = ""
$repoTop = ""
if ($UseWorktree) {
    $gitExe = Get-Command git -ErrorAction SilentlyContinue
    if ($null -eq $gitExe) {
        Write-Error "-UseWorktree requires 'git' in PATH." -ErrorAction Continue
        exit 2
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $topOutput = (& git -C $resolvedWorkDir rev-parse --show-toplevel 2>$null)
    $topExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($topExit -ne 0 -or [string]::IsNullOrWhiteSpace(($topOutput -join "").Trim())) {
        Write-Error "-UseWorktree requires WorkDir to be inside a git repository: $resolvedWorkDir" -ErrorAction Continue
        exit 2
    }
    $repoTop = (Resolve-Path -LiteralPath ($topOutput -join "`n").Trim()).Path
    $subPath = [System.IO.Path]::GetRelativePath($repoTop, $resolvedWorkDir)
    if ($subPath -eq ".") {
        $subPath = ""
    }
    $worktreeRoot = Join-Path $env:TEMP "codex-coder-worktrees"
    New-Item -ItemType Directory -Path $worktreeRoot -Force | Out-Null
    $worktreePath = Join-Path $worktreeRoot $runId
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $wtOutput = (& git -C $repoTop worktree add --detach $worktreePath HEAD 2>&1)
    $wtExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($wtExit -ne 0 -or -not (Test-Path -LiteralPath $worktreePath -PathType Container)) {
        Write-Error ("Failed to create isolated git worktree at {0}: {1}" -f $worktreePath, ($wtOutput -join "`n")) -ErrorAction Continue
        exit 2
    }
    $executionWorkDir = if ([string]::IsNullOrWhiteSpace($subPath)) { $worktreePath } else { Join-Path $worktreePath $subPath }
}

$logDir = Join-Path $runsRoot $runId
New-Item -ItemType Directory -Path $logDir -Force | Out-Null

$eventsPath = Join-Path $logDir "events.jsonl"
$stderrPath = Join-Path $logDir "stderr.log"
$lastMsgPath = Join-Path $logDir "last_message.txt"
$verifyPath = Join-Path $logDir "verify.log"

# Build CLI arguments matching codex-cli 0.171.0 contract
$codexArgs = [System.Collections.Generic.List[string]]::new()
$isResume = -not [string]::IsNullOrWhiteSpace($SessionId)

if ($isResume) {
    $codexArgs.Add("exec")
    $codexArgs.Add("resume")
    $codexArgs.Add("--json")
    $codexArgs.Add("--skip-git-repo-check")
    $codexArgs.Add("-o")
    $codexArgs.Add($lastMsgPath)
    if ($BypassSandbox) {
        $codexArgs.Add("--dangerously-bypass-approvals-and-sandbox")
    } else {
        $codexArgs.Add("-c")
        $codexArgs.Add('approval_policy="never"')
        $codexArgs.Add("-c")
        $codexArgs.Add(('sandbox_mode="{0}"' -f $SandboxMode))
    }
    if (-not [string]::IsNullOrWhiteSpace($Model)) {
        $codexArgs.Add("-m")
        $codexArgs.Add($Model)
    }
    if (-not [string]::IsNullOrWhiteSpace($ReasoningEffort)) {
        $codexArgs.Add("-c")
        $codexArgs.Add(('model_reasoning_effort="{0}"' -f $ReasoningEffort))
    }
    $codexArgs.Add($SessionId)
    $codexArgs.Add("-")
} else {
    $codexArgs.Add("exec")
    $codexArgs.Add("--json")
    $codexArgs.Add("--color")
    $codexArgs.Add("never")
    $codexArgs.Add("--skip-git-repo-check")
    $codexArgs.Add("-C")
    $codexArgs.Add($executionWorkDir)
    $codexArgs.Add("-o")
    $codexArgs.Add($lastMsgPath)
    if ($BypassSandbox) {
        $codexArgs.Add("--dangerously-bypass-approvals-and-sandbox")
    } else {
        $codexArgs.Add("-c")
        $codexArgs.Add('approval_policy="never"')
        $codexArgs.Add("-s")
        $codexArgs.Add($SandboxMode)
    }
    if (-not [string]::IsNullOrWhiteSpace($Model)) {
        $codexArgs.Add("-m")
        $codexArgs.Add($Model)
    }
    if (-not [string]::IsNullOrWhiteSpace($ReasoningEffort)) {
        $codexArgs.Add("-c")
        $codexArgs.Add(('model_reasoning_effort="{0}"' -f $ReasoningEffort))
    }
    $codexArgs.Add("-")
}

$codexExitCode = 1
$gitSummaryLines = @()
$verifyRan = $false
$verifyExitCode = $null
$verifyTail = @()

Push-Location -LiteralPath $executionWorkDir
try {
    $promptText | & codex @codexArgs 1> $eventsPath 2> $stderrPath
    $codexExitCode = $LASTEXITCODE

    # Collect Git status and diff summary without printing file contents
    $gitCmd = Get-Command git -ErrorAction SilentlyContinue
    if ($null -ne $gitCmd) {
        $inRepo = (& git rev-parse --is-inside-work-tree 2>$null)
        if ($LASTEXITCODE -eq 0 -and "$inRepo".Trim() -eq "true") {
            $statusLines = @(& git status --short 2>$null)
            $diffStatLines = @(& git diff --stat 2>$null)
            $combined = @()
            if ($statusLines.Count -gt 0) {
                $combined += $statusLines
            } else {
                $combined += "(working tree clean)"
            }
            if ($diffStatLines.Count -gt 0) {
                $combined += ""
                $combined += $diffStatLines
            }
            if ($combined.Count -gt 60) {
                $gitSummaryLines = @($combined[0..59]) + @("... [truncated; $($combined.Count - 60) more lines]")
            } else {
                $gitSummaryLines = $combined
            }
        } else {
            $gitSummaryLines = @("(not a git repository)")
        }
    } else {
        $gitSummaryLines = @("(git not available)")
    }

    # Run optional verification command only if Codex succeeded
    if (-not [string]::IsNullOrWhiteSpace($VerifyCmd) -and $codexExitCode -eq 0) {
        $verifyRan = $true
        & pwsh -NoProfile -Command $VerifyCmd 1> $verifyPath 2>&1
        $verifyExitCode = $LASTEXITCODE
        if ($verifyExitCode -ne 0) {
            $verifyTail = Get-TailLines -Path $verifyPath -Count 40
        }
    }
} finally {
    Pop-Location
}

$extractedSessionId = Extract-SessionIdFromEvents -EventsPath $eventsPath -FallbackSessionId $SessionId

$lastMessageRaw = ""
if (Test-Path -LiteralPath $lastMsgPath) {
    $lastMessageRaw = [System.IO.File]::ReadAllText($lastMsgPath, $utf8NoBom)
}
if ([string]::IsNullOrWhiteSpace($lastMessageRaw)) {
    $lastMessageRaw = Extract-LastMessageFromEvents -EventsPath $eventsPath
}
if ([string]::IsNullOrWhiteSpace($lastMessageRaw) -and $codexExitCode -ne 0) {
    $stderrTail = Get-TailLines -Path $stderrPath -Count 25
    if ($stderrTail.Count -gt 0) {
        $lastMessageRaw = "[stderr tail]`n" + ($stderrTail -join "`n")
    }
}
$lastMessageDisplay = Truncate-Text -Text $lastMessageRaw -MaxChars 2000 -LogDir $logDir

$overallOk = ($codexExitCode -eq 0) -and ((-not $verifyRan) -or ($verifyExitCode -eq 0))
$statusLabel = if ($overallOk) { "SUCCESS" } else { "FAILED" }
$effortLabel = if ([string]::IsNullOrWhiteSpace($ReasoningEffort)) { "default (config.toml)" } else { $ReasoningEffort }
$taskLabelDisplay = if ([string]::IsNullOrWhiteSpace($TaskLabel)) { "(unlabeled)" } else { $TaskLabel.Trim() }

# Print compact report only
Write-Output "=== CODEX RUN REPORT ==="
Write-Output "STATUS: $statusLabel"
Write-Output "TASK_LABEL: $taskLabelDisplay"
Write-Output "CODEX_EXIT_CODE: $codexExitCode"
Write-Output "SESSION_ID: $extractedSessionId"
Write-Output "REASONING_EFFORT: $effortLabel"
Write-Output "WORK_DIR: $executionWorkDir"
if ($UseWorktree) {
    Write-Output "WORKTREE_PATH: $worktreePath"
    Write-Output "SOURCE_REPO: $repoTop"
}
Write-Output "LOG_DIR: $logDir"
Write-Output ""
Write-Output "--- LAST MESSAGE ---"
Write-Output $lastMessageDisplay
Write-Output ""
Write-Output "--- GIT STATUS & DIFF STAT ---"
foreach ($gLine in $gitSummaryLines) {
    Write-Output $gLine
}
Write-Output ""
Write-Output "--- VERIFY RESULT ---"
if ([string]::IsNullOrWhiteSpace($VerifyCmd)) {
    Write-Output "VERIFY_CMD: (none)"
} elseif (-not $verifyRan) {
    Write-Output "VERIFY_CMD: $VerifyCmd"
    Write-Output "VERIFY_EXIT_CODE: SKIPPED (codex failed)"
} else {
    $vLabel = if ($verifyExitCode -eq 0) { "PASS" } else { "FAIL" }
    Write-Output "VERIFY_CMD: $VerifyCmd"
    Write-Output "VERIFY_EXIT_CODE: $verifyExitCode ($vLabel)"
    if ($verifyTail.Count -gt 0) {
        Write-Output "[verify failure tail (last 40 lines)]"
        foreach ($vLine in $verifyTail) {
            Write-Output $vLine
        }
    }
}
Write-Output "========================"

if (-not $overallOk) {
    exit 1
}
exit 0
