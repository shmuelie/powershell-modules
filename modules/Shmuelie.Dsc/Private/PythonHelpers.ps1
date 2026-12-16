function Find-DscPythonRuntime {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Version
    )

    if ($Version -notmatch '^\d+\.\d+$') {
        throw [System.ArgumentException]::new("Version must be a major.minor tag such as '3.14': '$Version'.", 'Version')
    }

    $result = Invoke-DscPyManager -Arguments @('list', '--only-managed', '-f=jsonl', $Version)
    Assert-DscCliResult -Result $result -Operation 'Python runtime discovery'

    $tagPattern = "^$([regex]::Escape($Version))(?:\.|-|$)"
    foreach ($line in @($result.Output)) {
        if ([string]::IsNullOrWhiteSpace($line) -or -not $line.TrimStart().StartsWith('{')) {
            continue
        }
        try {
            $runtime = $line | ConvertFrom-Json -ErrorAction Stop
        } catch {
            continue
        }
        if ($runtime.company -eq 'PythonCore' -and ([string]$runtime.tag) -match $tagPattern -and
            -not [string]::IsNullOrWhiteSpace([string]$runtime.executable)) {
            return $runtime
        }
    }
    return $null
}
