@{
    RootModule           = 'Shmuelie.Tui.Spectre.psm1'
    ModuleVersion        = '0.1.0'
    GUID                 = '7a3d9c14-2e85-4b6f-9c12-4d8e5f1a3b72'
    Author               = 'Shmueli Englard'
    CompanyName          = 'Shmuelie'
    Copyright            = '(c) Shmueli Englard. All rights reserved.'
    Description          = 'Cross-platform PowerShell 7.4+ cmdlets exposing Spectre.Console rich terminal markup, composable widgets, progress/status/live displays, and interactive prompts.'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @()
    CmdletsToExport      = @(
        'ConvertTo-SpectreEscapedMarkup',
        'Get-SpectreCapabilities',
        'Invoke-SpectreLive',
        'Invoke-SpectreProgress',
        'Invoke-SpectreStatus',
        'New-SpectreBarChart',
        'New-SpectreBreakdownChart',
        'New-SpectreCalendar',
        'New-SpectreColumns',
        'New-SpectreFigletText',
        'New-SpectreGrid',
        'New-SpectrePanel',
        'New-SpectreRows',
        'New-SpectreRule',
        'New-SpectreTable',
        'New-SpectreTextPath',
        'New-SpectreTree',
        'Read-SpectreConfirm',
        'Read-SpectreMultiSelection',
        'Read-SpectreSelection',
        'Read-SpectreText',
        'Write-SpectreException',
        'Write-SpectreHost',
        'Write-SpectreMarkup'
    )
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags       = @('TUI', 'Spectre', 'SpectreConsole', 'ANSI', 'Terminal', 'Widgets', 'Prompts', 'Progress', 'CrossPlatform')
            LicenseUri = 'https://github.com/shmuelie/powershell-modules/blob/main/LICENSE'
            ProjectUri = 'https://github.com/shmuelie/powershell-modules'
        }
    }
}
