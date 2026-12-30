function Start-GitHubWorkflow {
    <#
    .SYNOPSIS
    Trigger a GitHub Actions workflow_dispatch run.
    .DESCRIPTION
    Wraps `gh workflow run` with `SupportsShouldProcess` (`-WhatIf`/`-Confirm`),
    optionally passing a target Git ref and workflow input fields.
    .PARAMETER Workflow
    Workflow filename, name, or ID (for example, 'ci.yml').
    .PARAMETER Ref
    Optional Git branch or tag name to run the workflow on.
    .PARAMETER Field
    Optional hashtable of workflow input key/value pairs passed via `-f key=value`.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Start-GitHubWorkflow -Workflow 'release.yml' -Ref main -Field @{ dry_run = 'true' } -Repository octocat/Hello-World
    Dispatches release.yml on main with dry_run=true.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Start-GitHubWorkflow.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Start-GitHubWorkflow.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [Alias('Name', 'Path')]
        [string]$Workflow,

        [string]$Ref,
        [hashtable]$Field,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Account,
        [string]$Hostname
    )

    process {
        Assert-GitHubTokenText -Value $Workflow -ParameterName 'Workflow' -DisallowLeadingDash

        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('workflow')
        $args.Add('run')
        $args.Add($Workflow)
        Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
        if (-not [string]::IsNullOrEmpty($Ref)) {
            Assert-GitHubRefName -RefName $Ref -ParameterName 'Ref'
            $args.Add('--ref')
            $args.Add($Ref)
        }
        if ($Field) {
            foreach ($key in @($Field.Keys | Sort-Object)) {
                $keyText = [string]$key
                Assert-GitHubTokenText -Value $keyText -ParameterName 'Field' -DisallowLeadingDash
                if ($keyText.Contains('=')) {
                    throw [System.ArgumentException]::new("Workflow input key '$keyText' cannot contain '='.", 'Field')
                }
                $valText = [string]$Field[$key]
                if ($valText.Contains([char]0)) {
                    throw [System.ArgumentException]::new("Workflow input value for '$keyText' cannot contain null characters.", 'Field')
                }
                $args.Add('-f')
                $args.Add("$keyText=$valText")
            }
        }

        $target = if ($Repository) { "$Repository ($Workflow)" } else { $Workflow }
        if ($PSCmdlet.ShouldProcess($target, 'Trigger GitHub Actions workflow')) {
            $null = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
            [PSCustomObject]@{
                PSTypeName = 'Shmuelie.GitHub.WorkflowDispatchResult'
                Workflow   = $Workflow
                Ref        = $Ref
                Repository = $Repository
                Dispatched = $true
            }
        }
    }
}
