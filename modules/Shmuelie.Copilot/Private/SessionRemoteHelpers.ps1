function ConvertFrom-CopilotRemoteSessionJson {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Output
    )

    $json = ($Output | ForEach-Object { "$_" }) -join [Environment]::NewLine
    if ([string]::IsNullOrWhiteSpace($json)) {
        return @()
    }

    try {
        $parsed = $json | ConvertFrom-Json -AsHashtable -NoEnumerate -Depth 16
    } catch {
        throw [System.IO.InvalidDataException]::new("copilot sessions list --json returned invalid JSON. $($_.Exception.Message)", $_.Exception)
    }

    $rows = if ($parsed -is [System.Collections.IDictionary] -and $parsed.Contains('sessions')) {
        $parsed['sessions']
    } elseif ($parsed -is [System.Collections.IList]) {
        $parsed
    } else {
        throw [System.IO.InvalidDataException]::new("copilot sessions list --json did not return an object with a 'sessions' array.")
    }

    if ($rows -isnot [System.Collections.IList]) {
        throw [System.IO.InvalidDataException]::new("copilot sessions list --json 'sessions' property must be an array.")
    }

    foreach ($row in $rows) {
        if ($row -isnot [System.Collections.IDictionary]) {
            throw [System.IO.InvalidDataException]::new('Each session entry in copilot sessions list --json must be an object.')
        }

        $resumeId = if ($row.Contains('resumeId') -and $row['resumeId']) { [string]$row['resumeId'] }
                    elseif ($row.Contains('id') -and $row['id']) { [string]$row['id'] }
                    else { throw [System.IO.InvalidDataException]::new("Session entry is missing required 'resumeId' property.") }

        $nameValue = if ($row.Contains('name') -and -not [string]::IsNullOrWhiteSpace([string]$row['name'])) {
            [string]$row['name']
        } elseif ($row.Contains('summary') -and -not [string]::IsNullOrWhiteSpace([string]$row['summary'])) {
            [string]$row['summary']
        } else {
            '(no summary)'
        }

        $createdAt = $null
        if ($row.Contains('createdAt') -and $null -ne $row['createdAt'] -and -not [string]::IsNullOrWhiteSpace([string]$row['createdAt'])) {
            $parsedCreated = [datetimeoffset]::MinValue
            if ([datetimeoffset]::TryParse([string]$row['createdAt'], [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$parsedCreated)) {
                $createdAt = $parsedCreated
            }
        }

        $updatedAt = $null
        $rawUpdated = if ($row.Contains('modifiedAt') -and $row['modifiedAt']) { [string]$row['modifiedAt'] }
                      elseif ($row.Contains('updatedAt') -and $row['updatedAt']) { [string]$row['updatedAt'] }
                      else { '' }
        if ($rawUpdated) {
            $parsedUpdated = [datetimeoffset]::MinValue
            if ([datetimeoffset]::TryParse($rawUpdated, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$parsedUpdated)) {
                $updatedAt = $parsedUpdated
            }
        }

        [PSCustomObject]@{
            PSTypeName = 'CopilotSession'
            Id         = $resumeId
            TaskId     = if ($row.Contains('taskId') -and $null -ne $row['taskId']) { [string]$row['taskId'] } else { '' }
            Source     = if ($row.Contains('source') -and $row['source']) { [string]$row['source'] } else { 'remote' }
            Name       = $nameValue
            Summary    = $nameValue
            Cwd        = if ($row.Contains('cwd') -and $null -ne $row['cwd']) { [string]$row['cwd'] } else { '' }
            Branch     = if ($row.Contains('branch') -and $null -ne $row['branch']) { [string]$row['branch'] } else { '' }
            Repository = if ($row.Contains('repository') -and $null -ne $row['repository']) { [string]$row['repository'] } else { '' }
            CreatedAt  = $createdAt
            UpdatedAt  = $updatedAt
            EventCount = 0
            EventSize  = [long]0
            Path       = ''
        }
    }
}
