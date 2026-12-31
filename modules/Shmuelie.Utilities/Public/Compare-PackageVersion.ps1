function Compare-PackageVersion {
    <#
    .SYNOPSIS
    Compare two dot-separated numeric package version strings of arbitrary segment length.
    .DESCRIPTION
    Compares two dot-separated non-negative integer version strings supporting 1, 2, 3,
    4, 5, or more numeric segments (such as WinGet 5-part versions like '2.56.1.0.1'),
    where .NET [version] (System.Version) rejects inputs with more than 4 segments.

    Shorter segment lists are right-padded with zeros during comparison (for example,
    '2.56.1' equals '2.56.1.0.0', and '2' equals '2.0'). Returns -1 when
    ReferenceVersion is less than DifferenceVersion, 0 when equal, and 1 when greater.

    Fails with a terminating error on empty, whitespace, or non-numeric segments rather
    than falling back to lexicographical string comparison.
    .PARAMETER ReferenceVersion
    The first dot-separated numeric version string to compare.
    .PARAMETER DifferenceVersion
    The second dot-separated numeric version string to compare.
    .EXAMPLE
    Compare-PackageVersion '2.56.1.0.1' '2.56.1.0.2'
    Returns -1.
    .EXAMPLE
    Compare-PackageVersion '2.56.1' '2.56.1.0.0'
    Returns 0.
    .EXAMPLE
    Compare-PackageVersion '2.56.1.0.10' '2.56.1.0.2'
    Returns 1.
    .EXAMPLE
    Compare-PackageVersion -Left '1.2.0' -Right '1.10.0'
    Returns -1 using the -Left and -Right parameter aliases.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Compare-PackageVersion.html
    #>
    [OutputType([int])]
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Compare-PackageVersion.html')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [Alias('Left')]
        [AllowNull()]
        [AllowEmptyString()]
        [string]$ReferenceVersion,

        [Parameter(Mandatory, Position = 1)]
        [Alias('Right')]
        [AllowNull()]
        [AllowEmptyString()]
        [string]$DifferenceVersion
    )

    $pattern = '\A[0-9]+(?:\.[0-9]+)*\z'
    $inputs = @(
        @{ Name = 'ReferenceVersion'; Value = $ReferenceVersion }
        @{ Name = 'DifferenceVersion'; Value = $DifferenceVersion }
    )
    $parsed = [System.Collections.Generic.List[System.Numerics.BigInteger[]]]::new(2)

    foreach ($entry in $inputs) {
        $value = $entry.Value
        if ([string]::IsNullOrEmpty($value) -or -not [regex]::IsMatch($value, $pattern, [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
            $exception = [System.ArgumentException]::new(
                "Invalid numeric package version '$value' for parameter '$($entry.Name)'. Expected dot-separated non-negative ASCII integer segments (for example '2.56.1.0.1').",
                $entry.Name
            )
            $PSCmdlet.ThrowTerminatingError(
                [System.Management.Automation.ErrorRecord]::new(
                    $exception,
                    'InvalidPackageVersion',
                    [System.Management.Automation.ErrorCategory]::InvalidArgument,
                    $value
                )
            )
        }

        $rawSegments = $value.Split('.')
        $segments = [System.Numerics.BigInteger[]]::new($rawSegments.Length)
        for ($i = 0; $i -lt $rawSegments.Length; $i++) {
            $segments[$i] = [System.Numerics.BigInteger]::Parse(
                $rawSegments[$i],
                [System.Globalization.NumberStyles]::None,
                [System.Globalization.CultureInfo]::InvariantCulture
            )
        }
        $parsed.Add($segments)
    }

    $left = $parsed[0]
    $right = $parsed[1]
    $maxLength = [System.Math]::Max($left.Length, $right.Length)

    for ($i = 0; $i -lt $maxLength; $i++) {
        $leftValue = if ($i -lt $left.Length) { $left[$i] } else { [System.Numerics.BigInteger]::Zero }
        $rightValue = if ($i -lt $right.Length) { $right[$i] } else { [System.Numerics.BigInteger]::Zero }
        $cmp = $leftValue.CompareTo($rightValue)
        if ($cmp -ne 0) {
            return [int]$cmp
        }
    }

    return 0
}
