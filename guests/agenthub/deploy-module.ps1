# Copies the AgentHub PowerShell module and profile from this repo to the AgentHub VM.
# Run from a PC on MGMT or TRUSTED:   .\guests\agenthub\deploy-module.ps1
# Safe to rerun: the module folder is replaced, the profile hook is added only once.
param(
    [string]$Target = 'brendan@10.10.40.10'
)
$ErrorActionPreference = 'Stop'

function Invoke-Native {
    param([string]$What, [scriptblock]$Command)
    & $Command
    if ($LASTEXITCODE -ne 0) { throw "$What failed (exit $LASTEXITCODE)" }
}

$moduleSrc  = Join-Path $PSScriptRoot 'modules/AgentHub'
$profileSrc = Join-Path $PSScriptRoot 'profile.ps1'
$pwshProfile = '~/.config/powershell/Microsoft.PowerShell_profile.ps1'

Invoke-Native 'prepare folders' {
    ssh $Target 'mkdir -p ~/agenthub/modules ~/.config/powershell && rm -rf ~/agenthub/modules/AgentHub'
}
Invoke-Native 'copy module'  { scp -q -r $moduleSrc "${Target}:agenthub/modules/" }
Invoke-Native 'copy profile' { scp -q $profileSrc "${Target}:agenthub/profile.ps1" }
Invoke-Native 'hook profile' {
    ssh $Target "touch $pwshProfile && (grep -qF 'agenthub/profile.ps1' $pwshProfile || echo '. ~/agenthub/profile.ps1' >> $pwshProfile)"
}
Invoke-Native 'check import' {
    ssh $Target "pwsh -NoLogo -Command 'Get-Command -Module AgentHub | Select-Object -ExpandProperty Name'"
}
Write-Host "AgentHub module deployed to $Target."
