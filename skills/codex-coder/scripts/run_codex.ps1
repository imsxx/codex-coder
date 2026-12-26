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

    [ValidateRange(5, 300)]
    [int]$CompletionGraceSeconds = 15,

    [switch]$BypassSandbox
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $false

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = $utf8NoBom
[Console]::OutputEncoding = $utf8NoBom
$OutputEncoding = $utf8NoBom

function Resolve-CodexInvocation {
    param([System.Management.Automation.CommandInfo]$CommandInfo)

    $source = $CommandInfo.Source
    if ($IsWindows -and -not [string]::IsNullOrWhiteSpace($source)) {
        $ext = [System.IO.Path]::GetExtension($source).ToLowerInvariant()
        if ($ext -in @(".ps1", ".cmd", ".bat")) {
            $baseDir = Split-Path -Path $source -Parent
            $jsEntry = Join-Path $baseDir "node_modules\@openai\codex\bin\codex.js"
            if (Test-Path -LiteralPath $jsEntry -PathType Leaf) {
                $localNode = Join-Path $baseDir "node.exe"
                $nodeExe = if (Test-Path -LiteralPath $localNode -PathType Leaf) {
                    $localNode
                } else {
                    (Get-Command node.exe -ErrorAction SilentlyContinue)?.Source
                }
                if (-not [string]::IsNullOrWhiteSpace($nodeExe)) {
                    return @{
                        FileName   = $nodeExe
                        PrefixArgs = @($jsEntry)
                    }
                }
            }
            if ($ext -eq ".ps1") {
                $pwshExe = (Get-Process -Id $PID).Path
                return @{
                    FileName   = $pwshExe
                    PrefixArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $source)
                }
            }
            return @{
                FileName   = "cmd.exe"
                PrefixArgs = @("/d", "/c", $source)
            }
        }
    }

    return @{
        FileName   = $source
        PrefixArgs = @()
    }
}

function Invoke-HiddenProcess {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FileName,

        [string[]]$Arguments = @(),

        [Parameter(Mandatory = $true)]
        [string]$WorkingDirectory,

        [string]$StdinText = $null,
        [string]$StdoutPath = $null,
        [string]$StderrPath = $null,
        [string]$CompletionMarkerPath = $null,
        [int]$CompletionGraceSeconds = 0,
        [switch]$MergeStderrToStdout
    )

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $FileName
    $psi.WorkingDirectory = $WorkingDirectory
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = ($null -ne $StdinText)
    foreach ($arg in $Arguments) {
        [void]$psi.ArgumentList.Add([string]$arg)
    }

    $proc = [System.Diagnostics.Process]::new()
    $proc.StartInfo = $psi

    $stdoutStream = $null
    $stderrStream = $null
    $stdoutMem = $null
    $stderrMem = $null
    try {
        if (-not $proc.Start()) {
            throw "Failed to start process: $FileName"
        }

        if ($null -ne $StdinText) {
            $stdinWriter = [System.IO.StreamWriter]::new($proc.StandardInput.BaseStream, $utf8NoBom, 4096, $false)
            try {
                $stdinWriter.Write($StdinText)
                $stdinWriter.Flush()
            } finally {
                $stdinWriter.Dispose()
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($StdoutPath)) {
            $stdoutStream = [System.IO.File]::Open($StdoutPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read)
            $stdoutTask = $proc.StandardOutput.BaseStream.CopyToAsync($stdoutStream)
        } else {
            $stdoutMem = [System.IO.MemoryStream]::new()
            $stdoutTask = $proc.StandardOutput.BaseStream.CopyToAsync($stdoutMem)
        }

        if ($MergeStderrToStdout) {
            $stderrMem = [System.IO.MemoryStream]::new()
            $stderrTask = $proc.StandardError.BaseStream.CopyToAsync($stderrMem)
        } elseif (-not [string]::IsNullOrWhiteSpace($StderrPath)) {
            $stderrStream = [System.IO.File]::Open($StderrPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read)
            $stderrTask = $proc.StandardError.BaseStream.CopyToAsync($stderrStream)
        } else {
            $stderrMem = [System.IO.MemoryStream]::new()
            $stderrTask = $proc.StandardError.BaseStream.CopyToAsync($stderrMem)
        }

        $forcedAfterCompletion = $false
        if (-not [string]::IsNullOrWhiteSpace($CompletionMarkerPath) -and $CompletionGraceSeconds -gt 0) {
            $markerSeenUtc = $null
            while (-not $proc.WaitForExit(1000)) {
                if (Test-Path -LiteralPath $CompletionMarkerPath -PathType Leaf) {
                    $markerInfo = Get-Item -LiteralPath $CompletionMarkerPath -ErrorAction SilentlyContinue
                    if ($null -ne $markerInfo -and $markerInfo.Length -gt 0) {
                        $latestActivityUtc = $markerInfo.LastWriteTimeUtc
                        if (-not [string]::IsNullOrWhiteSpace($StdoutPath) -and (Test-Path -LiteralPath $StdoutPath -PathType Leaf)) {
                            $outInfo = Get-Item -LiteralPath $StdoutPath -ErrorAction SilentlyContinue
                            if ($null -ne $outInfo -and $outInfo.LastWriteTimeUtc -gt $latestActivityUtc) {
                                $latestActivityUtc = $outInfo.LastWriteTimeUtc
                            }
                        }
                        if ($null -eq $markerSeenUtc) {
                            $markerSeenUtc = [DateTime]::UtcNow
                        }
                        $idleSince = if ($latestActivityUtc -gt $markerSeenUtc) { $latestActivityUtc } else { $markerSeenUtc }
                        if (([DateTime]::UtcNow - $idleSince).TotalSeconds -ge $CompletionGraceSeconds) {
                            try {
                                $proc.Kill($true)
                            } catch {
                                try { $proc.Kill() } catch {}
                            }
                            [void]$proc.WaitForExit(5000)
                            $forcedAfterCompletion = $true
                            break
                        }
                    }
                }
            }
        } else {
            $proc.WaitForExit()
        }

        if ($forcedAfterCompletion) {
            try {
                [void][System.Threading.Tasks.Task]::WaitAll(@($stdoutTask, $stderrTask), 3000)
            } catch {
                # Ignore stream cancellation after forced tree termination
            }
        } else {
            [System.Threading.Tasks.Task]::WaitAll(@($stdoutTask, $stderrTask))
        }

        if ($MergeStderrToStdout -and $null -ne $stderrMem -and $stderrMem.Length -gt 0) {
            $stderrBytes = $stderrMem.ToArray()
            if ($null -ne $stdoutStream) {
                $stdoutStream.Write($stderrBytes, 0, $stderrBytes.Length)
                $stdoutStream.Flush()
            } elseif ($null -ne $stdoutMem) {
                $stdoutMem.Write($stderrBytes, 0, $stderrBytes.Length)
            }
        }

        $stdoutText = if ($null -ne $stdoutMem) { $utf8NoBom.GetString($stdoutMem.ToArray()) } else { "" }
        $stderrText = if ($null -ne $stderrMem) { $utf8NoBom.GetString($stderrMem.ToArray()) } else { "" }
        $finalExitCode = if ($forcedAfterCompletion) { 0 } else { $proc.ExitCode }
        return @{
            ExitCode              = $finalExitCode
            Stdout                = $stdoutText
            Stderr                = $stderrText
            ForcedAfterCompletion = $forcedAfterCompletion
        }
    } finally {
        if ($null -ne $stdoutStream) { $stdoutStream.Dispose() }
        if ($null -ne $stderrStream) { $stderrStream.Dispose() }
        if ($null -ne $stdoutMem) { $stdoutMem.Dispose() }
        if ($null -ne $stderrMem) { $stderrMem.Dispose() }
        $proc.Dispose()
    }
}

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
    $topRes = Invoke-HiddenProcess -FileName $gitExe.Source -Arguments @("-C", $resolvedWorkDir, "rev-parse", "--show-toplevel") -WorkingDirectory $resolvedWorkDir
    if ($topRes.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($topRes.Stdout.Trim())) {
        Write-Error "-UseWorktree requires WorkDir to be inside a git repository: $resolvedWorkDir" -ErrorAction Continue
        exit 2
    }
    $repoTop = (Resolve-Path -LiteralPath $topRes.Stdout.Trim()).Path
    $subPath = [System.IO.Path]::GetRelativePath($repoTop, $resolvedWorkDir)
    if ($subPath -eq ".") {
        $subPath = ""
    }
    $worktreeRoot = Join-Path $env:TEMP "codex-coder-worktrees"
    New-Item -ItemType Directory -Path $worktreeRoot -Force | Out-Null
    $worktreePath = Join-Path $worktreeRoot $runId
    $wtRes = Invoke-HiddenProcess -FileName $gitExe.Source -Arguments @("-C", $repoTop, "worktree", "add", "--detach", $worktreePath, "HEAD") -WorkingDirectory $repoTop -MergeStderrToStdout
    if ($wtRes.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $worktreePath -PathType Container)) {
        Write-Error ("Failed to create isolated git worktree at {0}: {1}" -f $worktreePath, $wtRes.Stdout.Trim()) -ErrorAction Continue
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
$codexForcedExit = $false
$gitSummaryLines = @()
$verifyRan = $false
$verifyExitCode = $null
$verifyTail = @()
$codexInvoke = Resolve-CodexInvocation -CommandInfo $codexCmd
$pwshExe = (Get-Process -Id $PID).Path

Push-Location -LiteralPath $executionWorkDir
try {
    $allCodexArgs = @($codexInvoke.PrefixArgs) + @($codexArgs.ToArray())
    $codexRes = Invoke-HiddenProcess `
        -FileName $codexInvoke.FileName `
        -Arguments $allCodexArgs `
        -WorkingDirectory $executionWorkDir `
        -StdinText $promptText `
        -StdoutPath $eventsPath `
        -StderrPath $stderrPath `
        -CompletionMarkerPath $lastMsgPath `
        -CompletionGraceSeconds $CompletionGraceSeconds
    $codexExitCode = $codexRes.ExitCode
    $codexForcedExit = [bool]$codexRes.ForcedAfterCompletion

    # Collect Git status and diff summary without printing file contents
    $gitCmd = Get-Command git -ErrorAction SilentlyContinue
    if ($null -ne $gitCmd) {
        $inRepoRes = Invoke-HiddenProcess -FileName $gitCmd.Source -Arguments @("rev-parse", "--is-inside-work-tree") -WorkingDirectory $executionWorkDir
        if ($inRepoRes.ExitCode -eq 0 -and $inRepoRes.Stdout.Trim() -eq "true") {
            $statusRes = Invoke-HiddenProcess -FileName $gitCmd.Source -Arguments @("status", "--short") -WorkingDirectory $executionWorkDir
            $diffRes = Invoke-HiddenProcess -FileName $gitCmd.Source -Arguments @("diff", "--stat") -WorkingDirectory $executionWorkDir
            $statusLines = @($statusRes.Stdout -split "`r?`n" | Where-Object { $_ -ne "" })
            $diffStatLines = @($diffRes.Stdout -split "`r?`n" | Where-Object { $_ -ne "" })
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
        $verifyRes = Invoke-HiddenProcess `
            -FileName $pwshExe `
            -Arguments @("-NoProfile", "-Command", $VerifyCmd) `
            -WorkingDirectory $executionWorkDir `
            -StdoutPath $verifyPath `
            -MergeStderrToStdout
        $verifyExitCode = $verifyRes.ExitCode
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
if ($codexForcedExit) {
    Write-Output "WATCHDOG_NOTE: codex process hung after writing last_message.txt; terminated process tree cleanly after ${CompletionGraceSeconds}s grace period"
}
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
