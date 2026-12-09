@{
    RootModule        = 'AgentHub.psm1'
    ModuleVersion     = '0.1.0'
    GUID              = '5d0b7a4e-2f61-4c1e-9b8a-3a7f0c2e6d91'
    Author            = 'Brendan Laird'
    Description       = 'Run the official codex, claude and agy CLIs non-interactively and get structured results.'
    PowerShellVersion = '7.2'
    FunctionsToExport = @('Invoke-Codex', 'Invoke-Claude', 'Invoke-Agy', 'Invoke-Agent')
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
