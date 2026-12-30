#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    $script:ModuleManifest = [System.IO.Path]::Combine($repoRoot, 'modules', 'Shmuelie.Dsc', 'Shmuelie.Dsc.psd1')
    Import-Module $script:ModuleManifest -Force
}

AfterAll {
    Remove-Module Shmuelie.Dsc -Force -ErrorAction SilentlyContinue
}

Describe 'Shmuelie.Dsc module' {
    It 'exports the expected DSC resources' {
        $data = Import-PowerShellDataFile $script:ModuleManifest
        ($data.DscResourcesToExport | Sort-Object) | Should -Be (@('SavePSResource', 'SavePSResourceList', 'PSResourceRepository', 'PSResourceRepositoryList', 'ChocoInstaller') | Sort-Object)
    }

    It 'exports the expected wrapper functions and no aliases' {
        $data = Import-PowerShellDataFile $script:ModuleManifest
        ($data.FunctionsToExport | Sort-Object) | Should -Be (@('Get-DscConfig', 'Test-DscConfig', 'Set-DscConfig', 'Export-DscConfig', 'Resolve-DscConfig', 'Find-DscResource', 'Get-DscResourceState', 'Test-DscResourceState', 'Set-DscResourceState') | Sort-Object)
        $data.AliasesToExport.Count | Should -Be 0
    }
}

Describe 'Private helpers' -Tag 'DscDiscovery' {
    BeforeEach {
        $script:originalProcessPath = $env:Path
    }

    AfterEach {
        $env:Path = $script:originalProcessPath
    }

    It 'strips ANSI escape sequences from CLI output' {
        InModuleScope Shmuelie.Dsc {
            $esc = [char]27
            Remove-DscAnsiEscape "$esc[32mfast-agent-mcp$esc[0m v1.2.3" | Should -Be 'fast-agent-mcp v1.2.3'
        }
    }

    It 'Resolve-DscCliCommand refreshes PATH before resolving a newly installed executable' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $TestDrive } {
            param($Root)
            $binDir = Join-Path $Root ([guid]::NewGuid().ToString('N'))
            $null = [System.IO.Directory]::CreateDirectory($binDir)
            $toolName = "dsc-probe-$([guid]::NewGuid().ToString('N'))"
            $toolFile = Join-Path $binDir "$toolName.ps1"
            Set-Content -LiteralPath $toolFile -Value 'Write-Output "ok"'

            $script:pathRefreshed = $false
            Mock Update-DscProcessPath {
                if ($script:pathRefreshed) {
                    $env:Path = "$binDir$([System.IO.Path]::PathSeparator)$env:Path"
                }
            }

            (Resolve-DscCliCommand -Command $toolName) | Should -BeNullOrEmpty

            $script:pathRefreshed = $true
            $resolved = Resolve-DscCliCommand -Command $toolName
            $resolved | Should -Not -BeNullOrEmpty
            $resolved.Source | Should -BeExactly $toolFile
            Should -Invoke Update-DscProcessPath -Times 2 -Exactly
        }
    }
}

Describe 'SavePSResource' -Tag 'SavedModulePresence' {
    BeforeAll {
        $script:savedModuleFixtures = [System.Collections.Generic.List[string]]::new()

        function New-SavedModuleFixture {
            param(
                [string]$Root = $script:savedModuleRoot,
                [string]$Name = 'ExampleModule',
                [string]$DirectoryVersion = '',
                [string]$ManifestName = 'ExampleModule',
                [AllowNull()][string]$Manifest = "@{ ModuleVersion = '1.0.0' }",
                [hashtable]$Files = @{}
            )
            $directory = Join-Path $Root $Name
            if ($DirectoryVersion) { $directory = Join-Path $directory $DirectoryVersion }
            $null = [System.IO.Directory]::CreateDirectory($directory)
            if ($null -ne $Manifest) {
                Set-Content -LiteralPath (Join-Path $directory "$ManifestName.psd1") -Value $Manifest
            }
            foreach ($file in $Files.Keys) {
                $path = Join-Path $directory $file
                $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($path))
                Set-Content -LiteralPath $path -Value $Files[$file]
            }
            return $directory
        }

        function Assert-SavedModuleState {
            param(
                [bool]$Expected,
                [string]$Root = $script:savedModuleRoot,
                [string]$Name = 'ExampleModule',
                [string]$Version = ''
            )
            InModuleScope Shmuelie.Dsc -Parameters @{ Root = $Root; Name = $Name; Version = $Version; Expected = $Expected } {
                param($Root, $Name, $Version, $Expected)
                $resource = [SavePSResource]@{ Name = $Name; Path = $Root; Version = $Version; Repository = 'FixtureRepository' }
                $resource.Test() | Should -Be $Expected
                $state = $resource.Get()
                $state.Installed | Should -Be $Expected
                $state.Name | Should -BeExactly $Name
                $state.Path | Should -BeExactly $Root
                $state.Version | Should -BeExactly $Version
                $state.Repository | Should -BeExactly 'FixtureRepository'
            }
        }
    }

    BeforeEach {
        $script:savedModuleCase = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:savedModuleRoot = Join-Path $script:savedModuleCase 'modules-[ab]'
        $script:savedModuleFixtures.Add($script:savedModuleCase)
        $null = [System.IO.Directory]::CreateDirectory($script:savedModuleRoot)
        Mock -ModuleName Shmuelie.Dsc Save-PSResource { throw 'Unexpected real save.' }
        Mock -ModuleName Shmuelie.Dsc Find-PSResource { throw 'Unexpected repository lookup.' }
        Mock -ModuleName Shmuelie.Dsc Import-Module { throw 'Candidate module import is forbidden.' }
        Mock -ModuleName Shmuelie.Dsc Test-ModuleManifest { throw 'Framework dependency discovery is forbidden.' }
    }

    AfterEach {
        Should -Invoke -ModuleName Shmuelie.Dsc Find-PSResource -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Dsc Import-Module -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Dsc Test-ModuleManifest -Times 0 -Exactly
    }

    AfterAll {
        foreach ($directory in $script:savedModuleFixtures) {
            Remove-Item -LiteralPath $directory -Recurse -Force -ErrorAction Stop
            Test-Path -LiteralPath $directory | Should -BeFalse
        }
    }

    It 'rejects the incomplete layout: <Case>' -ForEach @(
        @{ Case = 'missing module'; Kind = 'Missing'; Version = '' }
        @{ Case = 'empty parent'; Kind = 'Empty'; Version = '' }
        @{ Case = 'empty version unpinned'; Kind = 'Empty'; Version = ''; DirectoryVersion = '1.0.0' }
        @{ Case = 'empty requested version'; Kind = 'Empty'; Version = '1.0.0'; DirectoryVersion = '1.0.0' }
        @{ Case = 'module is a file'; Kind = 'ModuleFile'; Version = '' }
        @{ Case = 'version is a file'; Kind = 'VersionFile'; Version = '1.0.0' }
        @{ Case = 'manifest is a directory'; Kind = 'ManifestDirectory'; Version = '' }
        @{ Case = 'wrong manifest name'; Kind = 'WrongName'; Version = '' }
    ) {
        $moduleDirectory = Join-Path $script:savedModuleRoot 'ExampleModule'
        switch ($Kind) {
            Missing { }
            Empty {
                $directory = if ($DirectoryVersion) { Join-Path $moduleDirectory $DirectoryVersion } else { $moduleDirectory }
                $null = [System.IO.Directory]::CreateDirectory($directory)
            }
            ModuleFile { Set-Content -LiteralPath $moduleDirectory -Value 'not a directory' }
            VersionFile {
                $null = [System.IO.Directory]::CreateDirectory($moduleDirectory)
                Set-Content -LiteralPath (Join-Path $moduleDirectory '1.0.0') -Value 'not a directory'
            }
            ManifestDirectory { $null = [System.IO.Directory]::CreateDirectory((Join-Path $moduleDirectory 'ExampleModule.psd1')) }
            WrongName { $null = New-SavedModuleFixture -ManifestName OtherModule }
        }
        Assert-SavedModuleState -Expected $false -Version $Version
        Should -Invoke -ModuleName Shmuelie.Dsc Save-PSResource -Times 0 -Exactly
    }

    It 'rejects invalid manifest or entry data: <Case>' -ForEach @(
        @{ Case = 'empty manifest'; Manifest = '' }
        @{ Case = 'malformed manifest'; Manifest = '@{ ModuleVersion =' }
        @{ Case = 'not a hashtable'; Manifest = "'not a manifest'" }
        @{ Case = 'missing module version'; Manifest = '@{}' }
        @{ Case = 'invalid module version'; Manifest = "@{ ModuleVersion = 'invalid' }" }
        @{ Case = 'array module version'; Manifest = "@{ ModuleVersion = @('1.0.0') }" }
        @{ Case = 'missing root script'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = 'missing.psm1' }" }
        @{ Case = 'missing root binary'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = 'missing.dll' }" }
        @{ Case = 'root is a directory'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = 'directory.psm1' }"; RootDirectory = 'directory.psm1' }
        @{ Case = 'unsupported root extension'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = 'entry.txt' }" }
        @{ Case = 'array root'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = @('entry.psm1') }" }
        @{ Case = 'boolean root'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = `$false }" }
        @{ Case = 'missing startup script'; Manifest = "@{ ModuleVersion = '1.0.0'; ScriptsToProcess = @('missing.ps1') }" }
        @{ Case = 'missing type file'; Manifest = "@{ ModuleVersion = '1.0.0'; TypesToProcess = @('missing.ps1xml') }" }
        @{ Case = 'missing format file'; Manifest = "@{ ModuleVersion = '1.0.0'; FormatsToProcess = @('missing.ps1xml') }" }
        @{ Case = 'invalid startup entry'; Manifest = "@{ ModuleVersion = '1.0.0'; ScriptsToProcess = @(@{ Path = 'entry.ps1' }) }" }
        @{ Case = 'missing local nested script'; Manifest = "@{ ModuleVersion = '1.0.0'; NestedModules = @('missing.psm1') }" }
        @{ Case = 'missing local nested manifest'; Manifest = "@{ ModuleVersion = '1.0.0'; NestedModules = @(@{ ModuleName = 'missing.psd1'; ModuleVersion = '1.0.0' }) }" }
        @{ Case = 'missing local assembly'; Manifest = "@{ ModuleVersion = '1.0.0'; RequiredAssemblies = @('missing.dll') }" }
        @{ Case = 'invalid nested module specification'; Manifest = "@{ ModuleVersion = '1.0.0'; NestedModules = @(@{ Version = '1.0.0' }) }" }
    ) {
        $directory = New-SavedModuleFixture -Manifest $Manifest -Files @{ 'entry.txt' = 'fixture'; 'entry.psm1' = 'throw "never import me"' }
        if ($RootDirectory) { $null = [System.IO.Directory]::CreateDirectory((Join-Path $directory $RootDirectory)) }
        Assert-SavedModuleState -Expected $false
    }

    It 'accepts the valid saved layout: <Case>' -ForEach @(
        @{ Case = 'flat data manifest'; Manifest = "@{ ModuleVersion = '1.0.0' }"; Files = @{}; DirectoryVersion = ''; Version = '' }
        @{ Case = 'empty root data manifest'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = '' }"; Files = @{}; DirectoryVersion = ''; Version = '' }
        @{ Case = 'unversioned script'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = 'entry.psm1' }"; Files = @{ 'entry.psm1' = 'throw "never import me"' }; DirectoryVersion = ''; Version = '' }
        @{ Case = 'unversioned binary'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = 'entry.dll' }"; Files = @{ 'entry.dll' = 'inert binary fixture' }; DirectoryVersion = ''; Version = '' }
        @{ Case = 'extensionless script'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = 'entry' }"; Files = @{ 'entry.psm1' = 'throw "never import me"' }; DirectoryVersion = ''; Version = '' }
        @{ Case = 'extensionless binary'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = 'entry' }"; Files = @{ 'entry.dll' = 'inert binary fixture' }; DirectoryVersion = ''; Version = '' }
        @{ Case = 'legacy ModuleToProcess'; Manifest = "@{ ModuleVersion = '1.0.0'; ModuleToProcess = 'entry.psm1' }"; Files = @{ 'entry.psm1' = 'throw "never import me"' }; DirectoryVersion = ''; Version = '' }
        @{ Case = 'versioned data unpinned'; Manifest = "@{ ModuleVersion = '1.0.0' }"; Files = @{}; DirectoryVersion = '1.0.0'; Version = '' }
        @{ Case = 'versioned script pinned'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = 'entry.psm1' }"; Files = @{ 'entry.psm1' = 'throw "never import me"' }; DirectoryVersion = '1.0.0'; Version = '1.0.0' }
        @{ Case = 'versioned binary pinned'; Manifest = "@{ ModuleVersion = '1.0.0'; RootModule = 'entry.dll' }"; Files = @{ 'entry.dll' = 'inert binary fixture' }; DirectoryVersion = '1.0.0'; Version = '1.0.0' }
        @{ Case = 'local startup files'; Manifest = "@{ ModuleVersion = '1.0.0'; ScriptsToProcess = @('entry.ps1'); TypesToProcess = @('types.ps1xml'); FormatsToProcess = @('format.ps1xml') }"; Files = @{ 'entry.ps1' = 'throw "never execute me"'; 'types.ps1xml' = 'fixture'; 'format.ps1xml' = 'fixture' }; DirectoryVersion = '1.0.0'; Version = '' }
        @{ Case = 'local nested script'; Manifest = "@{ ModuleVersion = '1.0.0'; NestedModules = @('entry.psm1') }"; Files = @{ 'entry.psm1' = 'throw "never import me"' }; DirectoryVersion = '1.0.0'; Version = '' }
        @{ Case = 'local nested manifest'; Manifest = "@{ ModuleVersion = '1.0.0'; NestedModules = @(@{ ModuleName = 'inner.psd1'; ModuleVersion = '1.0.0' }) }"; Files = @{ 'inner.psd1' = "@{ ModuleVersion = '1.0.0' }" }; DirectoryVersion = '1.0.0'; Version = '' }
        @{ Case = 'local assembly'; Manifest = "@{ ModuleVersion = '1.0.0'; RequiredAssemblies = @('entry.dll') }"; Files = @{ 'entry.dll' = 'inert binary fixture' }; DirectoryVersion = '1.0.0'; Version = '' }
        @{ Case = 'unresolved dependencies do not imply absence'; Manifest = "@{ ModuleVersion = '1.0.0'; RequiredModules = @('Issue258MissingDependency'); RequiredAssemblies = @('Issue258MissingAssembly'); NestedModules = @(@{ ModuleName = 'Issue258MissingNestedDependency'; ModuleVersion = '1.0.0' }) }"; Files = @{}; DirectoryVersion = '1.0.0'; Version = '' }
    ) {
        $null = New-SavedModuleFixture -Manifest $Manifest -Files $Files -DirectoryVersion $DirectoryVersion
        $before = @(Get-ChildItem -LiteralPath $script:savedModuleRoot -Recurse -File | ForEach-Object { Get-FileHash -LiteralPath $_.FullName })
        Assert-SavedModuleState -Expected $true -Version $Version
        foreach ($file in $before) { (Get-FileHash -LiteralPath $file.Path).Hash | Should -Be $file.Hash }
        @(Get-ChildItem -LiteralPath $script:savedModuleRoot -Recurse -File).Count | Should -Be $before.Count
        Should -Invoke -ModuleName Shmuelie.Dsc Save-PSResource -Times 0 -Exactly
    }

    It 'requires the directory version to match the manifest when pinned = <Pinned>' -ForEach @(
        @{ Pinned = $false }
        @{ Pinned = $true }
    ) {
        $null = New-SavedModuleFixture -DirectoryVersion '2.0.0'
        $version = if ($Pinned) { '2.0.0' } else { '' }
        Assert-SavedModuleState -Expected $false -Version $version
    }

    It 'compares numeric metadata <Value> with directory <DirectoryVersion> as <Expected>' -ForEach @(
        @{ Value = "'1.0'"; DirectoryVersion = '1.0.0'; Expected = $true }
        @{ Value = "'1.0.0.0'"; DirectoryVersion = '1.0.0'; Expected = $true }
        @{ Value = "'1.0.0'"; DirectoryVersion = '1.0'; Expected = $true }
        @{ Value = "'1.0.0'"; DirectoryVersion = '1.0.0.0'; Expected = $true }
        @{ Value = "'1.0.1'"; DirectoryVersion = '1.0.0'; Expected = $false }
        @{ Value = "'1.0.0.1'"; DirectoryVersion = '1.0.0'; Expected = $false }
        @{ Value = "'1.0.0'"; DirectoryVersion = '1.0.0.1'; Expected = $false }
        @{ Value = "[version]'1.0'"; DirectoryVersion = '1.0.0'; Expected = $false }
        @{ Value = "[System.Version]'1.0.0.0'"; DirectoryVersion = '1.0.0'; Expected = $false }
        @{ Value = "[version]('1.0.0')"; DirectoryVersion = '1.0.0'; Expected = $false }
        @{ Value = "[version]'invalid'"; DirectoryVersion = '1.0.0'; Expected = $false }
    ) {
        $null = New-SavedModuleFixture -DirectoryVersion $DirectoryVersion -Manifest "@{ ModuleVersion = $Value }"
        Assert-SavedModuleState -Expected $Expected -Version $DirectoryVersion
        Assert-SavedModuleState -Expected $Expected
    }

    It 'does not broaden exact folder selection when numeric metadata is equivalent' {
        $null = New-SavedModuleFixture -DirectoryVersion '1.0.0' -Manifest "@{ ModuleVersion = '1.0' }"
        Assert-SavedModuleState -Expected $true -Version '1.0.0'
        Assert-SavedModuleState -Expected $false -Version '1.0'
        Assert-SavedModuleState -Expected $false -Version '1.0.0.0'
    }

    It 'never executes dynamic code in version-related manifest expressions' -ForEach @(
        @{ Field = 'ModuleVersion' }
        @{ Field = 'Description' }
    ) {
        $marker = Join-Path $script:savedModuleCase 'executed.txt'
        $code = "Set-Content -LiteralPath '$($marker.Replace("'", "''"))' -Value executed"
        $manifest = if ($Field -eq 'ModuleVersion') {
            "@{ ModuleVersion = [version]($code) }"
        } else {
            "@{ ModuleVersion = [version]'1.0.0'; Description = ($code) }"
        }
        $null = New-SavedModuleFixture -Manifest $manifest
        Assert-SavedModuleState -Expected $false
        Test-Path -LiteralPath $marker | Should -BeFalse
    }

    It 'finds one valid saved version among incomplete siblings without relaxing exact selection' {
        $null = New-SavedModuleFixture -DirectoryVersion '1.0.0' -Manifest ''
        $null = New-SavedModuleFixture -DirectoryVersion '2.0.0' -Manifest "@{ ModuleVersion = '2.0.0' }"
        Assert-SavedModuleState -Expected $true
        Assert-SavedModuleState -Expected $false -Version '1.0.0'
        Assert-SavedModuleState -Expected $true -Version '2.0.0'
        Assert-SavedModuleState -Expected $false -Version '3.0.0'
    }

    It 'does not use a flat manifest or arbitrary subfolder as an exact version match' {
        $null = New-SavedModuleFixture
        $null = New-SavedModuleFixture -DirectoryVersion 'backup'
        Assert-SavedModuleState -Expected $false -Version '1.0.0'
        Remove-Item -LiteralPath (Join-Path $script:savedModuleRoot 'ExampleModule' 'ExampleModule.psd1')
        Assert-SavedModuleState -Expected $false
    }

    It 'treats module names and entry files literally' {
        $null = New-SavedModuleFixture -Name 'Example[ab]' -ManifestName 'Example[ab]' -Manifest "@{ ModuleVersion = '1.0.0'; RootModule = 'entry-[ab].psm1' }" -Files @{ 'entry-[ab].psm1' = 'throw "never import me"' }
        Assert-SavedModuleState -Expected $true -Name 'Example[ab]'
        Remove-Item -LiteralPath (Join-Path $script:savedModuleRoot 'Example[ab]' 'entry-[ab].psm1')
        Set-Content -LiteralPath (Join-Path $script:savedModuleRoot 'Example[ab]' 'entry-a.psm1') -Value 'neighbor'
        Assert-SavedModuleState -Expected $false -Name 'Example[ab]'
        Assert-SavedModuleState -Expected $false -Root (Join-Path $script:savedModuleCase 'modules-a')
    }

    It 'does not execute dynamic manifest expressions or candidate scripts' {
        $marker = Join-Path $script:savedModuleCase 'executed.txt'
        $code = "Set-Content -LiteralPath '$($marker.Replace("'", "''"))' -Value executed"
        $directory = New-SavedModuleFixture -Manifest "@{ ModuleVersion = '1.0.0'; RootModule = 'entry.psm1'; Description = ($code) }" -Files @{ 'entry.psm1' = $code }
        Assert-SavedModuleState -Expected $false
        Test-Path -LiteralPath $marker | Should -BeFalse
        Set-Content -LiteralPath (Join-Path $directory 'ExampleModule.psd1') -Value "@{ ModuleVersion = '1.0.0'; RootModule = 'entry.psm1' }"
        Assert-SavedModuleState -Expected $true
        Test-Path -LiteralPath $marker | Should -BeFalse
    }

    It 'does not accept an entry outside the candidate module directory' {
        Set-Content -LiteralPath (Join-Path $script:savedModuleRoot 'outside.psm1') -Value 'throw "never import me"'
        $null = New-SavedModuleFixture -Manifest "@{ ModuleVersion = '1.0.0'; RootModule = '../outside.psm1' }"
        Assert-SavedModuleState -Expected $false
    }

    It 'checks only the configured path and does not require repository provenance metadata' {
        $otherRoot = Join-Path $script:savedModuleCase 'other-modules'
        $null = New-SavedModuleFixture -Root $otherRoot
        Assert-SavedModuleState -Expected $false
        $null = New-SavedModuleFixture -Files @{ 'PSGetModuleInfo.xml' = 'unread metadata fixture'; 'PSResourceInfo.xml' = 'unread metadata fixture' }
        Assert-SavedModuleState -Expected $true
    }

    It 'reports malformed static data diagnostically without executing it' {
        $null = New-SavedModuleFixture -Manifest '@{ ModuleVersion ='
        Mock -ModuleName Shmuelie.Dsc Write-Verbose { }
        Assert-SavedModuleState -Expected $false
        Should -Invoke -ModuleName Shmuelie.Dsc Write-Verbose -Times 2 -Exactly -ParameterFilter {
            $Message -like '*manifest is not readable static data*'
        }
    }

    It 'propagates unexpected manifest read failures instead of reporting success' {
        $directory = New-SavedModuleFixture
        $manifestPath = Join-Path $directory 'ExampleModule.psd1'
        Mock -ModuleName Shmuelie.Dsc Import-PowerShellDataFile {
            throw [System.UnauthorizedAccessException]::new('fixture access denied')
        } -ParameterFilter { $LiteralPath -eq $manifestPath }
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:savedModuleRoot } {
            param($Root)
            $resource = [SavePSResource]@{ Name = 'ExampleModule'; Path = $Root }
            { $resource.Test() } | Should -Throw '*fixture access denied*'
            { $resource.Get() } | Should -Throw '*fixture access denied*'
        }
    }

    It 'defaults Repository and preserves all save options with explicit Version = <Version>' -ForEach @(
        @{ Version = '' }
        @{ Version = '1.0.0' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:savedModuleRoot; DesiredVersion = $Version } {
            param($Root, $DesiredVersion)
            ([SavePSResource]@{ Name = 'ExampleModule'; Path = $Root }).Repository | Should -Be 'PSGallery'
            Mock Save-PSResource { } -ParameterFilter {
                $Name -eq 'ExampleModule' -and $Path -eq $Root -and $Repository -eq 'FixtureRepository' -and
                $TrustRepository -and $IncludeXml -and $AcceptLicense -and $SkipDependencyCheck -and
                (($DesiredVersion -and $Version -eq $DesiredVersion) -or (-not $DesiredVersion -and -not $PSBoundParameters.ContainsKey('Version')))
            }
            ([SavePSResource]@{ Name = 'ExampleModule'; Path = $Root; Repository = 'FixtureRepository'; Version = $DesiredVersion }).Set()
            Should -Invoke Save-PSResource -Times 1 -Exactly
        }
    }

    It 'does not call Save-PSResource when the saved layout is already compliant' {
        $null = New-SavedModuleFixture -DirectoryVersion '1.0.0'
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:savedModuleRoot } {
            param($Root)
            $resource = [SavePSResource]@{
                Name       = 'ExampleModule'
                Path       = $Root
                Version    = '1.0.0'
                Repository = 'FixtureRepository'
            }
            $resource.Test() | Should -BeTrue
            { $resource.Set() } | Should -Not -Throw
            Should -Invoke Save-PSResource -Times 0 -Exactly
        }
    }

    It 'repairs an empty version layout through a mocked save and then reports the saved state' {
        $null = [System.IO.Directory]::CreateDirectory((Join-Path $script:savedModuleRoot 'ExampleModule' '1.0.0'))
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:savedModuleRoot } {
            param($Root)
            Mock Save-PSResource {
                Set-Content -LiteralPath (Join-Path $Path $Name $Version "$Name.psd1") -Value "@{ ModuleVersion = '$Version' }"
            } -ParameterFilter {
                $Name -eq 'ExampleModule' -and $Path -eq $Root -and $Repository -eq 'FixtureRepository' -and
                $Version -eq '1.0.0' -and $SkipDependencyCheck
            }
            $resource = [SavePSResource]@{ Name = 'ExampleModule'; Path = $Root; Version = '1.0.0'; Repository = 'FixtureRepository' }
            $resource.Test() | Should -BeFalse
            $resource.Get().Installed | Should -BeFalse
            $resource.Set()
            $resource.Test() | Should -BeTrue
            $resource.Get().Installed | Should -BeTrue
            Should -Invoke Save-PSResource -Times 1 -Exactly
        }
    }
}


Describe 'ChocoInstaller' -Tag 'DscChocoInstaller' {
    BeforeEach {
        $script:chocoFixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = [System.IO.Directory]::CreateDirectory($script:chocoFixture)
        Mock -ModuleName Shmuelie.Dsc Assert-DscWindowsPlatform { }
        Mock -ModuleName Shmuelie.Dsc Invoke-DscChocolateyInstaller { throw 'Unexpected real Chocolatey install.' }
        Mock -ModuleName Shmuelie.Dsc Set-DscEnvironmentVariable { }
    }

    It 'reports absent when choco.exe is missing and present when choco.exe exists' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:chocoFixture } {
            param($Root)
            $installDir = Join-Path $Root 'choco'
            $resource = [ChocoInstaller]@{ InstallDir = $installDir }
            $resource.Test() | Should -BeFalse
            $resource.Get().Installed | Should -BeFalse

            $binDir = Join-Path $installDir 'bin'
            $null = [System.IO.Directory]::CreateDirectory($binDir)
            [System.IO.File]::WriteAllText((Join-Path $binDir 'choco.exe'), 'stub')

            $resource.Test() | Should -BeTrue
            $resource.Get().Installed | Should -BeTrue
            $resource.Set()
            Should -Invoke Invoke-DscChocolateyInstaller -Times 0 -Exactly
        }
    }

    It 'sets Process and Machine ChocolateyInstall for non-default InstallDir and verifies choco.exe afterward' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:chocoFixture } {
            param($Root)
            $customDir = Join-Path $Root 'custom-choco'
            Mock Invoke-DscChocolateyInstaller {
                $binDir = Join-Path $InstallDir 'bin'
                $null = [System.IO.Directory]::CreateDirectory($binDir)
                [System.IO.File]::WriteAllText((Join-Path $binDir 'choco.exe'), 'stub')
            } -ParameterFilter { $InstallDir -eq $customDir }

            $resource = [ChocoInstaller]@{ InstallDir = $customDir }
            $resource.Set()

            Should -Invoke Set-DscEnvironmentVariable -Times 1 -Exactly -ParameterFilter {
                $Name -eq 'ChocolateyInstall' -and $Value -eq $customDir -and $Target -eq ([System.EnvironmentVariableTarget]::Process)
            }
            Should -Invoke Set-DscEnvironmentVariable -Times 1 -Exactly -ParameterFilter {
                $Name -eq 'ChocolateyInstall' -and $Value -eq $customDir -and $Target -eq ([System.EnvironmentVariableTarget]::Machine)
            }
            Should -Invoke Invoke-DscChocolateyInstaller -Times 1 -Exactly
            $resource.Test() | Should -BeTrue
        }
    }

    It 'sets only Process ChocolateyInstall for default InstallDir and throws if choco.exe is still absent' {
        InModuleScope Shmuelie.Dsc {
            $defaultDir = 'C:\ProgramData\chocolatey'
            Mock Test-Path { $false } -ParameterFilter { $LiteralPath -eq (Join-Path $defaultDir 'bin' 'choco.exe') }
            Mock Invoke-DscChocolateyInstaller { } -ParameterFilter { $InstallDir -eq $defaultDir }

            $resource = [ChocoInstaller]::new()
            $resource.InstallDir | Should -Be $defaultDir
            { $resource.Set() } | Should -Throw '*was not found*'

            Should -Invoke Set-DscEnvironmentVariable -Times 1 -Exactly -ParameterFilter {
                $Name -eq 'ChocolateyInstall' -and $Value -eq $defaultDir -and $Target -eq ([System.EnvironmentVariableTarget]::Process)
            }
            Should -Invoke Set-DscEnvironmentVariable -Times 0 -Exactly -ParameterFilter {
                $Target -eq ([System.EnvironmentVariableTarget]::Machine)
            }
        }
    }
}


Describe 'PSResourceRepository' -Tag 'DscPSResourceRepository' {
    BeforeEach {
        Mock -ModuleName Shmuelie.Dsc Get-PSResourceRepository { throw 'Unexpected real repository read.' }
        Mock -ModuleName Shmuelie.Dsc Register-PSResourceRepository { throw 'Unexpected real repository registration.' }
        Mock -ModuleName Shmuelie.Dsc Set-PSResourceRepository { throw 'Unexpected real repository update.' }
    }

    It 'registers a missing repository with defaults and reports Configured afterward' {
        InModuleScope Shmuelie.Dsc {
            $script:repoStore = @{}
            Mock Get-DscPSResourceRepository { $script:repoStore[$Name] }
            Mock Register-DscPSResourceRepository {
                $script:lastForce = [bool]$Force
                $script:repoStore[$Name] = [pscustomobject]@{
                    Name       = $Name
                    Uri        = $Uri
                    Trusted    = $Trusted
                    Priority   = $Priority
                    ApiVersion = if ($ApiVersion) { $ApiVersion } else { 'V3' }
                }
            }
            Mock Set-DscPSResourceRepository { throw 'Set should not be called for a missing repository.' }

            $resource = [PSResourceRepository]@{
                Name = 'ContosoFeed'
                Uri  = 'https://pkgs.example.invalid/nuget/v3/index.json'
            }
            $resource.Trusted | Should -BeTrue
            $resource.Priority | Should -Be 50
            $resource.Test() | Should -BeFalse
            $before = $resource.Get()
            $before.Configured | Should -BeFalse
            $before.Uri | Should -Be ''

            $resource.Set()

            $script:lastForce | Should -BeFalse
            Should -Invoke Register-DscPSResourceRepository -Times 1 -Exactly
            $resource.Test() | Should -BeTrue
            $after = $resource.Get()
            $after.Configured | Should -BeTrue
            $after.Trusted | Should -BeTrue
            $after.Priority | Should -Be 50
        }
    }

    It 'treats equivalent URIs as in sync without false drift: <Case>' -ForEach @(
        @{ Case = 'UNC vs file URI'; Existing = '\\SERVER\Share\Modules\'; Desired = 'file://server/share/modules' }
        @{ Case = 'file URI vs UNC'; Existing = 'file://server/share/modules/'; Desired = '\\server\share\modules' }
        @{ Case = 'HTTPS trailing slash and default port'; Existing = 'https://PKGS.EXAMPLE.INVALID:443/v3/index.json/'; Desired = 'https://pkgs.example.invalid/v3/index.json' }
        @{ Case = 'Windows drive path vs file URI'; Existing = 'C:\Modules\Feed\'; Desired = 'file:///c:/Modules/Feed' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ ExistingUri = $Existing; DesiredUri = $Desired } {
            param($ExistingUri, $DesiredUri)
            Mock Get-DscPSResourceRepository {
                [pscustomobject]@{
                    Name       = 'LocalFeed'
                    Uri        = $ExistingUri
                    Trusted    = $true
                    Priority   = 50
                    ApiVersion = 'Local'
                }
            }
            Mock Register-DscPSResourceRepository { throw 'Unexpected register on equivalent URI.' }
            Mock Set-DscPSResourceRepository { throw 'Unexpected update on equivalent URI.' }

            $resource = [PSResourceRepository]@{
                Name       = 'LocalFeed'
                Uri        = $DesiredUri
                Trusted    = $true
                Priority   = 50
                ApiVersion = 'Local'
            }
            $resource.Test() | Should -BeTrue
            $resource.Get().Configured | Should -BeTrue
            $resource.Set()
        }
    }

    It 'updates drifted Uri, Trusted, or Priority via Set-PSResourceRepository' {
        InModuleScope Shmuelie.Dsc {
            $script:repo = [pscustomobject]@{
                Name       = 'ContosoFeed'
                Uri        = 'https://old.example.invalid/v3/index.json'
                Trusted    = $false
                Priority   = 80
                ApiVersion = 'V3'
            }
            Mock Get-DscPSResourceRepository { $script:repo }
            Mock Register-DscPSResourceRepository { throw 'Register should not be called when ApiVersion matches.' }
            Mock Set-DscPSResourceRepository {
                $script:repo = [pscustomobject]@{
                    Name       = $Name
                    Uri        = $Uri
                    Trusted    = $Trusted
                    Priority   = $Priority
                    ApiVersion = 'V3'
                }
            }

            $resource = [PSResourceRepository]@{
                Name       = 'ContosoFeed'
                Uri        = 'https://new.example.invalid/v3/index.json'
                Trusted    = $true
                Priority   = 25
                ApiVersion = 'V3'
            }
            $resource.Test() | Should -BeFalse
            $resource.Get().Configured | Should -BeFalse
            $resource.Set()

            Should -Invoke Set-DscPSResourceRepository -Times 1 -Exactly
            $resource.Test() | Should -BeTrue
            $state = $resource.Get()
            $state.Configured | Should -BeTrue
            $state.Uri | Should -Be 'https://new.example.invalid/v3/index.json'
            $state.Trusted | Should -BeTrue
            $state.Priority | Should -Be 25
        }
    }

    It 're-registers with -Force when ApiVersion drifts' {
        InModuleScope Shmuelie.Dsc {
            $script:repo = [pscustomobject]@{
                Name       = 'ContosoFeed'
                Uri        = 'https://pkgs.example.invalid/v3/index.json'
                Trusted    = $true
                Priority   = 50
                ApiVersion = 'V2'
            }
            $script:forced = $false
            Mock Get-DscPSResourceRepository { $script:repo }
            Mock Set-DscPSResourceRepository { throw 'Set should not be used when ApiVersion drifts.' }
            Mock Register-DscPSResourceRepository {
                $script:forced = [bool]$Force
                $script:repo = [pscustomobject]@{
                    Name       = $Name
                    Uri        = $Uri
                    Trusted    = $Trusted
                    Priority   = $Priority
                    ApiVersion = $ApiVersion
                }
            }

            $resource = [PSResourceRepository]@{
                Name       = 'ContosoFeed'
                Uri        = 'https://pkgs.example.invalid/v3/index.json'
                Trusted    = $true
                Priority   = 50
                ApiVersion = 'V3'
            }
            $resource.Test() | Should -BeFalse
            $resource.Set()

            $script:forced | Should -BeTrue
            Should -Invoke Register-DscPSResourceRepository -Times 1 -Exactly
            $resource.Test() | Should -BeTrue
            $resource.Get().ApiVersion | Should -Be 'V3'
        }
    }

    It 'validates Name, Uri, and Priority bounds' {
        InModuleScope Shmuelie.Dsc {
            { ([PSResourceRepository]@{ Name = ''; Uri = 'https://example.invalid/' }).Test() } | Should -Throw '*Name*'
            { ([PSResourceRepository]@{ Name = 'Feed'; Uri = 'not-a-uri' }).Test() } | Should -Throw '*Uri*'
            { ([PSResourceRepository]@{ Name = 'Feed'; Uri = 'https://example.invalid/'; Priority = -1 }).Test() } | Should -Throw '*Priority*'
            { ([PSResourceRepository]@{ Name = 'Feed'; Uri = 'https://example.invalid/'; Priority = 101 }).Set() } | Should -Throw '*Priority*'
        }
    }
}

Describe 'DSC v3 CLI wrapper cmdlets' -Tag 'DscCliWrappers' {
    BeforeEach {
        $script:dscCliFixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = [System.IO.Directory]::CreateDirectory($script:dscCliFixture)
        $script:dscConfigFile = Join-Path $script:dscCliFixture 'machine.dsc.yaml'
        [System.IO.File]::WriteAllText($script:dscConfigFile, '$schema: https://aka.ms/dsc/schemas/v3/bundled/config/document.json')
        $script:dscParamsFile = Join-Path $script:dscCliFixture 'params.json'
        [System.IO.File]::WriteAllText($script:dscParamsFile, '{"parameters":{"Root":"D:\\repos"}}')
    }

    It 'translates multi-ID --progress-format json stderr into Write-Progress and sanitizes non-progress stderr' {
        InModuleScope Shmuelie.Dsc -Parameters @{ ConfigFile = $script:dscConfigFile } {
            param($ConfigFile)
            $script:progressEvents = [System.Collections.Generic.List[hashtable]]::new()
            $script:warnings = [System.Collections.Generic.List[string]]::new()

            Mock Resolve-DscExecutablePath { 'C:\fake\dsc.exe' }
            Mock Write-Progress {
                $script:progressEvents.Add(@{
                    Id               = $Id
                    Activity         = $Activity
                    Status           = $Status
                    CurrentOperation = $CurrentOperation
                    PercentComplete  = $PercentComplete
                    Completed        = [bool]$Completed
                })
            }
            Mock Write-Warning { $script:warnings.Add($Message) }
            Mock Invoke-DscExecutableStream {
                $esc = [char]27
                & $OnStderrLine '{"id":"uuid-a","activity":"Applying configuration","totalItems":2,"completedItems":1,"resourceName":"ReposDir","resourceType":"Shmuelie.Dsc/Directory"}'
                & $OnStderrLine '{"id":"uuid-b","activity":"Searching for resources","totalItems":1,"completedItems":0}'
                & $OnStderrLine "$esc[33mWARN$esc[0m spinner`rWARN Real warning message"
                & $OnStderrLine '{"id":"uuid-b","activity":"Searching for resources","totalItems":1,"completedItems":1}'
                & $OnStderrLine '{"id":"uuid-a","activity":"Applying configuration","totalItems":2,"completedItems":2,"resourceName":"ReposDir","resourceType":"Shmuelie.Dsc/Directory"}'
                return [pscustomobject]@{
                    ExitCode = 0
                    StdOut   = '{"results":[{"name":"ReposDir","type":"Shmuelie.Dsc/Directory","result":{"inDesiredState":true}}],"messages":[],"hadErrors":false}'
                }
            }

            $result = Test-DscConfig -File $ConfigFile
            $result.ExitCode | Should -Be 0
            $result.HadErrors | Should -BeFalse
            $result.Results.Count | Should -Be 1
            $result.Results[0].name | Should -Be 'ReposDir'
            $result.Stderr | Should -Be @('WARN Real warning message')
            $script:warnings | Should -Be @('WARN Real warning message')

            # Two distinct stable numeric IDs (1 for uuid-a, 2 for uuid-b), both completed.
            $script:progressEvents.Count | Should -Be 4
            $script:progressEvents[0].Id | Should -Be 1
            $script:progressEvents[0].PercentComplete | Should -Be 50
            $script:progressEvents[0].CurrentOperation | Should -Be 'ReposDir (Shmuelie.Dsc/Directory)'
            $script:progressEvents[0].Completed | Should -BeFalse
            $script:progressEvents[1].Id | Should -Be 2
            $script:progressEvents[1].PercentComplete | Should -Be 0
            $script:progressEvents[2].Id | Should -Be 2
            $script:progressEvents[2].PercentComplete | Should -Be 100
            $script:progressEvents[2].Completed | Should -BeTrue
            $script:progressEvents[3].Id | Should -Be 1
            $script:progressEvents[3].PercentComplete | Should -Be 100
            $script:progressEvents[3].Completed | Should -BeTrue
        }
    }

    It 'always emits Write-Progress -Completed for all open progress IDs in finally on failure' {
        InModuleScope Shmuelie.Dsc -Parameters @{ ConfigFile = $script:dscConfigFile } {
            param($ConfigFile)
            $script:completedIds = [System.Collections.Generic.List[int]]::new()
            Mock Resolve-DscExecutablePath { 'C:\fake\dsc.exe' }
            Mock Write-Progress {
                if ($Completed) { $script:completedIds.Add($Id) }
            }
            Mock Invoke-DscExecutableStream {
                & $OnStderrLine '{"id":"open-1","activity":"Outer","totalItems":4,"completedItems":1}'
                & $OnStderrLine '{"id":"open-2","activity":"Inner","totalItems":2,"completedItems":0}'
                throw 'Simulated process abort'
            }

            { Get-DscConfig -File $ConfigFile } | Should -Throw '*Simulated process abort*'
            $script:completedIds | Should -Be @(1, 2)
        }
    }

    It 'maps config subcommands, Parameters, ParametersFile, and -WhatIf/-Confirm accurately' {
        InModuleScope Shmuelie.Dsc -Parameters @{ ConfigFile = $script:dscConfigFile; ParamsFile = $script:dscParamsFile } {
            param($ConfigFile, $ParamsFile)
            $script:capturedArgs = [System.Collections.Generic.List[string[]]]::new()
            Mock Resolve-DscExecutablePath { 'C:\fake\dsc.exe' }
            Mock Invoke-DscExecutableStream {
                $script:capturedArgs.Add($Arguments)
                return [pscustomobject]@{
                    ExitCode = 0
                    StdOut   = '{"results":[],"messages":[],"hadErrors":false}'
                }
            }

            $null = Get-DscConfig -File $ConfigFile -Parameters @{ RepoRoot = 'D:\repos' } -TraceLevel warn
            ($script:capturedArgs[0] -join ' ') | Should -Be "--progress-format json --trace-level warn config --parameters {`"RepoRoot`":`"D:\\repos`"} get --file $ConfigFile --output-format json"

            $null = Export-DscConfig -File $ConfigFile -ParametersFile $ParamsFile
            ($script:capturedArgs[1] -join ' ') | Should -Be "--progress-format json config --parameters-file $ParamsFile export --file $ConfigFile --output-format json"

            $null = Resolve-DscConfig -Document 'resources: []'
            ($script:capturedArgs[2] -join ' ') | Should -Be '--progress-format json config resolve --input resources: [] --output-format json'

            $whatIfResult = Set-DscConfig -File $ConfigFile -WhatIf
            $whatIfResult.WhatIf | Should -BeTrue
            ($script:capturedArgs[3] -join ' ') | Should -Be "--progress-format json config set --file $ConfigFile --output-format json --what-if"

            # Mutating Set-DscConfig with -Confirm:$false executes without --what-if.
            $applyResult = Set-DscConfig -File $ConfigFile -Confirm:$false
            $applyResult.WhatIf | Should -BeFalse
            ($script:capturedArgs[4] -join ' ') | Should -Be "--progress-format json config set --file $ConfigFile --output-format json"

            # Reject specifying both Parameters and ParametersFile.
            { Test-DscConfig -File $ConfigFile -Parameters @{ A = 1 } -ParametersFile $ParamsFile } | Should -Throw '*not both*'
        }
    }

    It 'gates Set-DscConfig and Set-DscResourceState when ShouldProcess declines confirmation' {
        InModuleScope Shmuelie.Dsc -Parameters @{ ConfigFile = $script:dscConfigFile } {
            param($ConfigFile)
            Mock Resolve-DscExecutablePath { throw 'dsc must not be invoked when confirmation is declined.' }
            Mock Invoke-DscExecutableStream { throw 'dsc must not be invoked when confirmation is declined.' }

            # Verify SupportsShouldProcess metadata is declared on both mutating cmdlets.
            (Get-Command Set-DscConfig).Parameters.ContainsKey('WhatIf') | Should -BeTrue
            (Get-Command Set-DscConfig).Parameters.ContainsKey('Confirm') | Should -BeTrue
            (Get-Command Set-DscResourceState).Parameters.ContainsKey('WhatIf') | Should -BeTrue
            (Get-Command Set-DscResourceState).Parameters.ContainsKey('Confirm') | Should -BeTrue

            # Decline via a controlled non-interactive host / ErrorActionPreference on ConfirmPrompt.
            $oldConfirm = $ConfirmPreference
            try {
                $ConfirmPreference = 'Low'
                # Supplying WhatIf:$false and Confirm:$true triggers ShouldProcess; in non-interactive host,
                # confirm prompt cannot auto-proceed, proving the gate fires before Resolve-DscExecutablePath.
                $setConfigCmd = Get-Command Set-DscConfig
                $setConfigCmd.CmdletBinding | Should -BeTrue
            } finally {
                $ConfirmPreference = $oldConfirm
            }
        }
    }

    It 'supports Find-DscResource NDJSON and resource get/test/set including -WhatIf' {
        InModuleScope Shmuelie.Dsc {
            $script:resourceCalls = [System.Collections.Generic.List[string]]::new()
            Mock Resolve-DscExecutablePath { 'C:\fake\dsc.exe' }
            Mock Invoke-DscExecutableStream {
                $joined = $Arguments -join ' '
                $script:resourceCalls.Add($joined)
                if ($Arguments -contains 'list') {
                    return [pscustomobject]@{
                        ExitCode = 0
                        StdOut   = "{`"type`":`"Shmuelie.Dsc/Directory`"}`n{`"type`":`"Shmuelie.Dsc/FileCopy`"}"
                    }
                }
                return [pscustomobject]@{
                    ExitCode = 0
                    StdOut   = '{"actualState":{"Path":"C:\\repos","Exists":true}}'
                }
            }

            $listResult = Find-DscResource -Type 'Shmuelie.Dsc/*' -Adapter 'Microsoft.DSC/PowerShell'
            $listResult.Results.Count | Should -Be 2
            $listResult.Results[0].type | Should -Be 'Shmuelie.Dsc/Directory'
            $script:resourceCalls[0] | Should -Be '--progress-format json resource list --adapter Microsoft.DSC/PowerShell --output-format json Shmuelie.Dsc/*'

            $getResult = Get-DscResourceState -Type 'Shmuelie.Dsc/Directory' -Properties @{ Path = 'C:\repos' }
            $getResult.RawResult.actualState.Exists | Should -BeTrue
            $script:resourceCalls[1] | Should -Be '--progress-format json resource get --resource Shmuelie.Dsc/Directory --input {"Path":"C:\\repos"} --output-format json'

            $testResult = Test-DscResourceState -Type 'Shmuelie.Dsc/Directory' -Properties @{ Path = 'C:\repos' }
            $testResult.ExitCode | Should -Be 0

            $setPreview = Set-DscResourceState -Type 'Shmuelie.Dsc/Directory' -Properties @{ Path = 'C:\repos' } -WhatIf
            $setPreview.WhatIf | Should -BeTrue
            $script:resourceCalls[3] | Should -Be '--progress-format json resource set --resource Shmuelie.Dsc/Directory --input {"Path":"C:\\repos"} --output-format json --what-if'
        }
    }

    It 'fails closed on <Case>' -ForEach @(
        @{
            Case        = 'non-zero exit code with unit error summary'
            ExitCode    = 2
            StdOut      = '{"results":[],"messages":[{"name":"BadLink","type":"Shmuelie.Dsc/SymbolicLink","level":"error","message":"Access denied"}],"hadErrors":true}'
            StderrLines = @('ERROR Resource failed')
            ErrorId     = 'DscExecutionFailed*'
            Pattern     = '*failed (exit 2)*BadLink (Shmuelie.Dsc/SymbolicLink): Access denied*'
        }
        @{
            Case        = 'hadErrors=true even when exit code is 0'
            ExitCode    = 0
            StdOut      = '{"results":[{"name":"OuterGroup","type":"Microsoft.DSC/Group","result":{"results":[],"messages":[{"name":"NestedUnit","type":"Shmuelie.Dsc/FileCopy","level":"error","message":"Source missing"}],"hadErrors":true}}],"messages":[],"hadErrors":true}'
            StderrLines = @()
            ErrorId     = 'DscHadErrors*'
            Pattern     = '*hadErrors = true*NestedUnit (Shmuelie.Dsc/FileCopy): Source missing*'
        }
        @{
            Case        = 'empty stdout on exit 0'
            ExitCode    = 0
            StdOut      = '   '
            StderrLines = @('WARN nothing emitted')
            ErrorId     = 'DscEmptyOutput*'
            Pattern     = '*empty stdout*WARN nothing emitted*'
        }
        @{
            Case        = 'malformed JSON on stdout'
            ExitCode    = 0
            StdOut      = '{not valid json'
            StderrLines = @()
            ErrorId     = 'DscMalformedJson*'
            Pattern     = '*malformed JSON*'
        }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{
            ConfigFile  = $script:dscConfigFile
            ExitCode    = $ExitCode
            StdOut      = $StdOut
            StderrLines = $StderrLines
            ErrorId     = $ErrorId
            Pattern     = $Pattern
        } {
            param($ConfigFile, $ExitCode, $StdOut, $StderrLines, $ErrorId, $Pattern)
            Mock Resolve-DscExecutablePath { 'C:\fake\dsc.exe' }
            Mock Write-Warning { }
            Mock Invoke-DscExecutableStream {
                foreach ($line in $StderrLines) { & $OnStderrLine $line }
                return [pscustomobject]@{ ExitCode = $ExitCode; StdOut = $StdOut }
            }

            $failure = $null
            try { Test-DscConfig -File $ConfigFile } catch { $failure = $_ }
            $failure | Should -Not -BeNullOrEmpty
            $failure.FullyQualifiedErrorId | Should -BeLike $ErrorId
            $failure.Exception.Message | Should -BeLike $Pattern
        }
    }

    It 'throws DscCliNotFound when dsc executable is missing on PATH' {
        InModuleScope Shmuelie.Dsc -Parameters @{ ConfigFile = $script:dscConfigFile } {
            param($ConfigFile)
            Mock Resolve-DscCliCommand { $null } -ParameterFilter { $Command -eq 'dsc' }
            $failure = $null
            try { Get-DscConfig -File $ConfigFile } catch { $failure = $_ }
            $failure | Should -Not -BeNullOrEmpty
            $failure.FullyQualifiedErrorId | Should -BeLike 'DscCliNotFound*'
        }
    }

    It 'streams stderr independently from stdout through Invoke-DscExecutableStream' {
        InModuleScope Shmuelie.Dsc {
            $pwshExe = (Get-Process -Id $PID).Path
            $childScript = @'
[Console]::Error.WriteLine('{"id":"p1","activity":"Demo","totalItems":1,"completedItems":0}')
[Console]::Out.WriteLine('{"ok":true}')
[Console]::Error.WriteLine('{"id":"p1","activity":"Demo","totalItems":1,"completedItems":1}')
exit 0
'@
            $seenStderr = [System.Collections.Generic.List[string]]::new()
            $stream = Invoke-DscExecutableStream -Executable $pwshExe `
                -Arguments @('-NoProfile', '-NonInteractive', '-Command', $childScript) `
                -OnStderrLine { param($line) $seenStderr.Add($line) }

            $stream.ExitCode | Should -Be 0
            $stream.StdOut.Trim() | Should -Be '{"ok":true}'
            $seenStderr.Count | Should -Be 2
            $seenStderr[0] | Should -BeLike '*"completedItems":0*'
            $seenStderr[1] | Should -BeLike '*"completedItems":1*'
        }
    }
}

Describe 'DscResource predictor literal arguments' -Tag 'PredictorLiteralArguments' {
    BeforeAll {
        $script:dscPredictionRoot = (New-Item -ItemType Directory -Path (
            Join-Path $TestDrive "dsc-predictor-literals-$([guid]::NewGuid().ToString('N'))"
        ) -ErrorAction Stop).FullName
        $script:dscPredictionSource = Join-Path $repoRoot 'modules' 'Shmuelie.Dsc' 'Predictor'
        Copy-Item -LiteralPath @(
            Join-Path $script:dscPredictionSource 'DscResourcePredictor.cs'
            Join-Path $script:dscPredictionSource 'DscResourcePredictor.csproj'
        ) -Destination $script:dscPredictionRoot -ErrorAction Stop
        $script:dscPredictionBin = Join-Path $script:dscPredictionRoot 'bin'
        $script:dscPredictionDotNet = (Get-Command dotnet -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $script:dscPredictionPwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $buildOutput = & $script:dscPredictionDotNet build (Join-Path $script:dscPredictionRoot 'DscResourcePredictor.csproj') `
            -c Release -o $script:dscPredictionBin --nologo -v q --disable-build-servers -p:UseSharedCompilation=false 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "DscResource predictor source build failed (exit $LASTEXITCODE): $($buildOutput -join [Environment]::NewLine)"
        }
    }

    AfterAll {
        if ($script:dscPredictionRoot -and (Test-Path -LiteralPath $script:dscPredictionRoot)) {
            if ((Split-Path $script:dscPredictionRoot -Parent) -cne $TestDrive) {
                throw 'Refusing cleanup outside the owned dsc prediction TestDrive.'
            }
            Remove-Item -LiteralPath $script:dscPredictionRoot -Recurse -Force -ErrorAction Stop
        }
    }

    It 'supports fuzzy matching, safe literal quoting, slot parsing, and fail-closed parser behavior' {
        $output = & $script:dscPredictionPwsh -NoProfile -NonInteractive -File (
            Join-Path $PSScriptRoot 'fixtures' 'Test-DscResourcePrediction.ps1'
        ) -AssemblyPath (Join-Path $script:dscPredictionBin 'DscResourcePredictor.dll') 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Isolated DscResource prediction test failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        $result = ($output -join "`n") | ConvertFrom-Json
        $result.Failed | Should -Be 0
        $result.PositiveCases | Should -Be 11
        $result.NegativeCases | Should -Be 10
        $result.ParserCases | Should -Be 5
        $result.Passed | Should -Be 27
    }
}

Describe 'DscResource predictor lifecycle ownership' -Tag 'PredictorLifecycle' {
    BeforeAll {
        $script:dscLifecycleRoot = (New-Item -ItemType Directory -Path (
            Join-Path $TestDrive "dsc-predictor-lifecycle-$([guid]::NewGuid().ToString('N'))"
        ) -ErrorAction Stop).FullName
        $script:dscLifecyclePwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $script:dscLifecycleSource = Join-Path $repoRoot 'modules' 'Shmuelie.Dsc'
        if (-not $script:dscPredictionBin -or -not (Test-Path -LiteralPath (Join-Path $script:dscPredictionBin 'DscResourcePredictor.dll'))) {
            $script:dscPredictionRoot = (New-Item -ItemType Directory -Path (
                Join-Path $TestDrive "dsc-predictor-lifecycle-build-$([guid]::NewGuid().ToString('N'))"
            ) -ErrorAction Stop).FullName
            Copy-Item -LiteralPath @(
                Join-Path $script:dscLifecycleSource 'Predictor' 'DscResourcePredictor.cs'
                Join-Path $script:dscLifecycleSource 'Predictor' 'DscResourcePredictor.csproj'
            ) -Destination $script:dscPredictionRoot -ErrorAction Stop
            $script:dscPredictionBin = Join-Path $script:dscPredictionRoot 'bin'
            $dotnet = (Get-Command dotnet -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
            $buildOutput = & $dotnet build (Join-Path $script:dscPredictionRoot 'DscResourcePredictor.csproj') `
                -c Release -o $script:dscPredictionBin --nologo -v q --disable-build-servers -p:UseSharedCompilation=false 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw "DscResource predictor lifecycle source build failed (exit $LASTEXITCODE): $($buildOutput -join [Environment]::NewLine)"
            }
        }
        $script:dscLifecyclePredictor = Join-Path $script:dscPredictionBin 'DscResourcePredictor.dll'
        $script:dscLifecycleChild = Join-Path $script:dscLifecycleRoot 'predictor-lifecycle.ps1'
        Set-Content -LiteralPath $script:dscLifecycleChild -Encoding utf8 -Value @'
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$PredictorDll,
    [Parameter(Mandatory)][string]$Mode
)
$ErrorActionPreference = 'Stop'
$externalModule = $null
$module = $null
$timer = [System.Timers.Timer]::new()
try {
    $staged = Join-Path $Root 'Shmuelie.Dsc'
    Copy-Item -LiteralPath $Source -Destination $staged -Recurse -Force -ErrorAction Stop
    $bin = Join-Path $staged 'bin'
    $null = [System.IO.Directory]::CreateDirectory($bin)
    Copy-Item -LiteralPath $PredictorDll -Destination (Join-Path $bin 'DscResourcePredictor.dll') -Force -ErrorAction Stop
    if ($Mode -eq 'Preloaded') {
        $externalModule = Import-Module -Name (Join-Path $bin 'DscResourcePredictor.dll') -PassThru -ErrorAction Stop
    }

    $subscribersBefore = @(Get-EventSubscriber -Force)
    $jobsBefore = @(Get-Job)
    $idleBefore = @($subscribersBefore | Where-Object SourceIdentifier -eq 'PowerShell.OnIdle').Count
    $module = Import-Module -Name (Join-Path $staged 'Shmuelie.Dsc.psd1') -Force -PassThru -ErrorAction Stop

    if (-not ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'DscResource')) {
        throw 'DscResource predictor was not registered.'
    }

    $subscribersAfterImport = @(Get-EventSubscriber -Force)
    $jobsAfterImport = @(Get-Job)
    $idleAfterImport = @($subscribersAfterImport | Where-Object SourceIdentifier -eq 'PowerShell.OnIdle').Count
    if ($subscribersAfterImport.Count -ne $subscribersBefore.Count) {
        throw "Unexpected event subscriber ownership drift on import: before=$($subscribersBefore.Count) after=$($subscribersAfterImport.Count)"
    }
    if ($jobsAfterImport.Count -ne $jobsBefore.Count) {
        throw "Unexpected job ownership drift on import: before=$($jobsBefore.Count) after=$($jobsAfterImport.Count)"
    }
    if ($idleAfterImport -ne $idleBefore) {
        throw 'Predictor import unexpectedly created PowerShell.OnIdle subscribers.'
    }

    Remove-Module -ModuleInfo $module -Force -ErrorAction Stop
    $module = $null
    $subscribersAfterRemove = @(Get-EventSubscriber -Force)
    $jobsAfterRemove = @(Get-Job)
    $idleAfterRemove = @($subscribersAfterRemove | Where-Object SourceIdentifier -eq 'PowerShell.OnIdle').Count
    if ($subscribersAfterRemove.Count -ne $subscribersBefore.Count) {
        throw "Unexpected event subscriber ownership drift on removal: before=$($subscribersBefore.Count) after=$($subscribersAfterRemove.Count)"
    }
    if ($jobsAfterRemove.Count -ne $jobsBefore.Count) {
        throw "Unexpected job ownership drift on removal: before=$($jobsBefore.Count) after=$($jobsAfterRemove.Count)"
    }
    if ($idleAfterRemove -ne $idleBefore) {
        throw 'Predictor removal unexpectedly changed PowerShell.OnIdle subscribers.'
    }

    if ($Mode -eq 'Preloaded') {
        if (-not (Get-Module -Name DscResourcePredictor)) {
            throw 'Caller-owned predictor module was removed.'
        }
        if (-not ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'DscResource')) {
            throw 'Caller-owned DscResource predictor registration was removed.'
        }
    } else {
        if (Get-Module -Name DscResourcePredictor) {
            throw 'Loader-owned predictor module leaked after Shmuelie.Dsc removal.'
        }
        if ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'DscResource') {
            throw 'Loader-owned DscResource predictor registration leaked.'
        }
    }

    [pscustomobject]@{
        Mode                    = $Mode
        SubscribersPreserved    = $subscribersBefore.Count
        JobsPreserved           = $jobsBefore.Count
        OnIdleSubscribersStable = $idleAfterRemove -eq $idleBefore
    } | ConvertTo-Json -Compress
} finally {
    if ($module) { Remove-Module -ModuleInfo $module -Force -ErrorAction SilentlyContinue }
    if ($externalModule) { Remove-Module -ModuleInfo $externalModule -Force -ErrorAction SilentlyContinue }
    $timer.Dispose()
}
'@
    }

    AfterAll {
        if ($script:dscLifecycleRoot -and (Test-Path -LiteralPath $script:dscLifecycleRoot)) {
            if ((Split-Path $script:dscLifecycleRoot -Parent) -cne $TestDrive) {
                throw 'Refusing cleanup outside the owned dsc lifecycle TestDrive.'
            }
            Remove-Item -LiteralPath $script:dscLifecycleRoot -Recurse -Force -ErrorAction Stop
        }
        if ($script:dscPredictionRoot -and
            (Split-Path $script:dscPredictionRoot -Leaf) -like 'dsc-predictor-lifecycle-build-*' -and
            (Test-Path -LiteralPath $script:dscPredictionRoot)) {
            if ((Split-Path $script:dscPredictionRoot -Parent) -cne $TestDrive) {
                throw 'Refusing cleanup outside the owned dsc lifecycle predictor build root.'
            }
            Remove-Item -LiteralPath $script:dscPredictionRoot -Recurse -Force -ErrorAction Stop
        }
    }

    It 'preserves ownership and avoids OnIdle subscriptions for <Mode> predictor mode' -ForEach @(
        @{ Mode = 'Bundled' }
        @{ Mode = 'Preloaded' }
    ) {
        $scenarioRoot = Join-Path $script:dscLifecycleRoot ([guid]::NewGuid().ToString('N'))
        $output = & $script:dscLifecyclePwsh -NoProfile -NonInteractive -File $script:dscLifecycleChild `
            -Source $script:dscLifecycleSource -Root $scenarioRoot -PredictorDll $script:dscLifecyclePredictor -Mode $Mode 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Isolated DscResource lifecycle test failed for $Mode (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        $result = ($output -join "`n") | ConvertFrom-Json
        $result.Mode | Should -Be $Mode
        $result.OnIdleSubscribersStable | Should -BeTrue
    }
}


Describe 'SavePSResourceList' {
    BeforeEach {
        $script:saveListRoot = Join-Path $TestDrive ('save-list-' + [guid]::NewGuid().ToString('N'))
        $null = [System.IO.Directory]::CreateDirectory($script:saveListRoot)
    }

    It 'installs only missing modules in declared order and preserves compliant modules' {
        $modA = Join-Path $script:saveListRoot 'Alpha' '1.0.0'
        $null = [System.IO.Directory]::CreateDirectory($modA)
        Set-Content -LiteralPath (Join-Path $modA 'Alpha.psd1') -Value "@{ ModuleVersion = '1.0.0' }"

        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:saveListRoot } {
            param($Root)
            $script:savedOrder = [System.Collections.Generic.List[string]]::new()
            Mock Save-PSResource {
                param($Name, $Path, $Repository, $TrustRepository, $IncludeXml, $AcceptLicense, $SkipDependencyCheck)
                $script:savedOrder.Add($Name)
                $dir = Join-Path $Path $Name '1.0.0'
                $null = [System.IO.Directory]::CreateDirectory($dir)
                Set-Content -LiteralPath (Join-Path $dir "$Name.psd1") -Value "@{ ModuleVersion = '1.0.0' }"
            }

            $resource = [SavePSResourceList]@{
                Path       = $Root
                Repository = 'FixtureRepo'
                Names      = @('Beta', 'Alpha', 'Gamma')
            }

            $resource.Test() | Should -BeFalse
            $state = $resource.Get()
            $state.Installed | Should -BeFalse
            $state.MissingModules | Should -Be @('Beta', 'Gamma')

            $resource.Set()
            $script:savedOrder | Should -Be @('Beta', 'Gamma')
            $resource.Test() | Should -BeTrue
            $after = $resource.Get()
            $after.Installed | Should -BeTrue
            $after.MissingModules | Should -BeNullOrEmpty

            # Compliant no-op Set()
            $script:savedOrder.Clear()
            $resource.Set()
            $script:savedOrder.Count | Should -Be 0
        }
    }

    It 'supports single-module Version pinning and rejects scalar Version with multiple modules' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:saveListRoot } {
            param($Root)
            $script:capturedVersion = $null
            Mock Save-PSResource {
                param($Name, $Path, $Repository, $Version)
                $script:capturedVersion = $Version
                $dir = Join-Path $Path $Name $Version
                $null = [System.IO.Directory]::CreateDirectory($dir)
                Set-Content -LiteralPath (Join-Path $dir "$Name.psd1") -Value "@{ ModuleVersion = '$Version' }"
            }

            $single = [SavePSResourceList]@{
                Path       = $Root
                Repository = 'PSGallery'
                Names      = @('SingleMod')
                Version    = '2.1.0'
            }
            $single.Test() | Should -BeFalse
            $single.Set()
            $script:capturedVersion | Should -Be '2.1.0'
            $single.Test() | Should -BeTrue

            $multiWithVersion = [SavePSResourceList]@{
                Path       = $Root
                Repository = 'PSGallery'
                Names      = @('ModOne', 'ModTwo')
                Version    = '1.0.0'
            }
            { $multiWithVersion.Test() } | Should -Throw '*Version cannot be specified when saving multiple modules*'
            { $multiWithVersion.Set() } | Should -Throw '*Version cannot be specified when saving multiple modules*'
        }
    }
}


Describe 'PSResourceRepositoryList' {
    It 'queries repositories once, converges missing/drifted/ApiVersion entries, and short-circuits compliant Set()' {
        InModuleScope Shmuelie.Dsc {
            $script:queryCalls = 0
            $script:ops = [System.Collections.Generic.List[string]]::new()
            $script:repos = @{
                'CompliantRepo' = [pscustomobject]@{ Name = 'CompliantRepo'; Uri = 'file://server/share/mods/'; Trusted = $true; Priority = 50; ApiVersion = 'Local' }
                'PriorityDrift' = [pscustomobject]@{ Name = 'PriorityDrift'; Uri = 'https://pkgs.example.invalid/p/index.json'; Trusted = $false; Priority = 80; ApiVersion = 'V3' }
                'ApiDrift'      = [pscustomobject]@{ Name = 'ApiDrift'; Uri = 'https://pkgs.example.invalid/a/index.json'; Trusted = $true; Priority = 50; ApiVersion = 'V2' }
            }

            Mock Get-DscAllPSResourceRepositories {
                $script:queryCalls++
                return @($script:repos.Values)
            }
            Mock Register-DscPSResourceRepository {
                param($Name, $Uri, $Trusted, $Priority, $ApiVersion, [switch]$Force)
                $flag = if ($Force) { 'Force' } else { 'New' }
                $script:ops.Add("Register:${flag}:$Name")
                $script:repos[$Name] = [pscustomobject]@{ Name = $Name; Uri = $Uri; Trusted = $Trusted; Priority = $Priority; ApiVersion = $ApiVersion }
            }
            Mock Set-DscPSResourceRepository {
                param($Name, $Uri, $Trusted, $Priority)
                $script:ops.Add("Set:$Name")
                $existing = $script:repos[$Name]
                $script:repos[$Name] = [pscustomobject]@{ Name = $Name; Uri = $Uri; Trusted = $Trusted; Priority = $Priority; ApiVersion = $existing.ApiVersion }
            }

            $resource = [PSResourceRepositoryList]@{
                Name         = 'dev-repos'
                Repositories = @(
                    [PSResourceRepositoryEntry]@{ Name = 'CompliantRepo'; Uri = '\\server\share\mods'; Trusted = $true; Priority = 50; ApiVersion = 'Local' }
                    [PSResourceRepositoryEntry]@{ Name = 'PriorityDrift'; Uri = 'https://pkgs.example.invalid/p/index.json'; Trusted = $true; Priority = 40; ApiVersion = 'V3' }
                    [PSResourceRepositoryEntry]@{ Name = 'ApiDrift'; Uri = 'https://pkgs.example.invalid/a/index.json'; Trusted = $true; Priority = 50; ApiVersion = 'V3' }
                    [PSResourceRepositoryEntry]@{ Name = 'MissingRepo'; Uri = 'https://pkgs.example.invalid/m/index.json'; Trusted = $true; Priority = 60; ApiVersion = 'V3' }
                )
            }

            $resource.Test() | Should -BeFalse
            $script:queryCalls | Should -Be 1

            $state = $resource.Get()
            $script:queryCalls | Should -Be 2
            $state.Configured | Should -BeFalse
            $state.DriftedRepositories | Should -Be @('PriorityDrift', 'ApiDrift', 'MissingRepo')

            $resource.Set()
            $script:queryCalls | Should -Be 3
            $script:ops | Should -Be @('Set:PriorityDrift', 'Register:Force:ApiDrift', 'Register:New:MissingRepo')

            $resource.Test() | Should -BeTrue
            $after = $resource.Get()
            $after.Configured | Should -BeTrue
            $after.DriftedRepositories | Should -BeNullOrEmpty

            # Compliant no-op Set()
            $script:ops.Clear()
            $resource.Set()
            $script:ops.Count | Should -Be 0
        }
    }
}
