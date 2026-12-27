function Register-CopilotMarketplace {
    <#
    .SYNOPSIS
        Register a Copilot CLI plugin marketplace.
    .DESCRIPTION
        Adds a marketplace from a GitHub repository containing a marketplace.json.
        If discovery of registered marketplaces fails, terminates without registering.
    .PARAMETER Source
        The marketplace source (owner/repo format).
    .EXAMPLE
        Register-CopilotMarketplace -Source dotnet/skills
        Registers the dotnet skills marketplace.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Register-CopilotMarketplace.html')]
    param(
        [Parameter(Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Source
    )
    Assert-CopilotShimArgument -Value $Source -ParameterName 'Source'

    $exe = Resolve-CliExe -Name copilot
    if ($PSCmdlet.ShouldProcess($Source, 'copilot plugin marketplace add')) {
        $existing = Get-CopilotMarketplace -ErrorAction Stop | Where-Object Repository -eq $Source
        if ($existing) {
            Write-Verbose "Marketplace '$($existing.Name)' ($Source) is already registered."
            return
        }
        & $exe plugin marketplace add $Source 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Error "Failed to register marketplace: $Source"
        } else {
            Invoke-CopilotPredictorCacheInvalidation
        }
    }
}
