function Install-DotNetTool {
    <#
    .SYNOPSIS
        Install a .NET global tool.
    .DESCRIPTION
        Wraps 'dotnet tool install -g'. Idempotent - skips if already installed.
    .PARAMETER Name
        The package ID to install.
    .EXAMPLE
        Install-DotNetTool -Name dotnet-ef
        Installs dotnet-ef globally.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DotNet/Install-DotNetTool.html')]
    param(
        [Parameter(Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name
    )
    if ($PSCmdlet.ShouldProcess($Name, 'dotnet tool install -g')) {
        $existing = Get-DotNetTool -Name $Name -ErrorAction Stop
        if ($existing) {
            Write-Verbose "Tool '$Name' is already installed (v$($existing.Version))."
            return
        }
        dotnet tool install -g $Name 2>&1 | ForEach-Object { Write-Verbose $_ }
        if ($LASTEXITCODE -ne 0) {
            Write-Error "Failed to install tool: $Name"
            return
        }
        Reset-DotNetToolPredictionCache
    }
}
