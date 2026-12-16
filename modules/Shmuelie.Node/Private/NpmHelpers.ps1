function ConvertFrom-NpmJsonOutput {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline = $true)]
        [AllowNull()]
        [string]$InputObject
    )

    process {
        if ([string]::IsNullOrWhiteSpace($InputObject)) { return }

        $start = $InputObject.IndexOf('{')
        $end = $InputObject.LastIndexOf('}')
        if ($start -lt 0 -or $end -lt $start) { return }

        $json = $InputObject.Substring($start, $end - $start + 1)
        if ([string]::IsNullOrWhiteSpace($json)) { return }

        $json | ConvertFrom-Json
    }
}
