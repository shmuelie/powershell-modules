function Get-CopilotSessionDateCutoff {
    param(
        [Nullable[datetimeoffset]]$UpdatedBefore,
        [bool]$HasUpdatedBefore,
        [Nullable[timespan]]$OlderThan,
        [bool]$HasOlderThan
    )

    $cutoff = $null
    if ($HasUpdatedBefore) {
        $cutoff = $UpdatedBefore
    }
    if ($HasOlderThan) {
        # Freeze the clock once so a streaming batch shares one age boundary.
        $ageCutoff = ([datetimeoffset](Get-Date -AsUTC)).Subtract($OlderThan)
        if ($null -eq $cutoff -or $ageCutoff -lt $cutoff) {
            $cutoff = $ageCutoff
        }
    }
    return $cutoff
}

function Test-CopilotSessionMatch {
    param(
        [Parameter(Mandatory)][hashtable]$StringFilters,
        [object]$Cutoff,
        [string]$Id,
        [string]$Repository,
        [string]$Branch,
        [string]$Cwd,
        [string]$Summary,
        [object]$UpdatedAt
    )

    if ($StringFilters.ContainsKey('Id')) {
        if ([string]::IsNullOrEmpty($Id) -or $Id -notlike $StringFilters['Id']) { return $false }
    }
    if ($StringFilters.ContainsKey('Repository')) {
        if ([string]::IsNullOrEmpty($Repository) -or $Repository -notlike $StringFilters['Repository']) { return $false }
    }
    if ($StringFilters.ContainsKey('Branch')) {
        if ([string]::IsNullOrEmpty($Branch) -or $Branch -notlike $StringFilters['Branch']) { return $false }
    }
    if ($StringFilters.ContainsKey('Cwd')) {
        if ([string]::IsNullOrEmpty($Cwd) -or $Cwd -notlike $StringFilters['Cwd']) { return $false }
    }
    if ($StringFilters.ContainsKey('Summary')) {
        if ([string]::IsNullOrEmpty($Summary) -or $Summary -notlike $StringFilters['Summary']) { return $false }
    }
    if ($null -ne $Cutoff -and ($null -eq $UpdatedAt -or $UpdatedAt -ge $Cutoff)) {
        return $false
    }
    return $true
}

function Select-CopilotSessionMatch {
    [CmdletBinding()]
    [OutputType('CopilotSession')]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [psobject]$InputObject,

        [SupportsWildcards()]
        [ValidateNotNullOrEmpty()]
        [string]$Id,

        [SupportsWildcards()]
        [ValidateNotNullOrEmpty()]
        [string]$Repository,

        [SupportsWildcards()]
        [ValidateNotNullOrEmpty()]
        [string]$Branch,

        [SupportsWildcards()]
        [ValidateNotNullOrEmpty()]
        [string]$Cwd,

        [SupportsWildcards()]
        [ValidateNotNullOrEmpty()]
        [string]$Summary,

        [datetimeoffset]$UpdatedBefore,

        [ValidateScript({ $_ -gt [timespan]::Zero }, ErrorMessage = 'OlderThan must be a positive TimeSpan.')]
        [timespan]$OlderThan
    )

    begin {
        $stringFilters = @{}
        foreach ($field in 'Id', 'Repository', 'Branch', 'Cwd', 'Summary') {
            if ($PSBoundParameters.ContainsKey($field)) {
                $stringFilters[$field] = $PSBoundParameters[$field]
            }
        }

        $cutoff = Get-CopilotSessionDateCutoff `
            -UpdatedBefore $UpdatedBefore -HasUpdatedBefore $PSBoundParameters.ContainsKey('UpdatedBefore') `
            -OlderThan $OlderThan -HasOlderThan $PSBoundParameters.ContainsKey('OlderThan')
    }

    process {
        if (Test-CopilotSessionMatch -StringFilters $stringFilters -Cutoff $cutoff `
                -Id $InputObject.Id -Repository $InputObject.Repository -Branch $InputObject.Branch `
                -Cwd $InputObject.Cwd -Summary $InputObject.Summary -UpdatedAt $InputObject.UpdatedAt) {
            $InputObject
        }
    }
}
