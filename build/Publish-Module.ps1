[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'PSResourceRepository')]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$Module,

    [Parameter(ParameterSetName = 'PSResourceRepository')]
    [Parameter(Mandatory, ParameterSetName = 'GitHubPackages')]
    [ValidateNotNullOrEmpty()]
    [string]$ApiKey,

    [Parameter(ParameterSetName = 'PSResourceRepository')]
    [ValidateNotNullOrEmpty()]
    [string]$Repository = 'PSGallery',

    [Parameter(ParameterSetName = 'PSResourceRepository')]
    [System.Management.Automation.PSCredential]$Credential,

    [Parameter(ParameterSetName = 'PSResourceRepository')]
    [ValidateNotNullOrEmpty()]
    [string]$DestinationPath,

    [Parameter(Mandatory, ParameterSetName = 'GitHubPackages')]
    [ValidatePattern('^[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?$')]
    [string]$GitHubPackagesOwner,

    [Parameter(ParameterSetName = 'GitHubPackages')]
    [ValidateNotNullOrEmpty()]
    [string]$GitHubRepositoryUrl,

    [Parameter(ParameterSetName = 'GitHubPackages')]
    [switch]$SkipDuplicate
)

function Set-NupkgRepositoryMetadata {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$NupkgPath,

        [Parameter(Mandatory)]
        [string]$RepositoryUrl
    )

    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $archive = [System.IO.Compression.ZipFile]::Open($NupkgPath, [System.IO.Compression.ZipArchiveMode]::Update)
    try {
        $nuspecEntry = $archive.Entries | Where-Object { $_.FullName -like '*.nuspec' } | Select-Object -First 1
        if (-not $nuspecEntry) {
            throw "No .nuspec entry found in package '$NupkgPath'."
        }

        $xml = [xml]::new()
        $xml.PreserveWhitespace = $true
        $reader = [System.IO.StreamReader]::new($nuspecEntry.Open(), [System.Text.Encoding]::UTF8, $true)
        try {
            $xml.LoadXml($reader.ReadToEnd())
        } finally {
            $reader.Dispose()
        }

        $ns = $xml.DocumentElement.NamespaceURI
        $nsManager = [System.Xml.XmlNamespaceManager]::new($xml.NameTable)
        $nsManager.AddNamespace('ns', $ns)
        $metadata = $xml.SelectSingleNode('/ns:package/ns:metadata', $nsManager)
        if (-not $metadata) {
            throw "Invalid .nuspec in '$NupkgPath': missing <metadata> element."
        }

        $repositoryNode = $metadata.SelectSingleNode('ns:repository', $nsManager)
        if (-not $repositoryNode) {
            $repositoryNode = $xml.CreateElement('repository', $ns)
            $null = $metadata.AppendChild($repositoryNode)
        }
        $repositoryNode.SetAttribute('type', 'git')
        $repositoryNode.SetAttribute('url', $RepositoryUrl)

        $entryName = $nuspecEntry.FullName
        $nuspecEntry.Delete()
        $updatedEntry = $archive.CreateEntry($entryName, [System.IO.Compression.CompressionLevel]::Optimal)
        $writerSettings = [System.Xml.XmlWriterSettings]::new()
        $writerSettings.Encoding = [System.Text.UTF8Encoding]::new($false)
        $writerSettings.Indent = $true
        $stream = $updatedEntry.Open()
        try {
            $xmlWriter = [System.Xml.XmlWriter]::Create($stream, $writerSettings)
            try {
                $xml.Save($xmlWriter)
            } finally {
                $xmlWriter.Dispose()
            }
        } finally {
            $stream.Dispose()
        }
    } finally {
        $archive.Dispose()
    }
}

$ErrorActionPreference = 'Stop'

if ($PSCmdlet.ParameterSetName -eq 'PSResourceRepository' -and
    -not $PSBoundParameters.ContainsKey('ApiKey') -and
    -not $PSBoundParameters.ContainsKey('Credential')) {
    throw 'Specify -ApiKey or -Credential when publishing to a PSResourceRepository.'
}

& (Join-Path $PSScriptRoot 'Assert-ModulePublishable.ps1') -Module $Module
$artifact = & (Join-Path $PSScriptRoot 'Build-Module.ps1') -Module $Module
& (Join-Path $PSScriptRoot 'Assert-ModulePublishable.ps1') -Module $Module -Path $artifact.FullName

if ($PSCmdlet.ParameterSetName -eq 'PSResourceRepository') {
    if ($PSCmdlet.ShouldProcess("$Module -> $Repository", 'Publish PowerShell module')) {
        $publishParams = @{
            Path       = $artifact.FullName
            Repository = $Repository
        }
        if ($PSBoundParameters.ContainsKey('ApiKey')) { $publishParams['ApiKey'] = $ApiKey }
        if ($PSBoundParameters.ContainsKey('Credential')) { $publishParams['Credential'] = $Credential }
        if ($PSBoundParameters.ContainsKey('DestinationPath')) { $publishParams['DestinationPath'] = $DestinationPath }
        Publish-PSResource @publishParams
    }
    return
}

$resolvedRepoUrl = $GitHubRepositoryUrl
if (-not $resolvedRepoUrl) {
    $stagedManifest = Import-PowerShellDataFile -LiteralPath (Join-Path $artifact.FullName "$Module.psd1")
    $resolvedRepoUrl = $stagedManifest.PrivateData.PSData.ProjectUri
}
$parsedRepoUri = $null
if (-not $resolvedRepoUrl -or
    -not [System.Uri]::TryCreate($resolvedRepoUrl, [System.UriKind]::Absolute, [ref]$parsedRepoUri) -or
    $parsedRepoUri.Scheme -ne 'https' -or
    $parsedRepoUri.UserInfo -or
    $parsedRepoUri.Query -or
    $parsedRepoUri.Fragment) {
    throw "GitHubRepositoryUrl must be a plain HTTPS repository URL (got '$resolvedRepoUrl')."
}

$feedUrl = "https://nuget.pkg.github.com/$GitHubPackagesOwner/index.json"
if ($PSCmdlet.ShouldProcess("$Module -> $feedUrl", 'Publish PowerShell module to GitHub Packages')) {
    $packRoot = Join-Path ([System.IO.Path]::GetTempPath()) "psmod-ghpkg-$([guid]::NewGuid().ToString('N'))"
    $tempRepoName = "psmod-local-$([guid]::NewGuid().ToString('N'))"
    $registered = $false
    try {
        New-Item -Path $packRoot -ItemType Directory -Force -ErrorAction Stop | Out-Null
        Register-PSResourceRepository -Name $tempRepoName -Uri $packRoot -Trusted -ErrorAction Stop | Out-Null
        $registered = $true

        Publish-PSResource -Path $artifact.FullName -Repository $tempRepoName -ErrorAction Stop

        $nupkgs = @(Get-ChildItem -LiteralPath $packRoot -Filter '*.nupkg' -File)
        if ($nupkgs.Count -ne 1) {
            throw "Expected exactly one packed .nupkg for '$Module' in '$packRoot', found $($nupkgs.Count)."
        }

        # GitHub Packages NuGet requires <repository type="git" url="..." /> in
        # the .nuspec to bind the package to the repository for GITHUB_TOKEN auth.
        Set-NupkgRepositoryMetadata -NupkgPath $nupkgs[0].FullName -RepositoryUrl $resolvedRepoUrl

        $pushArgs = @('nuget', 'push', $nupkgs[0].FullName, '--source', $feedUrl, '--api-key', $ApiKey)
        if ($SkipDuplicate) {
            $pushArgs += '--skip-duplicate'
        }
        & dotnet @pushArgs
        if ($LASTEXITCODE -ne 0) {
            throw "dotnet nuget push failed for '$Module' to '$feedUrl' (exit $LASTEXITCODE)."
        }
    } finally {
        if ($registered) {
            Unregister-PSResourceRepository -Name $tempRepoName -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $packRoot) {
            Remove-Item -LiteralPath $packRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
