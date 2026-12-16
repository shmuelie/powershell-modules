function ConvertTo-RepositoryLayoutPathFragment {
    <#
    .SYNOPSIS
        Convert a git path fragment to a native file-system path fragment.
    .DESCRIPTION
        Git branch names use '/' to separate nested ref segments. Repository
        layout paths should use the current platform's directory separator.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    [System.IO.Path]::Combine([string[]]($Path -split '/'))
}

function Test-RepositoryLayoutPathContains {
    <#
    .SYNOPSIS
        Test whether a path is equal to or under another path.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ReferencePath,

        [Parameter(Mandatory)]
        [string]$CandidatePath
    )

    $separator = [System.IO.Path]::DirectorySeparatorChar
    $normalizedRef = ([System.IO.Path]::GetFullPath($ReferencePath)).TrimEnd($separator)
    $normalizedCandidate = [System.IO.Path]::GetFullPath($CandidatePath)

    $normalizedCandidate.Equals($normalizedRef, [StringComparison]::OrdinalIgnoreCase) -or
        $normalizedCandidate.StartsWith("$normalizedRef$separator", [StringComparison]::OrdinalIgnoreCase)
}
