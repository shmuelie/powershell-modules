#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $policy = Join-Path $repoRoot 'build' 'Assert-ModulePublishable.ps1'
    $publishScript = Join-Path $repoRoot 'build' 'Publish-Module.ps1'
    function Publish-PSResource {
        [CmdletBinding()]
        param($Path, $Repository, $ApiKey, $Credential, $DestinationPath)
        throw 'Real publication is forbidden in these tests.'
    }
    function Register-PSResourceRepository {
        [CmdletBinding()]
        param($Name, $Uri, [switch]$Trusted)
        throw 'Real repository registration is forbidden in these tests.'
    }
    function Unregister-PSResourceRepository {
        [CmdletBinding()]
        param($Name)
        throw 'Real repository unregistration is forbidden in these tests.'
    }
}

Describe 'Module publication boundary' {
    BeforeEach {
        $artifact = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $artifact -ErrorAction Stop | Out-Null
        $manifestPath = Join-Path $artifact 'Shmuelie.Windows.psd1'
        $scriptDirectory = New-Item -ItemType Directory -Path (Join-Path $TestDrive ([guid]::NewGuid().ToString('N')))
        Copy-Item -LiteralPath $publishScript, $policy -Destination $scriptDirectory.FullName
        Set-Content -LiteralPath (Join-Path $scriptDirectory.FullName 'Build-Module.ps1') -Value "throw 'Unexpected build: publication tests must fail closed.'"
        $scriptUnderTest = Join-Path $scriptDirectory.FullName 'Publish-Module.ps1'
        Set-Content -LiteralPath $manifestPath -Value @'
@{
    ModuleVersion = '0.2.0'
    FunctionsToExport = @()
    CmdletsToExport = @('Get-AppInstallerApp', 'Update-AppInstallerApp')
}
'@
        Mock Publish-PSResource { throw 'Publication must not run.' }
    }

    It 'rejects experimental publication before building, including preview' -ForEach @(
        @{ Preview = $false }; @{ Preview = $true }
    ) {
        { & $scriptUnderTest -Module Shmuelie.AppInstall.Experimental -ApiKey 'synthetic-test-key' -WhatIf:$Preview -Confirm:$false } |
            Should -Throw '*not publishable*'
        Should -Invoke Publish-PSResource -Times 0 -Exactly
    }

    It 'rejects unsupported module identities' -ForEach @(
        @{ Name = 'Other.Module' }; @{ Name = '../Shmuelie.Windows' }; @{ Name = 'Shmuelie.*' }
    ) {
        { & $policy -Module $Name } | Should -Throw '*not publishable*'
    }

    It 'accepts supported AppInstaller assets without loading them' {
        $bin = New-Item -ItemType Directory -Path (Join-Path $artifact 'bin')
        foreach ($name in 'Shmuelie.Windows.AppInstaller.dll', 'Microsoft.Windows.SDK.NET.dll', 'WinRT.Runtime.dll') {
            Set-Content -LiteralPath (Join-Path $bin.FullName $name) -Value 'not an assembly'
        }
        { & $policy -Module Shmuelie.Windows -Path $artifact } | Should -Not -Throw
        Should -Invoke Publish-PSResource -Times 0 -Exactly
    }

    It 'rejects a manifest that explicitly prohibits publication' {
        Set-Content -LiteralPath $manifestPath -Value '@{ PrivateData = @{ Publishable = $false } }'
        { & $policy -Module Shmuelie.Windows -Path $artifact } | Should -Throw '*prohibits publication*'
    }

    It 'rejects experimental and wildcard exports' -ForEach @(
        @{ Command = 'New-AppInstallContext' }; @{ Command = 'Get-AppInstallItem' }
        @{ Command = 'Get-AppInstallSettings' }; @{ Command = 'Request-AppInstallUpdateSearch' }
        @{ Command = 'Wait-AppInstallItem' }; @{ Command = '*' }
    ) {
        Set-Content -LiteralPath $manifestPath -Value "@{ CmdletsToExport = @('$Command') }"
        { & $policy -Module Shmuelie.Windows -Path $artifact } | Should -Throw '*export*'
    }

    It 'rejects experimental assets, even in nested stale outputs' -ForEach @(
        @{ Asset = 'Shmuelie.Windows.AppInstall.dll' }
        @{ Asset = 'Shmuelie.Windows.AppInstall.dll-Help.xml' }
        @{ Asset = 'AppInstall.format.ps1xml' }
    ) {
        $nested = New-Item -ItemType Directory -Path (Join-Path $artifact 'bin' 'en-US') -Force
        Set-Content -LiteralPath (Join-Path $nested.FullName $Asset) -Value 'stale experimental asset'
        { & $policy -Module Shmuelie.Windows -Path $artifact } | Should -Throw '*experimental AppInstall content*'
    }

    It 'rejects renamed runtime assets that reference the experimental contract' {
        Set-Content -LiteralPath (Join-Path $artifact 'Windows.format.ps1xml') -Value '<TypeName>Shmuelie.Windows.AppInstall.AppInstallMonitorResult</TypeName>'
        { & $policy -Module Shmuelie.Windows -Path $artifact } | Should -Throw '*references experimental AppInstall behavior*'
    }

    It 'keeps experimental development explicitly non-publishable' {
        $manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $repoRoot 'experimental' 'Shmuelie.AppInstall.Experimental' 'Shmuelie.AppInstall.Experimental.psd1')
        $manifest.PrivateData.Publishable | Should -BeFalse
        $manifest.RequiredModules | Should -BeNullOrEmpty
        $manifest.CmdletsToExport | Should -HaveCount 5
    }

    It 'rejects experimental publication for GitHub Packages before building' {
        { & $scriptUnderTest -Module Shmuelie.AppInstall.Experimental -GitHubPackagesOwner shmuelie -ApiKey 'synthetic-test-key' -Confirm:$false } |
            Should -Throw '*not publishable*'
        Should -Invoke Publish-PSResource -Times 0 -Exactly
    }

    It 'requires ApiKey or Credential when publishing to a PSResourceRepository' {
        { & $scriptUnderTest -Module Shmuelie.DotNet -Repository PSGallery -Confirm:$false } |
            Should -Throw '*Specify -ApiKey or -Credential*'
        Should -Invoke Publish-PSResource -Times 0 -Exactly
    }

    It 'patches .nuspec repository metadata and pushes to GitHub Packages NuGet v3 without calling real network' {
        $staged = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $staged -ErrorAction Stop | Out-Null
        Set-Content -LiteralPath (Join-Path $staged 'Shmuelie.DotNet.psd1') -Value @'
@{
    ModuleVersion = '0.2.2'
    PrivateData = @{
        PSData = @{
            ProjectUri = 'https://github.com/shmuelie/powershell-modules'
        }
    }
}
'@
        Set-Content -LiteralPath (Join-Path $scriptDirectory.FullName 'Build-Module.ps1') -Value "param([string]`$Module); Get-Item -LiteralPath '$($staged.Replace("'", "''"))'"

        $state = @{
            PackDir          = $null
            RepoName         = $null
            UnregisteredRepo = $null
            Nuspec           = $null
            PushArgs         = $null
        }

        Mock Register-PSResourceRepository {
            $state.PackDir = $Uri
            $state.RepoName = $Name
        } -ParameterFilter { $Trusted -and $Name -like 'psmod-local-*' }

        Mock Unregister-PSResourceRepository {
            $state.UnregisteredRepo = $Name
        } -ParameterFilter { $Name -eq $state.RepoName }

        Mock Publish-PSResource {
            Add-Type -AssemblyName System.IO.Compression
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $nupkgPath = Join-Path $state.PackDir 'Shmuelie.DotNet.0.2.2.nupkg'
            $archive = [System.IO.Compression.ZipFile]::Open($nupkgPath, [System.IO.Compression.ZipArchiveMode]::Create)
            try {
                $entry = $archive.CreateEntry('Shmuelie.DotNet.nuspec')
                $writer = [System.IO.StreamWriter]::new($entry.Open(), [System.Text.UTF8Encoding]::new($false))
                try {
                    $writer.Write(@'
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://schemas.microsoft.com/packaging/2011/08/nuspec.xsd">
  <metadata>
    <id>Shmuelie.DotNet</id>
    <version>0.2.2</version>
    <projectUrl>https://github.com/shmuelie/powershell-modules</projectUrl>
  </metadata>
</package>
'@)
                } finally { $writer.Dispose() }
            } finally { $archive.Dispose() }
        } -ParameterFilter { $Path -eq $staged -and $Repository -eq $state.RepoName }

        function dotnet {
            $state.PushArgs = @($args)
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $zip = [System.IO.Compression.ZipFile]::OpenRead($args[2])
            try {
                $entry = $zip.Entries | Where-Object Name -eq 'Shmuelie.DotNet.nuspec' | Select-Object -First 1
                $reader = [System.IO.StreamReader]::new($entry.Open())
                try { $state.Nuspec = $reader.ReadToEnd() } finally { $reader.Dispose() }
            } finally { $zip.Dispose() }
            $global:LASTEXITCODE = 0
        }
        $function:dotnet = ${function:dotnet}.GetNewClosure()

        & $scriptUnderTest -Module Shmuelie.DotNet -GitHubPackagesOwner shmuelie -ApiKey 'synthetic-gh-token' -SkipDuplicate -Confirm:$false

        $state.PushArgs[0] | Should -BeExactly 'nuget'
        $state.PushArgs[1] | Should -BeExactly 'push'
        $state.PushArgs[3] | Should -BeExactly '--source'
        $state.PushArgs[4] | Should -BeExactly 'https://nuget.pkg.github.com/shmuelie/index.json'
        $state.PushArgs[5] | Should -BeExactly '--api-key'
        $state.PushArgs[6] | Should -BeExactly 'synthetic-gh-token'
        $state.PushArgs[7] | Should -BeExactly '--skip-duplicate'
        $state.UnregisteredRepo | Should -BeExactly $state.RepoName
        Test-Path -LiteralPath $state.PackDir | Should -BeFalse

        $parsed = [xml]$state.Nuspec
        $nsManager = [System.Xml.XmlNamespaceManager]::new($parsed.NameTable)
        $nsManager.AddNamespace('ns', $parsed.DocumentElement.NamespaceURI)
        $repoNode = $parsed.SelectSingleNode('/ns:package/ns:metadata/ns:repository', $nsManager)
        $repoNode | Should -Not -BeNullOrEmpty
        $repoNode.GetAttribute('type') | Should -BeExactly 'git'
        $repoNode.GetAttribute('url') | Should -BeExactly 'https://github.com/shmuelie/powershell-modules'
    }

    It 'does not register a temp repository or invoke dotnet during GitHub Packages -WhatIf' {
        $staged = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $staged -ErrorAction Stop | Out-Null
        Set-Content -LiteralPath (Join-Path $staged 'Shmuelie.DotNet.psd1') -Value "@{ ModuleVersion = '0.2.2'; PrivateData = @{ PSData = @{ ProjectUri = 'https://github.com/shmuelie/powershell-modules' } } }"
        Set-Content -LiteralPath (Join-Path $scriptDirectory.FullName 'Build-Module.ps1') -Value "param([string]`$Module); Get-Item -LiteralPath '$($staged.Replace("'", "''"))'"
        Mock Register-PSResourceRepository { throw 'Must not register under WhatIf.' }
        function dotnet { throw 'Must not invoke dotnet under WhatIf.' }

        { & $scriptUnderTest -Module Shmuelie.DotNet -GitHubPackagesOwner shmuelie -ApiKey 'synthetic-gh-token' -WhatIf } |
            Should -Not -Throw
        Should -Invoke Register-PSResourceRepository -Times 0 -Exactly
        Should -Invoke Publish-PSResource -Times 0 -Exactly
    }

    It 'configures publish-module.yml with packages: write and both PSGallery and GitHub Packages steps' {
        $workflow = Get-Content -LiteralPath (Join-Path $repoRoot '.github' 'workflows' 'publish-module.yml') -Raw
        $workflow | Should -Match '(?m)^\s*packages:\s*write\b'
        $workflow | Should -Match 'Publish to PowerShell Gallery'
        $workflow | Should -Match 'Publish to GitHub Packages'
        $workflow | Should -Match '-GitHubPackagesOwner\s+\$env:GITHUB_OWNER'
        $workflow | Should -Match '-GitHubRepositoryUrl\s+\$env:GITHUB_REPO_URL'
        $workflow | Should -Match '-SkipDuplicate'
    }
}
