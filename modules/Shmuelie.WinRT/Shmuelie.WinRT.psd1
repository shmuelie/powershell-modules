@{
    RootModule           = 'Shmuelie.WinRT.psm1'
    ModuleVersion        = '0.1.0'
    GUID                 = '8b4e2f7c-3a19-4d5e-9c61-7f2b8a3e104d'
    Author               = 'Shmueli Englard'
    CompanyName          = 'Shmuelie'
    Copyright            = '(c) Shmueli Englard. All rights reserved.'
    Description          = 'Windows-only PowerShell 7.4+ helpers for safely awaiting and converting Windows Runtime (WinRT) asynchronous APIs.'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @()
    CmdletsToExport      = @('ConvertTo-WinRTTask', 'Get-WinRTType', 'Import-WinRTProjection', 'Wait-WinRTAsync')
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags       = @('Windows', 'WinRT', 'Async', 'PowerShell', 'Interop')
            LicenseUri = 'https://github.com/shmuelie/powershell-modules/blob/main/LICENSE'
            ProjectUri = 'https://github.com/shmuelie/powershell-modules'
        }
    }
}
