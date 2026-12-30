@{
    RootModule           = 'Shmuelie.MicrosoftStore.psm1'
    ModuleVersion        = '0.1.0'
    GUID                 = '4c9e7d12-6a3b-4f85-b10e-2d9f8c4a6e71'
    Author               = 'Shmueli Englard'
    CompanyName          = 'Shmuelie'
    Copyright            = '(c) Shmueli Englard. All rights reserved.'
    Description          = 'Windows PowerShell wrappers for the public Microsoft Store CLI (store.exe).'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @(
        'Search-MicrosoftStore',
        'Get-MicrosoftStoreProduct',
        'Find-MicrosoftStoreSimilarProduct',
        'Get-MicrosoftStoreApp',
        'Get-MicrosoftStoreGame',
        'Get-MicrosoftStoreAddOn',
        'Find-MicrosoftStoreExtensionApp',
        'Find-MicrosoftStoreProtocolApp',
        'Get-MicrosoftStorePublisherProduct',
        'Get-MicrosoftStoreAppCategory',
        'Get-MicrosoftStoreGameCategory',
        'Get-MicrosoftStoreInstalledApp',
        'Install-MicrosoftStoreApp',
        'Update-MicrosoftStoreApp',
        'Get-MicrosoftStoreUpdate'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    FormatsToProcess     = @('MicrosoftStore.format.ps1xml')
    PrivateData          = @{
        PSData = @{
            Tags       = @('MicrosoftStore', 'Store', 'Windows', 'Apps', 'Games')
            LicenseUri = 'https://github.com/shmuelie/powershell-modules/blob/main/LICENSE'
            ProjectUri = 'https://github.com/shmuelie/powershell-modules'
        }
    }
}
