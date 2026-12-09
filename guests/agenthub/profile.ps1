# AgentHub pwsh profile. Managed from the HomeLab repo (guests/agenthub/profile.ps1);
# deploy-module.ps1 overwrites ~/agenthub/profile.ps1, so make changes in the repo.
# The real profile (~/.config/powershell/Microsoft.PowerShell_profile.ps1) dot-sources this.

$localBin = Join-Path $HOME '.local/bin'
if (($env:PATH -split ':') -notcontains $localBin) { $env:PATH = "${localBin}:$env:PATH" }

$agentModules = Join-Path $HOME 'agenthub/modules'
if (($env:PSModulePath -split ':') -notcontains $agentModules) {
    $env:PSModulePath = "${agentModules}:$env:PSModulePath"
}

Remove-Variable localBin, agentModules
