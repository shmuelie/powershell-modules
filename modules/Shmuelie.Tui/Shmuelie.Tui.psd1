@{
    RootModule           = 'Shmuelie.Tui.psm1'
    ModuleVersion        = '0.1.0'
    GUID                 = '5e9c3a71-6d4b-4f82-a910-3c8e7d2b4f15'
    Author               = 'Shmueli Englard'
    CompanyName          = 'Shmuelie'
    Copyright            = '(c) Shmueli Englard. All rights reserved.'
    Description          = 'Cross-platform zero-dependency VT/ANSI interactive filterable TUI selector for PowerShell 7.4+.'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @()
    CmdletsToExport      = @('Select-TuiItem')
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags       = @('TUI', 'ANSI', 'VT', 'Interactive', 'Selector', 'CrossPlatform')
            LicenseUri = 'https://github.com/shmuelie/powershell-modules/blob/main/LICENSE'
            ProjectUri = 'https://github.com/shmuelie/powershell-modules'
        }
    }
}
