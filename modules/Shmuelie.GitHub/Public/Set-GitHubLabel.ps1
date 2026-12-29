function Set-GitHubLabel {
    <#
    .SYNOPSIS
    Create or update a label in a GitHub repository.
    .DESCRIPTION
    Wraps `gh label create <name> --force` with `SupportsShouldProcess`
    (`-WhatIf`/`-Confirm`) to idempotently create or update a repository label.
    .PARAMETER Name
    Label name.
    .PARAMETER Description
    Optional label description.
    .PARAMETER Color
    Optional 6-character hex RGB color code (with or without leading '#').
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Set-GitHubLabel -Repository octocat/Hello-World -Name 'priority:high' -Color 'D73A4A' -Description 'High priority item'
    Creates or updates the 'priority:high' label.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Set-GitHubLabel.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Set-GitHubLabel.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [string]$Name,

        [string]$Description,
        [string]$Color,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Account,
        [string]$Hostname
    )

    process {
        Assert-GitHubTokenText -Value $Name -ParameterName 'Name' -DisallowLeadingDash

        $normalizedColor = $null
        if ($PSBoundParameters.ContainsKey('Color') -and -not [string]::IsNullOrEmpty($Color)) {
            $trimmedColor = $Color.TrimStart('#')
            if (-not [regex]::IsMatch($trimmedColor, '\A[0-9A-Fa-f]{6}\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
                throw [System.ArgumentException]::new("Invalid hex color '$Color'. Expected a 6-digit RGB hex value (for example, '1D76DB').", 'Color')
            }
            $normalizedColor = $trimmedColor
        }

        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('label')
        $args.Add('create')
        $args.Add($Name)
        $args.Add('--force')
        Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
        if ($PSBoundParameters.ContainsKey('Description')) {
            Assert-GitHubTokenText -Value $Description -ParameterName 'Description'
            $args.Add('--description')
            $args.Add($Description)
        }
        if ($null -ne $normalizedColor) {
            $args.Add('--color')
            $args.Add($normalizedColor)
        }

        $target = if ($Repository) { "$Repository label '$Name'" } else { "label '$Name'" }
        if ($PSCmdlet.ShouldProcess($target, 'Create or update GitHub label')) {
            $null = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
            [PSCustomObject]@{
                PSTypeName  = 'Shmuelie.GitHub.Label'
                Name        = $Name
                Description = $Description
                Color       = $normalizedColor
                Repository  = $Repository
            }
        }
    }
}
