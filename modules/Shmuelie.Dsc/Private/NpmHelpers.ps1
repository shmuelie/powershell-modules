function Get-DscNpmNormalizedAuthLines {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [AllowEmptyCollection()]
        [string[]]$AuthLines = @()
    )

    $result = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($line in @($AuthLines)) {
        if ($null -eq $line) { continue }
        if ($line -match '[\r\n]') {
            throw [System.ArgumentException]::new('AuthLines entries must not contain line breaks.', 'AuthLines')
        }
        $trimmed = $line.Trim()
        if ($trimmed.Length -gt 0 -and $seen.Add($trimmed)) {
            $result.Add($trimmed)
        }
    }
    $PSCmdlet.WriteObject($result.ToArray(), $false)
}
