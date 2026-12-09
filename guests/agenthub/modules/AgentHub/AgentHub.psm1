#Requires -Version 7.2
# AgentHub: run the official AI CLIs (codex, claude, agy) non-interactively from PowerShell.
#
# Only the vendors' own CLIs ever touch the subscription sign-ins. This module starts those
# CLIs as child processes and parses their JSON output; it never reads or forwards tokens.

Set-StrictMode -Version Latest

$script:DefaultWorkDir = Join-Path $HOME 'agenthub/workspace'
$script:LocalBin       = Join-Path $HOME '.local/bin'

function Get-AgentLogDir {
    if ($env:AGENTHUB_LOG_DIR) { return $env:AGENTHUB_LOG_DIR }
    Join-Path $HOME 'agenthub/logs'
}

function Resolve-AgentCli {
    param([Parameter(Mandatory)][string]$Name)
    $cmd = Get-Command $Name -CommandType Application -ErrorAction Ignore | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    # Non-login shells (plain `ssh host pwsh`) don't have ~/.local/bin on PATH.
    $fallback = Join-Path $script:LocalBin $Name
    if (Test-Path $fallback) { return $fallback }
    throw "Cannot find the '$Name' CLI on PATH or in $($script:LocalBin)."
}

function Invoke-AgentProcess {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string[]]$ArgumentList,
        [Parameter(Mandatory)][string]$WorkingDirectory,
        [Parameter(Mandatory)][int]$TimeoutSec
    )
    $psi = [System.Diagnostics.ProcessStartInfo]::new($FilePath)
    # ArgumentList passes each argument verbatim: no shell, no quoting problems.
    foreach ($a in $ArgumentList) { $psi.ArgumentList.Add($a) }
    $psi.WorkingDirectory       = $WorkingDirectory
    $psi.UseShellExecute        = $false
    $psi.RedirectStandardInput  = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding  = [System.Text.Encoding]::UTF8
    $path = $psi.Environment['PATH']
    if (($path -split ':') -notcontains $script:LocalBin) {
        $psi.Environment['PATH'] = "$($script:LocalBin):$path"
    }

    $sw   = [System.Diagnostics.Stopwatch]::StartNew()
    $proc = [System.Diagnostics.Process]::Start($psi)
    try {
        # Close stdin at once: codex/claude would otherwise wait for piped input.
        $proc.StandardInput.Close()
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $waitMs  = if ($TimeoutSec -gt 0) { $TimeoutSec * 1000 } else { -1 }
        $timedOut = -not $proc.WaitForExit($waitMs)
        if ($timedOut) { $proc.Kill($true) }
        $proc.WaitForExit()   # also lets the async readers finish
        $sw.Stop()
        [pscustomobject]@{
            StdOut   = $outTask.GetAwaiter().GetResult()
            StdErr   = $errTask.GetAwaiter().GetResult()
            ExitCode = if ($timedOut) { $null } else { $proc.ExitCode }
            TimedOut = $timedOut
            Elapsed  = $sw.Elapsed
        }
    }
    finally {
        # Ctrl+C or an exception: don't leave an agent running in the background.
        if (-not $proc.HasExited) { try { $proc.Kill($true) } catch { } }
        $proc.Dispose()
    }
}

function Write-AgentLog {
    param([Parameter(Mandatory)]$Result)
    $dir = Get-AgentLogDir
    try {
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $file = Join-Path $dir ("agenthub-{0:yyyy-MM-dd}.jsonl" -f $Result.StartTime)
        $line = [ordered]@{
            time        = $Result.StartTime.ToString('o')
            agent       = $Result.Agent
            success     = $Result.Success
            exitCode    = $Result.ExitCode
            durationSec = $Result.DurationSec
            sessionId   = $Result.SessionId
            workDir     = $Result.WorkingDirectory
            prompt      = $Result.Prompt
            response    = $Result.Response
            error       = $Result.Error
        } | ConvertTo-Json -Compress -Depth 4
        # Invoke-Agent runs agents in parallel, so retry if another thread holds the file.
        for ($i = 0; $i -lt 10; $i++) {
            try { [System.IO.File]::AppendAllText($file, $line + "`n"); return }
            catch [System.IO.IOException] { Start-Sleep -Milliseconds 50 }
        }
        Write-Warning "AgentHub: could not write to $file"
    }
    catch {
        Write-Warning "AgentHub: logging failed: $_"
    }
}

function Invoke-AgentRun {
    param(
        [Parameter(Mandatory)][string]$Agent,
        [Parameter(Mandatory)][string]$Prompt,
        [Parameter(Mandatory)][string[]]$ArgumentList,
        [Parameter(Mandatory)][string[]]$PromptArgument,
        [Parameter(Mandatory)][string]$WorkingDirectory,
        [Parameter(Mandatory)][int]$TimeoutSec,
        [Parameter(Mandatory)][scriptblock]$Parser,
        [switch]$NoLog
    )
    if ($WorkingDirectory -eq $script:DefaultWorkDir -and -not (Test-Path $WorkingDirectory)) {
        New-Item -ItemType Directory -Path $WorkingDirectory -Force | Out-Null
    }
    $workDir = (Resolve-Path -LiteralPath $WorkingDirectory -ErrorAction Stop).ProviderPath
    $cli     = Resolve-AgentCli $Agent
    $start   = Get-Date

    # Each wrapper decides how the prompt is passed (after `--`, or as -p=...), so a prompt
    # that starts with '-' is never read as a flag.
    $argv = @($ArgumentList) + @($PromptArgument)
    $run  = Invoke-AgentProcess -FilePath $cli -ArgumentList $argv -WorkingDirectory $workDir -TimeoutSec $TimeoutSec

    $parsed     = $null
    $parseError = $null
    if (-not $run.TimedOut) {
        try { $parsed = & $Parser $run.StdOut }
        catch { $parseError = "Could not parse $Agent output: $($_.Exception.Message)" }
    }

    $success = (-not $run.TimedOut) -and $run.ExitCode -eq 0 -and $parsed -and $parsed.Success
    $errMsg  = $null
    if ($run.TimedOut) {
        $errMsg = "Timed out after $TimeoutSec s"
    }
    elseif (-not $success) {
        $stderrTail = ($run.StdErr.Trim() -split "`n" | Select-Object -Last 5) -join "`n"
        $errMsg = if ($parsed -and $parsed.Error) { $parsed.Error }
                  elseif ($run.ExitCode -ne 0 -and $stderrTail) { $stderrTail }
                  elseif ($parseError) { $parseError }
                  elseif ($stderrTail) { $stderrTail }
                  else { "$Agent exited with code $($run.ExitCode)" }
    }

    $result = [pscustomobject]@{
        PSTypeName       = 'AgentHub.Result'
        Agent            = $Agent
        Success          = [bool]$success
        DurationSec      = [math]::Round($run.Elapsed.TotalSeconds, 1)
        Response         = if ($parsed) { $parsed.Response } else { $run.StdOut }
        Error            = $errMsg
        ExitCode         = $run.ExitCode
        SessionId        = if ($parsed) { $parsed.SessionId } else { $null }
        Prompt           = $Prompt
        WorkingDirectory = $workDir
        StartTime        = $start
        StdErr           = $run.StdErr
        Raw              = if ($parsed) { $parsed.Raw } else { $null }
    }
    if (-not $NoLog) { Write-AgentLog $result }
    if (-not $result.Success) { Write-Warning "$Agent failed: $errMsg" }
    $result
}

function Invoke-Codex {
    <#
    .SYNOPSIS
    Runs a prompt through `codex exec` and returns an AgentHub.Result.
    .DESCRIPTION
    Read-only sandbox by default; -AllowEdits switches to `--sandbox workspace-write`.
    .EXAMPLE
    Invoke-Codex 'Summarise the README in this folder' -WorkingDirectory ~/src/project
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline)][string]$Prompt,
        [string]$WorkingDirectory = $script:DefaultWorkDir,
        [string]$Model,
        [switch]$AllowEdits,
        [int]$TimeoutSec = 600,
        [string[]]$ExtraArgs,
        [switch]$NoLog
    )
    process {
        $a = @('exec', '--json', '--skip-git-repo-check',
               '--sandbox', $(if ($AllowEdits) { 'workspace-write' } else { 'read-only' }))
        if ($Model)     { $a += @('--model', $Model) }
        if ($ExtraArgs) { $a += $ExtraArgs }
        $parser = {
            param($out)
            $events = foreach ($l in ($out -split "`n")) {
                if ($l.TrimStart().StartsWith('{')) { try { $l | ConvertFrom-Json } catch { } }
            }
            if (-not $events) { throw 'no JSON events on stdout' }
            $types    = @($events | ForEach-Object type)
            $thread   = $events | Where-Object type -eq 'thread.started' | Select-Object -First 1
            $messages = @($events | Where-Object { $_.type -eq 'item.completed' -and $_.item.type -eq 'agent_message' })
            $failure  = $events | Where-Object { $_.type -in 'turn.failed', 'error' } | Select-Object -Last 1
            $failText = if ($failure) {
                if ($failure.PSObject.Properties['error'] -and $failure.error) { $failure.error.message }
                elseif ($failure.PSObject.Properties['message']) { $failure.message }
                else { $failure | ConvertTo-Json -Compress -Depth 4 }
            }
            @{
                Response  = if ($messages) { $messages[-1].item.text } else { $null }
                SessionId = if ($thread) { $thread.thread_id } else { $null }
                Success   = ($types -contains 'turn.completed') -and -not $failure
                Error     = $failText
                Raw       = $events
            }
        }
        Invoke-AgentRun -Agent codex -Prompt $Prompt -ArgumentList $a -PromptArgument @('--', $Prompt) -WorkingDirectory $WorkingDirectory `
            -TimeoutSec $TimeoutSec -Parser $parser -NoLog:$NoLog
    }
}

function Invoke-Claude {
    <#
    .SYNOPSIS
    Runs a prompt through `claude -p` and returns an AgentHub.Result.
    .DESCRIPTION
    Default permission mode (tools that need approval are refused in print mode);
    -AllowEdits passes `--permission-mode acceptEdits`.
    .EXAMPLE
    'Explain what this script does' | Invoke-Claude -WorkingDirectory ~/src/project
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline)][string]$Prompt,
        [string]$WorkingDirectory = $script:DefaultWorkDir,
        [string]$Model,
        [switch]$AllowEdits,
        [int]$TimeoutSec = 600,
        [string[]]$ExtraArgs,
        [switch]$NoLog
    )
    process {
        $a = @('-p', '--output-format', 'json')
        if ($Model)      { $a += @('--model', $Model) }
        if ($AllowEdits) { $a += @('--permission-mode', 'acceptEdits') }
        if ($ExtraArgs)  { $a += $ExtraArgs }
        $parser = {
            param($out)
            $j = $out | ConvertFrom-Json
            @{
                Response  = $j.result
                SessionId = $j.session_id
                Success   = -not $j.is_error
                Error     = if ($j.is_error) { "$($j.result)" } else { $null }
                Raw       = $j
            }
        }
        Invoke-AgentRun -Agent claude -Prompt $Prompt -ArgumentList $a -PromptArgument @('--', $Prompt) -WorkingDirectory $WorkingDirectory `
            -TimeoutSec $TimeoutSec -Parser $parser -NoLog:$NoLog
    }
}

function Invoke-Agy {
    <#
    .SYNOPSIS
    Runs a prompt through Antigravity's `agy -p` and returns an AgentHub.Result.
    .DESCRIPTION
    WARNING: agy has no read-only print mode. Its default mode can already edit files in the
    working directory (`--mode plan` writes a plan instead of answering), so treat every
    Invoke-Agy call as able to write. -AllowEdits passes `--mode accept-edits`.
    .EXAMPLE
    Invoke-Agy 'List three risks in this plan' -WorkingDirectory ~/notes
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline)][string]$Prompt,
        [string]$WorkingDirectory = $script:DefaultWorkDir,
        [string]$Model,
        [switch]$AllowEdits,
        [int]$TimeoutSec = 600,
        [string[]]$ExtraArgs,
        [switch]$NoLog
    )
    process {
        $a = @('--output-format', 'json')
        if ($Model)      { $a += @('--model', $Model) }
        if ($AllowEdits) { $a += @('--mode', 'accept-edits') }
        if ($ExtraArgs)  { $a += $ExtraArgs }
        $parser = {
            param($out)
            $j = $out | ConvertFrom-Json
            $ok = $j.status -eq 'SUCCESS'
            @{
                Response  = if ($j.PSObject.Properties['response'] -and $j.response) { $j.response.TrimEnd() } else { $null }
                SessionId = $j.conversation_id
                Success   = $ok
                Error     = if ($ok) { $null }
                            elseif ($j.PSObject.Properties['error'] -and $j.error) { ($j.error -split "`n")[0] }
                            else { "status $($j.status)" }
                Raw       = $j
            }
        }
        # agy's -p takes the prompt as its value; the attached form keeps a leading '-' safe.
        Invoke-AgentRun -Agent agy -Prompt $Prompt -ArgumentList $a -PromptArgument @("-p=$Prompt") -WorkingDirectory $WorkingDirectory `
            -TimeoutSec $TimeoutSec -Parser $parser -NoLog:$NoLog
    }
}

function Invoke-Agent {
    <#
    .SYNOPSIS
    Runs the same prompt through several agents in parallel.
    .DESCRIPTION
    Returns one AgentHub.Result per agent. Avoid -AllowEdits with several agents in the same
    folder: they would edit the same files at the same time. agy can edit even without
    -AllowEdits (see Get-Help Invoke-Agy).
    .EXAMPLE
    Invoke-Agent 'What is the capital of Australia?' | Format-Table Agent, Success, DurationSec, Response
    .EXAMPLE
    Invoke-Agent 'Review this diff' -Agent claude, codex -WorkingDirectory ~/src/project
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline)][string]$Prompt,
        [ValidateSet('codex', 'claude', 'agy')][string[]]$Agent = @('codex', 'claude', 'agy'),
        [string]$WorkingDirectory = $script:DefaultWorkDir,
        [switch]$AllowEdits,
        [int]$TimeoutSec = 600,
        [switch]$NoLog
    )
    process {
        $manifest = Join-Path $PSScriptRoot 'AgentHub.psd1'
        $Agent | Select-Object -Unique | ForEach-Object -ThrottleLimit 3 -Parallel {
            Import-Module $using:manifest
            $p = @{
                Prompt           = $using:Prompt
                WorkingDirectory = $using:WorkingDirectory
                AllowEdits       = $using:AllowEdits
                TimeoutSec       = $using:TimeoutSec
                NoLog            = $using:NoLog
            }
            switch ($_) {
                'codex'  { Invoke-Codex @p }
                'claude' { Invoke-Claude @p }
                'agy'    { Invoke-Agy @p }
            }
        }
    }
}

Update-TypeData -TypeName AgentHub.Result -DefaultDisplayPropertySet Agent, Success, DurationSec, Response -Force

Export-ModuleMember -Function Invoke-Codex, Invoke-Claude, Invoke-Agy, Invoke-Agent
