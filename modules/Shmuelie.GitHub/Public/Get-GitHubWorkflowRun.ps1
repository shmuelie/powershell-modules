function Get-GitHubWorkflowRun {
    <#
    .SYNOPSIS
    Get a GitHub Actions workflow run by ID or list recent runs.
    .DESCRIPTION
    Wraps `gh run view` (when `-RunId` is specified) and `gh run list`,
    returning typed `Shmuelie.GitHub.WorkflowRun` objects.
    .PARAMETER RunId
    Specific workflow run database ID to inspect.
    .PARAMETER Workflow
    Filter listed runs by workflow name, filename, or ID.
    .PARAMETER Branch
    Filter listed runs by branch name.
    .PARAMETER Status
    Filter listed runs by status or conclusion (for example, 'queued',
    'in_progress', 'completed', 'failure', 'success').
    .PARAMETER Event
    Filter listed runs by triggering event (for example, 'push', 'pull_request').
    .PARAMETER Limit
    Maximum number of runs to list. Defaults to 20.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Get-GitHubWorkflowRun -Repository octocat/Hello-World -Branch main -Limit 10
    Lists the 10 most recent workflow runs on main.
    .EXAMPLE
    Get-GitHubWorkflowRun -RunId 123456789 -Repository octocat/Hello-World
    Gets detailed metadata and jobs for workflow run 123456789.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubWorkflowRun.html
    #>
    [CmdletBinding(
        DefaultParameterSetName = 'List',
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubWorkflowRun.html'
    )]
    param(
        [Parameter(Mandatory, ParameterSetName = 'View', Position = 0, ValueFromPipelineByPropertyName)]
        [Alias('DatabaseId', 'Id')]
        [ValidateRange(1, [long]::MaxValue)]
        [long]$RunId,

        [Parameter(ParameterSetName = 'List')]
        [string]$Workflow,

        [Parameter(ParameterSetName = 'List')]
        [string]$Branch,

        [Parameter(ParameterSetName = 'List')]
        [ValidateSet('queued', 'completed', 'in_progress', 'requested', 'waiting', 'pending', 'action_required', 'cancelled', 'failure', 'neutral', 'skipped', 'stale', 'startup_failure', 'success', 'timed_out')]
        [string]$Status,

        [Parameter(ParameterSetName = 'List')]
        [string]$Event,

        [Parameter(ParameterSetName = 'List')]
        [ValidateRange(1, 1000)]
        [int]$Limit = 20,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('run')

        if ($PSCmdlet.ParameterSetName -eq 'View') {
            $args.Add('view')
            $args.Add([string]$RunId)
            Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
            $args.Add('--json')
            $args.Add('databaseId,displayTitle,workflowName,status,conclusion,event,headBranch,headSha,url,createdAt,updatedAt,jobs')
        } else {
            $args.Add('list')
            Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
            if (-not [string]::IsNullOrEmpty($Workflow)) {
                Assert-GitHubTokenText -Value $Workflow -ParameterName 'Workflow' -DisallowLeadingDash
                $args.Add('--workflow')
                $args.Add($Workflow)
            }
            if (-not [string]::IsNullOrEmpty($Branch)) {
                Assert-GitHubRefName -RefName $Branch -ParameterName 'Branch'
                $args.Add('--branch')
                $args.Add($Branch)
            }
            if (-not [string]::IsNullOrEmpty($Status)) {
                $args.Add('--status')
                $args.Add($Status)
            }
            if (-not [string]::IsNullOrEmpty($Event)) {
                Assert-GitHubTokenText -Value $Event -ParameterName 'Event' -DisallowLeadingDash
                $args.Add('--event')
                $args.Add($Event)
            }
            $args.Add('--limit')
            $args.Add([string]$Limit)
            $args.Add('--json')
            $args.Add('databaseId,displayTitle,workflowName,status,conclusion,event,headBranch,headSha,url,createdAt,updatedAt')
        }

        $result = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
        foreach ($item in @(ConvertFrom-GitHubJsonOutput -Json $result.StdOut)) {
            [PSCustomObject]@{
                PSTypeName   = 'Shmuelie.GitHub.WorkflowRun'
                DatabaseId   = [long]$item.databaseId
                DisplayTitle = [string]$item.displayTitle
                WorkflowName = [string]$item.workflowName
                Status       = [string]$item.status
                Conclusion   = [string]$item.conclusion
                Event        = [string]$item.event
                HeadBranch   = [string]$item.headBranch
                HeadSha      = [string]$item.headSha
                Url          = [string]$item.url
                Jobs         = if ($item.PSObject.Properties['jobs']) { @($item.jobs) } else { @() }
                Repository   = $Repository
                CreatedAt    = $item.createdAt
                UpdatedAt    = $item.updatedAt
            }
        }
    }
}
