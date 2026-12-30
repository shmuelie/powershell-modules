@{
    RootModule           = 'Shmuelie.Dsc.psm1'
    ModuleVersion        = '0.6.0'
    GUID                 = 'd4406e2b-fd8f-4311-aa4e-178d2794102a'
    Author               = 'Shmueli Englard'
    CompanyName          = 'Shmuelie'
    Copyright            = '(c) Shmueli Englard. All rights reserved.'
    Description          = 'Class-based DSC v3 resources for PowerShell module/repository setup and Chocolatey installation, plus dsc CLI wrapper cmdlets with native Write-Progress and a PSReadLine resource predictor.'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @('Get-DscConfig', 'Test-DscConfig', 'Set-DscConfig', 'Export-DscConfig', 'Resolve-DscConfig', 'Find-DscResource', 'Get-DscResourceState', 'Test-DscResourceState', 'Set-DscResourceState')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    DscResourcesToExport = @('SavePSResource', 'SavePSResourceList', 'PSResourceRepository', 'PSResourceRepositoryList', 'ChocoInstaller')
    PrivateData          = @{
        PSData = @{
            Tags       = @('DSC', 'DSCv3', 'DesiredStateConfiguration', 'PSDscResource', 'Setup', 'DeveloperTools')
            LicenseUri = 'https://github.com/shmuelie/powershell-modules/blob/main/LICENSE'
            ProjectUri = 'https://github.com/shmuelie/powershell-modules'
        }
    }
}
