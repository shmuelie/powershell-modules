@{
    RootModule           = 'Shmuelie.Dsc.psm1'
    ModuleVersion        = '0.2.1'
    GUID                 = 'd4406e2b-fd8f-4311-aa4e-178d2794102a'
    Author               = 'Shmueli Englard'
    CompanyName          = 'Shmuelie'
    Copyright            = '(c) Shmueli Englard. All rights reserved.'
    Description          = 'Class-based DSC v3 resources for developer machine setup: directories, file copies, symbolic links, PowerShell modules, Copilot plugins/marketplaces, uv/Python/NuGet tooling, Chocolatey, scheduled tasks, local groups, and registry JSON.'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @('Get-DscConfig', 'Test-DscConfig', 'Set-DscConfig', 'Export-DscConfig', 'Resolve-DscConfig', 'Find-DscResource', 'Get-DscResourceState', 'Test-DscResourceState', 'Set-DscResourceState')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    DscResourcesToExport = @('SavePSResource', 'SymbolicLink', 'CopilotPlugin', 'CopilotMarketplace', 'UvTool', 'Directory', 'FileCopy', 'NuGetSource', 'PythonRuntime', 'ScheduledTask', 'LocalGroupMember', 'ChocoInstaller', 'RegistryJsonString', 'VsCodeUserProfile', 'ClaudeMcpServers', 'EdgeLocalStateFlags', 'NpmUserConfig', 'PSResourceRepository', 'VsSettings')
    PrivateData          = @{
        PSData = @{
            Tags       = @('DSC', 'DSCv3', 'DesiredStateConfiguration', 'PSDscResource', 'Setup', 'DeveloperTools')
            LicenseUri = 'https://github.com/shmuelie/powershell-modules/blob/main/LICENSE'
            ProjectUri = 'https://github.com/shmuelie/powershell-modules'
        }
    }
}
