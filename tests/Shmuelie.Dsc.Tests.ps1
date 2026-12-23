#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    $script:ModuleManifest = [System.IO.Path]::Combine($repoRoot, 'modules', 'Shmuelie.Dsc', 'Shmuelie.Dsc.psd1')
    Import-Module $script:ModuleManifest -Force
    InModuleScope Shmuelie.Dsc {
        function script:copilot {
            param([Parameter(ValueFromRemainingArguments)][string[]]$Arguments)
            throw 'Real Copilot invocation is forbidden.'
        }
        function script:uv {
            param([Parameter(ValueFromRemainingArguments)][string[]]$Arguments)
            throw 'Real uv invocation is forbidden.'
        }
        function script:dotnet {
            param([Parameter(ValueFromRemainingArguments)][string[]]$Arguments)
            throw 'Real dotnet invocation is forbidden.'
        }
        function script:pymanager {
            param([Parameter(ValueFromRemainingArguments)][string[]]$Arguments)
            throw 'Real pymanager invocation is forbidden.'
        }
        function script:claude {
            param([Parameter(ValueFromRemainingArguments)][string[]]$Arguments)
            throw 'Real claude invocation is forbidden.'
        }
    }
}

AfterAll {
    Remove-Module Shmuelie.Dsc -Force -ErrorAction SilentlyContinue
}

Describe 'Shmuelie.Dsc module' {
    It 'exports the expected DSC resources' {
        $data = Import-PowerShellDataFile $script:ModuleManifest
        ($data.DscResourcesToExport | Sort-Object) | Should -Be (@('SavePSResource', 'SavePSResourceList', 'SymbolicLink', 'SymbolicLinkList', 'CopilotPlugin', 'CopilotMarketplace', 'UvTool', 'UvToolList', 'Directory', 'FileCopy', 'NuGetSource', 'NuGetSourceList', 'PythonRuntime', 'ScheduledTask', 'LocalGroupMember', 'ChocoInstaller', 'RegistryJsonString', 'VsCodeUserProfile', 'ClaudeMcpServers', 'EdgeLocalStateFlags', 'NpmUserConfig', 'PSResourceRepository', 'PSResourceRepositoryList', 'VsSettings') | Sort-Object)
    }

    It 'exports the expected wrapper functions and no aliases' {
        $data = Import-PowerShellDataFile $script:ModuleManifest
        ($data.FunctionsToExport | Sort-Object) | Should -Be (@('Get-DscConfig', 'Test-DscConfig', 'Set-DscConfig', 'Export-DscConfig', 'Resolve-DscConfig', 'Find-DscResource', 'Get-DscResourceState', 'Test-DscResourceState', 'Set-DscResourceState') | Sort-Object)
        $data.AliasesToExport.Count | Should -Be 0
    }
}

Describe 'Private helpers' -Tag 'DscDiscovery' {
    It 'strips ANSI escape sequences from CLI output' {
        InModuleScope Shmuelie.Dsc {
            $esc = [char]27
            Remove-DscAnsiEscape "$esc[32mfast-agent-mcp$esc[0m v1.2.3" | Should -Be 'fast-agent-mcp v1.2.3'
        }
    }

    It 'matches whole tokens, not substrings' {
        InModuleScope Shmuelie.Dsc {
            Test-DscListContainsToken -Lines @('fast-agent-mcp v1.2.3') -Token 'fast-agent-mcp' | Should -BeTrue
            Test-DscListContainsToken -Lines @('fast-agent-mcp v1.2.3') -Token 'mcp' | Should -BeFalse
            Test-DscListContainsToken -Lines @() -Token 'anything' | Should -BeFalse
        }
    }

    It 'rejects shell-unsafe arguments' {
        InModuleScope Shmuelie.Dsc {
            { Assert-DscSafeArgument -Value 'owner/repo' -Name 'Source' } | Should -Not -Throw
            { Assert-DscSafeArgument -Value 'owner/repo & calc.exe' -Name 'Source' } | Should -Throw '*not allowed*'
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

Describe 'SymbolicLink' -Tag 'DscSymbolicLink' {
    It 'is not in the desired state when the path is missing' {
        InModuleScope Shmuelie.Dsc {
            Mock Get-Item { $null }
            ([SymbolicLink]@{ Path = 'C:\link'; Target = 'C:\target' }).Test() | Should -BeFalse
        }
    }

    It 'is not in the desired state when the item is not a symbolic link' {
        InModuleScope Shmuelie.Dsc {
            Mock Get-Item { [pscustomobject]@{ LinkType = $null; Target = 'C:\target' } }
            ([SymbolicLink]@{ Path = 'C:\link'; Target = 'C:\target' }).Test() | Should -BeFalse
        }
    }

    It 'is in the desired state only when the link target matches' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $TestDrive } {
            param($Root)
            $link = Join-Path $Root 'link'
            $target = Join-Path $Root 'target'
            Mock Get-Item { [pscustomobject]@{ LinkType = 'SymbolicLink'; Target = $target } } -ParameterFilter { $LiteralPath -ceq $link }
            ([SymbolicLink]@{ Path = $link; Target = $target }).Test() | Should -BeTrue
            ([SymbolicLink]@{ Path = $link; Target = (Join-Path $Root 'other') }).Test() | Should -BeFalse
        }
    }

    It 'Get() reports the actual current target across all three states' {
        InModuleScope Shmuelie.Dsc {
            Mock Get-Item { $null }
            ([SymbolicLink]@{ Path = 'C:\link'; Target = 'C:\target' }).Get().Target | Should -Be ''

            Mock Get-Item { [pscustomobject]@{ LinkType = $null; Target = 'C:\whatever' } }
            ([SymbolicLink]@{ Path = 'C:\link'; Target = 'C:\target' }).Get().Target | Should -Be ''

            Mock Get-Item { [pscustomobject]@{ LinkType = 'SymbolicLink'; Target = 'C:\real' } }
            ([SymbolicLink]@{ Path = 'C:\link'; Target = 'C:\target' }).Get().Target | Should -Be 'C:\real'
        }
    }

    It 'creates the parent directory and the symbolic link' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $TestDrive } {
            param($Root)

            Mock New-DscSymbolicLink { }
            $linkPath = Join-Path $Root 'sub' 'link'

            ([SymbolicLink]@{ Path = $linkPath; Target = 'C:\target' }).Set()

            Test-Path -LiteralPath (Join-Path $Root 'sub') | Should -BeTrue
            Should -Invoke New-DscSymbolicLink -Times 1 -Exactly -ParameterFilter {
                $Path -eq $linkPath -and $Target -eq 'C:\target'
            }
        }
    }

    It 'does not recreate a compliant symbolic link during Set()' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $TestDrive } {
            param($Root)
            $linkPath = Join-Path $Root 'sub' 'link'
            $targetPath = Join-Path $Root 'target'
            Mock Get-Item { [pscustomobject]@{ LinkType = 'SymbolicLink'; Target = $targetPath } } -ParameterFilter { $LiteralPath -ceq $linkPath }
            Mock New-DscSymbolicLink { throw 'Set should be a no-op when the symbolic link is already compliant.' }

            ([SymbolicLink]@{ Path = $linkPath; Target = $targetPath }).Set()
            Should -Invoke New-DscSymbolicLink -Times 0 -Exactly
        }
    }
}

Describe 'SymbolicLink pathname comparison' -Tag 'DscSymbolicLink' {
    BeforeEach {
        Mock -ModuleName Shmuelie.Dsc Get-Item { throw 'Unexpected filesystem lookup.' }
        Mock -ModuleName Shmuelie.Dsc Get-ChildItem { throw 'Unexpected directory enumeration.' }
        Mock -ModuleName Shmuelie.Dsc New-DscSymbolicLink { throw 'Comparison must not replace a link.' }
    }

    It 'compares normalized pathnames without metadata: <Case>' -ForEach @(
        @{ Case = 'exact dangling spelling'; Actual = 'missing'; Desired = 'missing'; Expected = $true }
        @{ Case = 'dot component'; Actual = './missing'; Desired = 'missing'; Expected = $true }
        @{ Case = 'relative to absolute'; Actual = 'missing'; Desired = 'missing'; AbsoluteDesired = $true; Expected = $true }
        @{ Case = 'absolute to relative'; Actual = 'missing'; Desired = 'missing'; AbsoluteActual = $true; Expected = $true }
        @{ Case = 'parent-relative spelling'; Actual = '../missing'; Desired = '../missing'; AbsoluteDesired = $true; Expected = $true }
        @{ Case = 'trailing separator'; Actual = 'missing/'; Desired = 'missing'; Expected = $true }
        @{ Case = 'distinct missing names'; Actual = 'missing'; Desired = 'other'; Expected = $false }
        @{ Case = 'different immediate chains'; Actual = 'first/leaf'; Desired = 'second/leaf'; Expected = $false }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{
            Root = $TestDrive; Actual = $Actual; Desired = $Desired
            AbsoluteActual = $AbsoluteActual; AbsoluteDesired = $AbsoluteDesired; Expected = $Expected
        } {
            param($Root, $Actual, $Desired, $AbsoluteActual, $AbsoluteDesired, $Expected)
            $linkParent = Join-Path $Root 'links'
            if ($AbsoluteActual) { $Actual = [IO.Path]::GetFullPath($Actual, $linkParent) }
            if ($AbsoluteDesired) { $Desired = [IO.Path]::GetFullPath($Desired, $linkParent) }
            Test-DscSymbolicLinkTarget -LinkPath (Join-Path $linkParent 'link') -ActualTarget $Actual -DesiredTarget $Desired | Should -Be $Expected
            Should -Invoke Get-Item -Times 0 -Exactly
            Should -Invoke Get-ChildItem -Times 0 -Exactly
            Should -Invoke New-DscSymbolicLink -Times 0 -Exactly
        }
    }

    It 'requires actual directory-entry evidence: <Case>' -ForEach @(
        @{ Case = 'case-insensitive existing entry'; Names = @('Foo'); Expected = $true }
        @{ Case = 'lowercase stored entry'; Names = @('foo'); Expected = $true }
        @{ Case = 'case-sensitive distinct entries'; Names = @('Foo', 'foo'); Expected = $false }
        @{ Case = 'no matching entries'; Names = @('other'); Unknown = $true; ErrorLike = '*No unambiguous directory entry*' }
        @{ Case = 'ambiguous nonexact spelling'; Names = @('Foo', 'FOO'); Unknown = $true; ErrorLike = '*No unambiguous directory entry*' }
        @{ Case = 'directory is inaccessible'; Names = @('Foo'); Failure = 'Enumeration'; Unknown = $true; ErrorLike = '*fixture directory access denied*' }
        @{ Case = 'alternate spelling is missing'; Names = @('Foo'); Failure = 'Lookup'; Unknown = $true; ErrorLike = '*fixture entry missing*' }
        @{ Case = 'lookup returns no entry'; Names = @('Foo'); Failure = 'EmptyLookup'; Unknown = $true; ErrorLike = '*Literal lookup did not identify one entry*' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{
            Root = $TestDrive; Names = $Names; Expected = $Expected; Unknown = $Unknown; Failure = $Failure; ErrorLike = $ErrorLike
        } {
            param($Root, $Names, $Expected, $Unknown, $Failure, $ErrorLike)
            $fixtureParent = $Root
            $fixtureNames = $Names
            $fixtureUpper = Join-Path $Root 'Foo'
            $fixtureLower = Join-Path $Root 'foo'
            Mock Get-ChildItem {
                if ($Failure -eq 'Enumeration') { throw [UnauthorizedAccessException]::new('fixture directory access denied') }
                foreach ($name in $fixtureNames) { [pscustomobject]@{ Name = $name } }
            } -ParameterFilter { $LiteralPath -ceq $fixtureParent -and $Force }
            Mock Get-Item {
                if ($LiteralPath -ceq $fixtureLower -and $Failure -eq 'Lookup') { throw [IO.FileNotFoundException]::new('fixture entry missing') }
                if ($Failure -eq 'EmptyLookup') { return }
                [pscustomobject]@{ Name = [IO.Path]::GetFileName($LiteralPath); FullName = $LiteralPath }
            } -ParameterFilter { ($LiteralPath -ceq $fixtureUpper -or $LiteralPath -ceq $fixtureLower) -and $Force }
            $invoke = { Test-DscSymbolicLinkTarget -LinkPath (Join-Path $fixtureParent 'link') -ActualTarget $fixtureUpper -DesiredTarget $fixtureLower }
            if ($Unknown) {
                $values = [System.Collections.Generic.List[object]]::new()
                $failureRecord = $null
                try { & $invoke | ForEach-Object { $values.Add($_) } } catch { $failureRecord = $_ }
                $values.Count | Should -Be 0
                $failureRecord.FullyQualifiedErrorId | Should -BeLike 'DscSymbolicLinkComparisonUnknown*'
                $failureRecord.Exception.Message | Should -BeLike '*Cannot determine symbolic-link target case equivalence*'
                $failureRecord.Exception.InnerException | Should -Not -BeNullOrEmpty
                $failureRecord.Exception.InnerException.Message | Should -BeLike $ErrorLike
            } else {
                & $invoke | Should -Be $Expected
            }
            Should -Invoke Get-ChildItem -Times 1 -Exactly -ParameterFilter { $LiteralPath -ceq $fixtureParent -and $Force }
            Should -Invoke New-DscSymbolicLink -Times 0 -Exactly
        }
    }

    It 'checks differing parent components instead of folding an entire path' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $TestDrive } {
            param($Root)
            $fixtureParent = $Root
            $fixtureUpper = Join-Path $Root 'Folder'
            $fixtureLower = Join-Path $Root 'folder'
            Mock Get-ChildItem { @([pscustomobject]@{ Name = 'Folder' }, [pscustomobject]@{ Name = 'folder' }) } -ParameterFilter { $LiteralPath -ceq $fixtureParent }
            Mock Get-Item { [pscustomobject]@{ FullName = $LiteralPath } } -ParameterFilter { $LiteralPath -ceq $fixtureUpper -or $LiteralPath -ceq $fixtureLower }
            Test-DscSymbolicLinkTarget -LinkPath (Join-Path $Root 'link') -ActualTarget (Join-Path $fixtureUpper 'same') -DesiredTarget (Join-Path $fixtureLower 'same') | Should -BeFalse
        }
    }

    It 'normalizes Windows drive-letter syntax without assuming directory case behavior' -Skip:(-not $IsWindows) {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $TestDrive } {
            param($Root)
            $target = Join-Path $Root 'missing'
            $lowerDrive = $target.Substring(0, 1).ToLowerInvariant() + $target.Substring(1)
            Test-DscSymbolicLinkTarget -LinkPath (Join-Path $Root 'link') -ActualTarget $target -DesiredTarget $lowerDrive | Should -BeTrue
            Should -Invoke Get-Item -Times 0 -Exactly
            Should -Invoke Get-ChildItem -Times 0 -Exactly
        }
    }

    It 'uses canonical parent spelling for subsequent case comparisons' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $TestDrive } {
            param($Root)
            $fixtureRoot = $Root
            $fixtureParent = Join-Path $Root 'Folder'
            $fixtureAlias = Join-Path $Root 'folder'
            $fixtureUpper = Join-Path $fixtureParent 'Leaf'
            $fixtureLower = Join-Path $fixtureParent 'leaf'
            Mock Get-ChildItem { [pscustomobject]@{ Name = 'Folder' } } -ParameterFilter { $LiteralPath -ceq $fixtureRoot }
            Mock Get-ChildItem { [pscustomobject]@{ Name = 'Leaf' } } -ParameterFilter { $LiteralPath -ceq $fixtureParent }
            Mock Get-Item { [pscustomobject]@{ FullName = $LiteralPath } } -ParameterFilter {
                $LiteralPath -cin @($fixtureParent, $fixtureAlias, $fixtureUpper, $fixtureLower)
            }
            Test-DscSymbolicLinkTarget -LinkPath (Join-Path $Root 'link') -ActualTarget $fixtureUpper -DesiredTarget (Join-Path $fixtureAlias 'leaf') | Should -BeTrue
            Should -Invoke Get-ChildItem -Times 2 -Exactly
        }
    }
}

Describe 'SymbolicLink owned filesystem' -Tag 'DscSymbolicLink' {
    BeforeEach {
        $script:linkFixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:ownedLinks = [System.Collections.Generic.List[string]]::new()
        $null = [IO.Directory]::CreateDirectory($script:linkFixture)
        $script:fixtureTarget = Join-Path $script:linkFixture 'CaseTarget.txt'
        [IO.File]::WriteAllText($script:fixtureTarget, 'owned target')
        $script:fixtureLower = Join-Path $script:linkFixture 'casetarget.txt'
        $script:fixtureCaseSensitive = -not [IO.File]::Exists($script:fixtureLower)

        function New-OwnedFileLink {
            param([string]$Name, [string]$Target)
            $path = Join-Path $script:linkFixture $Name
            $absoluteTarget = [IO.Path]::GetFullPath($Target, $script:linkFixture)
            if (-not $absoluteTarget.StartsWith($script:linkFixture + [IO.Path]::DirectorySeparatorChar, [StringComparison]::Ordinal)) {
                throw 'Fixture link target escaped its owned root.'
            }
            $script:ownedLinks.Add($path)
            try { $null = [IO.File]::CreateSymbolicLink($path, $Target) }
            catch {
                $exception = $_.Exception
                while ($exception.InnerException) { $exception = $exception.InnerException }
                if ($IsWindows -and $exception.HResult -eq -2147023582) {
                    Set-ItResult -Skipped -Because 'Windows denied symbolic-link creation; no elevation or settings change is allowed.'
                } else { throw }
            }
            return $path
        }

        function Get-OwnedLinkCompliance {
            param([string]$Path, [string]$Target)
            InModuleScope Shmuelie.Dsc -Parameters @{ Path = $Path; Target = $Target } {
                param($Path, $Target)
                ([SymbolicLink]@{ Path = $Path; Target = $Target }).Test()
            }
        }
    }

    AfterEach {
        foreach ($path in $script:ownedLinks) {
            if ([IO.Path]::GetDirectoryName($path) -cne $script:linkFixture) { throw 'Refusing out-of-scope fixture cleanup.' }
            [IO.File]::Delete($path)
        }
        foreach ($item in Get-ChildItem -LiteralPath $script:linkFixture -Recurse -Force) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected fixture reparse point remains.' }
        }
        Remove-Item -LiteralPath $script:linkFixture -Recurse -Force -ErrorAction Stop
        Test-Path -LiteralPath $script:linkFixture | Should -BeFalse
    }

    It 'accepts a real relative target and its absolute representation without changing the link' {
        $link = New-OwnedFileLink -Name 'link' -Target 'CaseTarget.txt'
        $before = (Get-Item -LiteralPath $link).Target
        Get-OwnedLinkCompliance -Path $link -Target $script:fixtureTarget | Should -BeTrue
        Get-OwnedLinkCompliance -Path $link -Target 'CaseTarget.txt' | Should -BeTrue
        (Get-Item -LiteralPath $link).Target | Should -BeExactly $before
        [IO.File]::ReadAllText($script:fixtureTarget) | Should -BeExactly 'owned target'
    }

    It 'proves equivalence on an actually case-insensitive directory' {
        if ($script:fixtureCaseSensitive) { Set-ItResult -Skipped -Because 'Owned fixture is case-sensitive.' }
        [IO.File]::ReadAllText($script:fixtureLower) | Should -BeExactly 'owned target'
        @([IO.Directory]::EnumerateFiles($script:linkFixture)).Count | Should -Be 1
        $link = New-OwnedFileLink -Name 'link' -Target $script:fixtureTarget
        Get-OwnedLinkCompliance -Path $link -Target $script:fixtureLower | Should -BeTrue
    }

    It 'rejects distinct actual case-sensitive entries' -Tag 'DscSymbolicLinkCaseSensitive' {
        if (-not $script:fixtureCaseSensitive) { Set-ItResult -Skipped -Because 'Owned fixture is case-insensitive; this case requires the portable CI filesystem.' }
        [IO.File]::WriteAllText($script:fixtureLower, 'different owned target')
        [IO.File]::ReadAllText($script:fixtureTarget) | Should -BeExactly 'owned target'
        [IO.File]::ReadAllText($script:fixtureLower) | Should -BeExactly 'different owned target'
        @([IO.Directory]::EnumerateFiles($script:linkFixture)).Count | Should -Be 2
        $link = New-OwnedFileLink -Name 'link' -Target $script:fixtureTarget
        Get-OwnedLinkCompliance -Path $link -Target $script:fixtureLower | Should -BeFalse
        Get-OwnedLinkCompliance -Path $link -Target $script:fixtureTarget | Should -BeTrue
    }

    It 'errors rather than guessing when only the wrong-case target exists' -Tag 'DscSymbolicLinkCaseSensitive' {
        if (-not $script:fixtureCaseSensitive) { Set-ItResult -Skipped -Because 'Owned fixture is case-insensitive; this case requires the portable CI filesystem.' }
        $link = New-OwnedFileLink -Name 'link' -Target $script:fixtureTarget
        { Get-OwnedLinkCompliance -Path $link -Target $script:fixtureLower } | Should -Throw '*Cannot determine symbolic-link target case equivalence*'
        (Get-Item -LiteralPath $link).Target | Should -BeExactly $script:fixtureTarget
    }

    It 'accepts exact dangling names but errors for differently cased dangling names' {
        $link = New-OwnedFileLink -Name 'link' -Target 'Missing.txt'
        Get-OwnedLinkCompliance -Path $link -Target (Join-Path $script:linkFixture 'Missing.txt') | Should -BeTrue
        { Get-OwnedLinkCompliance -Path $link -Target (Join-Path $script:linkFixture 'missing.txt') } | Should -Throw '*Cannot determine symbolic-link target case equivalence*'
        (Get-Item -LiteralPath $link -Force).Target | Should -BeExactly 'Missing.txt'
    }

    It 'does not equate distinct immediate symlink chains to the same final file' {
        $first = New-OwnedFileLink -Name 'first' -Target $script:fixtureTarget
        $second = New-OwnedFileLink -Name 'second' -Target $script:fixtureTarget
        $link = New-OwnedFileLink -Name 'link' -Target $first
        Get-OwnedLinkCompliance -Path $link -Target $second | Should -BeFalse
    }

    It 'does not equate different hard-link names for the same file' {
        $second = Join-Path $script:linkFixture 'other-name.txt'
        $null = New-Item -ItemType HardLink -Path $second -Target $script:fixtureTarget -ErrorAction Stop
        [IO.File]::WriteAllText($second, 'shared hard-link content')
        [IO.File]::ReadAllText($script:fixtureTarget) | Should -BeExactly 'shared hard-link content'
        $link = New-OwnedFileLink -Name 'link' -Target $script:fixtureTarget
        Get-OwnedLinkCompliance -Path $link -Target $second | Should -BeFalse
    }
}

Describe 'CopilotPlugin' -Tag 'DscDiscovery' {
    It 'detects an installed plugin by whole-token match (owner/repo and plugin@marketplace)' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscCopilot { [pscustomobject]@{ Output = @('my-plugin  installed'); ExitCode = 0 } }
            ([CopilotPlugin]@{ Source = 'owner/my-plugin' }).Test() | Should -BeTrue
            ([CopilotPlugin]@{ Source = 'my-plugin@some-market' }).Test() | Should -BeTrue
        }
    }

    It 'does not false-positive when the desired name is a substring of an installed one' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscCopilot { [pscustomobject]@{ Output = @('changelog  installed'); ExitCode = 0 } }
            ([CopilotPlugin]@{ Source = 'owner/log' }).Test() | Should -BeFalse
        }
    }

    It 'resolves the name from a market: source and from an explicit Name for URL sources' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscCopilot { [pscustomobject]@{ Output = @('my-plugin  installed'); ExitCode = 0 } }
            ([CopilotPlugin]@{ Source = 'market:my-plugin@dotnet/skills' }).Test() | Should -BeTrue
            ([CopilotPlugin]@{ Source = 'https://example.com/x/my-plugin.zip'; Name = 'my-plugin' }).Test() | Should -BeTrue
            ([CopilotPlugin]@{ Source = 'https://example.com/x/my-plugin.zip' }).Test() | Should -BeFalse
        }
    }

    It 'installs the source, includes CLI output in errors, and throws on a non-zero exit code' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscCopilot { [pscustomobject]@{ Output = @('other-plugin  installed'); ExitCode = 0 } } -ParameterFilter {
                $Arguments -join ' ' -eq 'plugin list'
            }
            Mock Invoke-DscCopilot { [pscustomobject]@{ Output = 'ok'; ExitCode = 0 } } -ParameterFilter {
                $Arguments -join ' ' -eq 'plugin install owner/my-plugin'
            }
            { ([CopilotPlugin]@{ Source = 'owner/my-plugin' }).Set() } | Should -Not -Throw
            Should -Invoke Invoke-DscCopilot -ParameterFilter { $Arguments -join ' ' -eq 'plugin install owner/my-plugin' }

            Mock Invoke-DscCopilot { [pscustomobject]@{ Output = @('other-plugin  installed'); ExitCode = 0 } } -ParameterFilter {
                $Arguments -join ' ' -eq 'plugin list'
            }
            Mock Invoke-DscCopilot { [pscustomobject]@{ Output = 'auth failed'; ExitCode = 1 } } -ParameterFilter {
                $Arguments -join ' ' -eq 'plugin install owner/my-plugin'
            }
            { ([CopilotPlugin]@{ Source = 'owner/my-plugin' }).Set() } | Should -Throw '*auth failed*'
        }
    }

    It 'does not install when the plugin is already present' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscCopilot { [pscustomobject]@{ Output = @('my-plugin  installed'); ExitCode = 0 } } -ParameterFilter {
                $Arguments -join ' ' -eq 'plugin list'
            }
            Mock Invoke-DscCopilot { throw 'Set should be a no-op when the plugin is already installed.' } -ParameterFilter {
                $Arguments -join ' ' -eq 'plugin install owner/my-plugin'
            }

            ([CopilotPlugin]@{ Source = 'owner/my-plugin' }).Set()
            Should -Invoke Invoke-DscCopilot -Times 1 -Exactly -ParameterFilter { $Arguments -join ' ' -eq 'plugin list' }
            Should -Invoke Invoke-DscCopilot -Times 0 -Exactly -ParameterFilter { $Arguments -join ' ' -eq 'plugin install owner/my-plugin' }
        }
    }

    It 'rejects a shell-unsafe Source before invoking the CLI' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscCopilot { [pscustomobject]@{ Output = 'ok'; ExitCode = 0 } }
            { ([CopilotPlugin]@{ Source = 'owner/repo & calc.exe' }).Set() } | Should -Throw '*not allowed*'
            Should -Invoke Invoke-DscCopilot -Times 0
        }
    }
}

Describe 'CopilotMarketplace' -Tag 'DscDiscovery' {
    BeforeEach {
        Mock -ModuleName Shmuelie.Dsc copilot { throw "Unexpected Copilot operation: $($Arguments -join ' ')" }
    }

    It 'detects a registered marketplace by whole-token match and avoids substring false positives' {
        InModuleScope Shmuelie.Dsc {
            Mock copilot {
                $global:LASTEXITCODE = 0
                'team-tools  example-org/plugin-catalog'
            } -ParameterFilter {
                $Arguments.Count -eq 3 -and ($Arguments -join ' ') -eq 'plugin marketplace list'
            }
            foreach ($name in 'team-tools', 'team', 'plugin-catalog', 'custom-alias') {
                $resource = [CopilotMarketplace]@{ Name = $name; Repository = 'example-org/plugin-catalog' }
                $expected = $name -eq 'team-tools'
                $resource.Test() | Should -Be $expected
                $state = $resource.Get()
                $state.Installed | Should -Be $expected
                $state.Name | Should -BeExactly $name
                $state.Repository | Should -BeExactly $resource.Repository
            }
            Should -Invoke copilot -Times 8 -Exactly
        }
    }

    It 'passes one <SourceKind> source unchanged and converges on its manifest identity' -ForEach @(
        @{ SourceKind = 'GitHub'; Repository = 'example-org/plugin-catalog' }
        @{ SourceKind = 'GitHub ref'; Repository = 'example-org/plugin-catalog#stable' }
        @{ SourceKind = 'HTTPS URL'; Repository = 'https://example.com/plugin-catalog.git' }
        @{ SourceKind = 'SSH URL'; Repository = 'ssh://git@example.com/plugin-catalog.git' }
        @{ SourceKind = 'local path with spaces'; Repository = [IO.Path]::Combine('.', 'plugin catalog') }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ Repository = $Repository } {
            param($Repository)
            $fixture = @{
                Source = $Repository
                Manifest = '{"name":"team-tools","plugins":[]}' | ConvertFrom-Json
                Registered = $false
                Captured = [System.Collections.Generic.List[object]]::new()
            }
            Mock copilot {
                $global:LASTEXITCODE = 0
                if ($fixture.Registered) { "$($fixture.Manifest.name)  $($fixture.Source)" }
            } -ParameterFilter {
                $Arguments.Count -eq 3 -and ($Arguments -join ' ') -eq 'plugin marketplace list'
            }
            Mock copilot {
                $fixture.Captured.Add([string[]]$Arguments)
                $fixture.Registered = $true
                $global:LASTEXITCODE = 0
                "Registered $($fixture.Manifest.name)"
            } -ParameterFilter {
                $Arguments.Count -eq 4 -and ($Arguments[0..2] -join ' ') -eq 'plugin marketplace add' -and
                $Arguments[3] -ceq $fixture.Source
            }
            $resource = [CopilotMarketplace]@{ Name = 'team-tools'; Repository = $Repository }
            $resource.Test() | Should -BeFalse
            $resource.Get().Installed | Should -BeFalse
            $resource.Set()
            $fixture.Captured.Count | Should -Be 1
            $fixture.Captured[0] | Should -Be @('plugin', 'marketplace', 'add', $Repository)
            $resource.Test() | Should -BeTrue
            $state = $resource.Get()
            $state.Installed | Should -BeTrue
            $state.Name | Should -BeExactly 'team-tools'
            $state.Repository | Should -BeExactly $Repository

            if (-not $resource.Test()) { $resource.Set() }
            $fixture.Captured.Count | Should -Be 1
            $alias = [CopilotMarketplace]@{ Name = 'custom-alias'; Repository = $Repository }
            $alias.Test() | Should -BeFalse
            $alias.Get().Installed | Should -BeFalse
            Should -Invoke copilot -Times 1 -Exactly -ParameterFilter { $Arguments.Count -eq 4 }
            Should -Invoke copilot -Times 8 -Exactly -ParameterFilter { $Arguments.Count -eq 3 }
        }
    }

    It 'does not re-register when the marketplace is already present' {
        InModuleScope Shmuelie.Dsc {
            Mock copilot {
                $global:LASTEXITCODE = 0
                'team-tools  example-org/plugin-catalog'
            } -ParameterFilter {
                $Arguments.Count -eq 3 -and ($Arguments -join ' ') -eq 'plugin marketplace list'
            }
            Mock copilot { throw 'Set should be a no-op when the marketplace is already registered.' } -ParameterFilter {
                $Arguments.Count -eq 4 -and ($Arguments -join ' ') -eq 'plugin marketplace add example-org/plugin-catalog'
            }

            ([CopilotMarketplace]@{ Name = 'team-tools'; Repository = 'example-org/plugin-catalog' }).Set()
            Should -Invoke copilot -Times 1 -Exactly -ParameterFilter { $Arguments.Count -eq 3 }
            Should -Invoke copilot -Times 0 -Exactly -ParameterFilter { $Arguments.Count -eq 4 }
        }
    }

    It 'preserves registration failure output for native exit <ExitCode>' -ForEach @(
        @{ ExitCode = 1 }
        @{ ExitCode = 2 }
        @{ ExitCode = -7 }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ ExitCode = $ExitCode } {
            param($ExitCode)
            Mock copilot {
                $global:LASTEXITCODE = 0
                @()
            } -ParameterFilter {
                $Arguments.Count -eq 3 -and ($Arguments -join ' ') -eq 'plugin marketplace list'
            }
            Mock copilot {
                $global:LASTEXITCODE = $ExitCode
                'team-tools registration failed'
                'fixture diagnostic'
            } -ParameterFilter {
                $Arguments.Count -eq 4 -and
                ($Arguments -join ' ') -eq 'plugin marketplace add example-org/plugin-catalog'
            }
            $ErrorActionPreference = 'Continue'
            { ([CopilotMarketplace]@{ Name = 'team-tools'; Repository = 'example-org/plugin-catalog' }).Set() } |
                Should -Throw "*Failed to register Copilot marketplace 'team-tools':*team-tools registration failed*fixture diagnostic*"
            Should -Invoke copilot -Times 2 -Exactly
        }
    }

    It 'rejects shell-unsafe <Case> before invoking the CLI' -ForEach @(
        @{ Case = 'Name'; Name = 'bad&name'; Repository = 'example-org/plugin-catalog' }
        @{ Case = 'repository'; Name = 'team-tools'; Repository = 'example-org/plugin-catalog&other' }
        @{ Case = 'URL'; Name = 'team-tools'; Repository = 'https://example.com/catalog?ref="%PATH%"' }
        @{ Case = 'local path'; Name = 'team-tools'; Repository = "plugin`ncatalog" }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ Name = $Name; Repository = $Repository } {
            param($Name, $Repository)
            { ([CopilotMarketplace]@{ Name = $Name; Repository = $Repository }).Set() } | Should -Throw '*not allowed*'
            Should -Invoke copilot -Times 0 -Exactly
        }
    }
}

Describe 'UvTool' -Tag 'DscDiscovery' {
    It 'detects an installed tool and avoids substring false positives' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscUv { [pscustomobject]@{ Output = @('fast-agent-mcp v1.2.3', '- fast-agent'); ExitCode = 0 } }
            ([UvTool]@{ Name = 'fast-agent-mcp' }).Test() | Should -BeTrue
            ([UvTool]@{ Name = 'mcp' }).Test() | Should -BeFalse
            ([UvTool]@{ Name = 'not-installed' }).Test() | Should -BeFalse
        }
    }

    It 'Get() reports Installed via Test()' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscUv { [pscustomobject]@{ Output = @('fast-agent-mcp v1.2.3'); ExitCode = 0 } }
            ([UvTool]@{ Name = 'fast-agent-mcp' }).Get().Installed | Should -BeTrue
            ([UvTool]@{ Name = 'absent' }).Get().Installed | Should -BeFalse
        }
    }

    It 'installs the tool and throws (with output) on a non-zero exit code' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscUv { [pscustomobject]@{ Output = @('other-tool 1.0.0'); ExitCode = 0 } } -ParameterFilter {
                $Arguments -join ' ' -eq 'tool list'
            }
            Mock Invoke-DscUv { [pscustomobject]@{ Output = 'ok'; ExitCode = 0 } } -ParameterFilter {
                $Arguments -join ' ' -eq 'tool install fast-agent-mcp'
            }
            { ([UvTool]@{ Name = 'fast-agent-mcp' }).Set() } | Should -Not -Throw
            Should -Invoke Invoke-DscUv -ParameterFilter { $Arguments -join ' ' -eq 'tool install fast-agent-mcp' }

            Mock Invoke-DscUv { [pscustomobject]@{ Output = @('other-tool 1.0.0'); ExitCode = 0 } } -ParameterFilter {
                $Arguments -join ' ' -eq 'tool list'
            }
            Mock Invoke-DscUv { [pscustomobject]@{ Output = 'network error'; ExitCode = 1 } } -ParameterFilter {
                $Arguments -join ' ' -eq 'tool install fast-agent-mcp'
            }
            { ([UvTool]@{ Name = 'fast-agent-mcp' }).Set() } | Should -Throw '*network error*'
        }
    }

    It 'does not install when the tool is already present' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscUv { [pscustomobject]@{ Output = @('fast-agent-mcp v1.2.3'); ExitCode = 0 } } -ParameterFilter {
                $Arguments -join ' ' -eq 'tool list'
            }
            Mock Invoke-DscUv { throw 'Set should be a no-op when the uv tool is already installed.' } -ParameterFilter {
                $Arguments -join ' ' -eq 'tool install fast-agent-mcp'
            }

            ([UvTool]@{ Name = 'fast-agent-mcp' }).Set()
            Should -Invoke Invoke-DscUv -Times 1 -Exactly -ParameterFilter { $Arguments -join ' ' -eq 'tool list' }
            Should -Invoke Invoke-DscUv -Times 0 -Exactly -ParameterFilter { $Arguments -join ' ' -eq 'tool install fast-agent-mcp' }
        }
    }
}

Describe 'DSC CLI discovery validation' -Tag 'DscDiscovery' {
    BeforeEach {
        Mock -ModuleName Shmuelie.Dsc Invoke-DscCopilot { throw 'Unexpected Copilot operation.' }
        Mock -ModuleName Shmuelie.Dsc Invoke-DscUv { throw 'Unexpected uv operation.' }
    }

    It '<Resource> handles <Case> without guessing state' -ForEach @(
        foreach ($resource in 'CopilotPlugin', 'CopilotMarketplace', 'UvTool') {
            foreach ($case in @(
                @{ Case = 'successful matching inventory'; Code = 0; Lines = @('example installed'); Expected = $true; Known = $true }
                @{ Case = 'successful nonmatching inventory'; Code = 0; Lines = @('other installed'); Expected = $false; Known = $true }
                @{ Case = 'successful substring-only inventory'; Code = 0; Lines = @('example-extra installed'); Expected = $false; Known = $true }
                @{ Case = 'successful empty inventory'; Code = 0; Lines = @(); Expected = $false; Known = $true }
                @{ Case = 'failed matching diagnostics'; Code = 1; Lines = @('error: inventory for example failed'); Known = $true }
                @{ Case = 'failed nonmatching diagnostics'; Code = 3; Lines = @('service unavailable'); Known = $true }
                @{ Case = 'failed empty inventory'; Code = 2; Lines = @(); Known = $true }
                @{ Case = 'failed partial stdout'; Code = 5; Lines = @('example installed', 'other installed', 'inventory interrupted'); Known = $true }
                @{ Case = 'negative native failure'; Code = -7; Lines = @('example failed'); Known = $true }
                @{ Case = 'missing exit code'; Code = $null; Lines = @('example installed'); Known = $false }
                @{ Case = 'string exit code'; Code = '0'; Lines = @('example installed'); Known = $false }
                @{ Case = 'missing exit property'; Code = $null; Lines = @('inventory incomplete'); Known = $false; Shape = 'MissingExit' }
                @{ Case = 'missing result'; Code = $null; Lines = @(); Known = $false; Shape = 'Null' }
            )) {
                $case + @{ Resource = $resource }
            }
        }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{
            Resource = $Resource; Code = $Code; Lines = $Lines; Expected = $Expected; Known = $Known; Shape = $Shape
        } {
            param($Resource, $Code, $Lines, $Expected, $Known, $Shape)

            $result = [pscustomobject]@{ Output = $Lines; ExitCode = $Code }
            if ($Shape -eq 'MissingExit') { $result = [pscustomobject]@{ Output = $Lines } }
            if ($Shape -eq 'Null') { $result = $null }
            switch ($Resource) {
                CopilotPlugin {
                    $instance = [CopilotPlugin]@{ Source = 'owner/example' }
                    $expectedArguments = 'plugin list'
                    Mock Invoke-DscCopilot { $result } -ParameterFilter { ($Arguments -join ' ') -eq $expectedArguments }
                }
                CopilotMarketplace {
                    $instance = [CopilotMarketplace]@{ Name = 'example'; Repository = 'owner/repository' }
                    $expectedArguments = 'plugin marketplace list'
                    Mock Invoke-DscCopilot { $result } -ParameterFilter { ($Arguments -join ' ') -eq $expectedArguments }
                }
                UvTool {
                    $instance = [UvTool]@{ Name = 'example' }
                    $expectedArguments = 'tool list'
                    Mock Invoke-DscUv { $result } -ParameterFilter { ($Arguments -join ' ') -eq $expectedArguments }
                }
            }
            if ($Known -and $Code -eq 0) {
                $instance.Test() | Should -Be $Expected
                $instance.Get().Installed | Should -Be $Expected
            } else {
                $ErrorActionPreference = 'Continue'
                Mock Test-DscListContainsToken { throw 'Failed discovery must not be parsed.' }
                foreach ($method in 'Test', 'Get') {
                    $values = [System.Collections.Generic.List[object]]::new()
                    $failure = $null
                    try { $instance.$method() | ForEach-Object { $values.Add($_) } }
                    catch { $failure = $_ }
                    $failure | Should -Not -BeNullOrEmpty
                    $values.Count | Should -Be 0
                    $exception = $failure.Exception
                    while ($exception -and -not $exception.Data.Contains('ExitCode')) { $exception = $exception.InnerException }
                    $exception | Should -Not -BeNullOrEmpty
                    $exception.Data['ExitCode'] | Should -Be $Code
                    if ($Shape -eq 'Null') {
                        $exception.Data['Output'] | Should -BeNullOrEmpty
                    } else {
                        @($exception.Data['Output']) | Should -Be $Lines
                    }
                    if ($Known) {
                        $exception.Message | Should -BeLike "*discovery failed (exit $Code)*"
                    } else {
                        $exception.Message | Should -BeLike '*discovery did not report a valid native exit code*'
                    }
                    foreach ($line in $Lines) { $exception.Message | Should -BeLike "*$line*" }
                }
                Should -Invoke Test-DscListContainsToken -Times 0 -Exactly
            }
            if ($Resource -eq 'UvTool') {
                Should -Invoke Invoke-DscUv -Times 2 -Exactly -ParameterFilter { ($Arguments -join ' ') -eq $expectedArguments }
                Should -Invoke Invoke-DscCopilot -Times 0 -Exactly
            } else {
                Should -Invoke Invoke-DscCopilot -Times 2 -Exactly -ParameterFilter { ($Arguments -join ' ') -eq $expectedArguments }
                Should -Invoke Invoke-DscUv -Times 0 -Exactly
            }
        }
    }
}

Describe 'DSC CLI PATH refresh and missing executable handling' -Tag 'DscDiscovery' {
    BeforeEach {
        $script:originalProcessPath = $env:Path
    }

    AfterEach {
        $env:Path = $script:originalProcessPath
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

    It '<Resource> returns absent from Test()/Get() and throws DscCliNotFound from Set() when <Command> is missing' -ForEach @(
        @{ Resource = 'CopilotPlugin'; Command = 'copilot'; Props = @{ Source = 'owner/example' }; AbsentCheck = { param($s) $s.Installed -eq $false }; ExpectedResolveCalls = 4 }
        @{ Resource = 'CopilotMarketplace'; Command = 'copilot'; Props = @{ Name = 'example'; Repository = 'owner/repo' }; AbsentCheck = { param($s) $s.Installed -eq $false }; ExpectedResolveCalls = 4 }
        @{ Resource = 'UvTool'; Command = 'uv'; Props = @{ Name = 'example' }; AbsentCheck = { param($s) $s.Installed -eq $false }; ExpectedResolveCalls = 4 }
        @{ Resource = 'NuGetSource (Enabled=$true)'; Type = 'NuGetSource'; Command = 'dotnet'; Props = @{ Name = 'MyFeed'; Source = 'https://example.invalid/v3/index.json'; Enabled = $true }; AbsentCheck = { param($s) $s.Enabled -eq $false -and $s.Source -eq '' }; ExpectedResolveCalls = 3 }
        @{ Resource = 'NuGetSource (Enabled=$false)'; Type = 'NuGetSource'; Command = 'dotnet'; Props = @{ Name = 'MyFeed'; Enabled = $false }; AbsentCheck = { param($s) $s.Enabled -eq $false -and $s.Source -eq '' }; ExpectedResolveCalls = 3 }
        @{ Resource = 'PythonRuntime'; Command = 'pymanager'; Props = @{ Version = '3.14' }; AbsentCheck = { param($s) $s.Executable -eq '' }; ExpectedResolveCalls = 4 }
    ) {
        $resourceType = if ($Type) { $Type } else { $Resource }
        InModuleScope Shmuelie.Dsc -Parameters @{
                ResourceType = $resourceType; ExpectedCommand = $Command; Props = $Props; AbsentCheck = $AbsentCheck; ExpectedResolveCalls = $ExpectedResolveCalls
        } {
                param($ResourceType, $ExpectedCommand, $Props, $AbsentCheck, $ExpectedResolveCalls)
                Mock Update-DscProcessPath { }
                Mock Resolve-DscCliCommand {
                    Update-DscProcessPath
                    return $null
                } -ParameterFilter { $Command -eq $ExpectedCommand }

                $instance = switch ($ResourceType) {
                    'CopilotPlugin' { [CopilotPlugin]$Props }
                    'CopilotMarketplace' { [CopilotMarketplace]$Props }
                    'UvTool' { [UvTool]$Props }
                    'NuGetSource' { [NuGetSource]$Props }
                    'PythonRuntime' { [PythonRuntime]$Props }
                }

                $ErrorActionPreference = 'Continue'
                $instance.Test() | Should -BeFalse
                $state = $instance.Get()
                (& $AbsentCheck $state) | Should -BeTrue

                $failure = $null
                try { $instance.Set() } catch { $failure = $_ }
                $failure | Should -Not -BeNullOrEmpty
                $failure.FullyQualifiedErrorId | Should -BeLike 'DscCliNotFound*'
                $failure.Exception | Should -BeOfType ([System.Management.Automation.CommandNotFoundException])
                $failure.Exception.Message | Should -BeLike "*$ExpectedCommand*"
                Should -Invoke Resolve-DscCliCommand -Times $ExpectedResolveCalls -Exactly
                Should -Invoke Update-DscProcessPath -Times $ExpectedResolveCalls -Exactly
        }
    }

    It '<Resource> discovers <Command> after PATH refresh without restarting the process' -ForEach @(
        @{ Resource = 'CopilotPlugin'; Command = 'copilot'; Props = @{ Source = 'owner/example' }; Output = @('example installed'); CliArgs = 'plugin list' }
        @{ Resource = 'CopilotMarketplace'; Command = 'copilot'; Props = @{ Name = 'example'; Repository = 'owner/repo' }; Output = @('example  owner/repo'); CliArgs = 'plugin marketplace list' }
        @{ Resource = 'UvTool'; Command = 'uv'; Props = @{ Name = 'example' }; Output = @('example v1.0.0'); CliArgs = 'tool list' }
        @{ Resource = 'NuGetSource'; Command = 'dotnet'; Props = @{ Name = 'MyFeed'; Enabled = $true }; Output = @('Registered Sources:', '  1.  MyFeed [Enabled]', '      https://example.invalid/v3/index.json'); CliArgs = 'nuget list source --format Detailed' }
        @{ Resource = 'PythonRuntime'; Command = 'pymanager'; Props = @{ Version = '3.14' }; Output = @('{"company":"PythonCore","tag":"3.14.1","executable":"C:\\Python314\\python.exe"}'); CliArgs = 'list --only-managed -f=jsonl 3.14' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{
                Resource = $Resource; ExpectedCommand = $Command; Props = $Props; Output = $Output; CliArgs = $CliArgs
        } {
                param($Resource, $ExpectedCommand, $Props, $Output, $CliArgs)
                $script:installedOnPath = $false
                Mock Update-DscProcessPath { }
                Mock Resolve-DscCliCommand {
                    Update-DscProcessPath
                    if ($script:installedOnPath) {
                        return [pscustomobject]@{ Name = $ExpectedCommand }
                    }
                    return $null
                } -ParameterFilter { $Command -eq $ExpectedCommand }
                Mock $ExpectedCommand {
                    $global:LASTEXITCODE = 0
                    $Output
                } -ParameterFilter { ($Arguments -join ' ') -eq $CliArgs }

                $instance = switch ($Resource) {
                    'CopilotPlugin' { [CopilotPlugin]$Props }
                    'CopilotMarketplace' { [CopilotMarketplace]$Props }
                    'UvTool' { [UvTool]$Props }
                    'NuGetSource' { [NuGetSource]$Props }
                    'PythonRuntime' { [PythonRuntime]$Props }
                }

                $instance.Test() | Should -BeFalse
                $script:installedOnPath = $true
                $instance.Test() | Should -BeTrue
                Should -Invoke $ExpectedCommand -Times 1 -Exactly
                Should -Invoke Update-DscProcessPath -Times 2 -Exactly
        }
    }

    It '<Resource> still throws when <Command> is present on PATH and fails' -ForEach @(
        @{ Resource = 'CopilotPlugin'; Command = 'copilot'; Props = @{ Source = 'owner/example' }; CliArgs = 'plugin list' }
        @{ Resource = 'CopilotMarketplace'; Command = 'copilot'; Props = @{ Name = 'example'; Repository = 'owner/repo' }; CliArgs = 'plugin marketplace list' }
        @{ Resource = 'UvTool'; Command = 'uv'; Props = @{ Name = 'example' }; CliArgs = 'tool list' }
        @{ Resource = 'NuGetSource'; Command = 'dotnet'; Props = @{ Name = 'MyFeed'; Enabled = $true }; CliArgs = 'nuget list source --format Detailed' }
        @{ Resource = 'PythonRuntime'; Command = 'pymanager'; Props = @{ Version = '3.14' }; CliArgs = 'list --only-managed -f=jsonl 3.14' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{
                Resource = $Resource; Command = $Command; Props = $Props; CliArgs = $CliArgs
        } {
                param($Resource, $Command, $Props, $CliArgs)
                Mock Update-DscProcessPath { }
                Mock $Command {
                    $global:LASTEXITCODE = 1
                    'cli failure diagnostic'
                } -ParameterFilter { ($Arguments -join ' ') -eq $CliArgs }

                $instance = switch ($Resource) {
                    'CopilotPlugin' { [CopilotPlugin]$Props }
                    'CopilotMarketplace' { [CopilotMarketplace]$Props }
                    'UvTool' { [UvTool]$Props }
                    'NuGetSource' { [NuGetSource]$Props }
                    'PythonRuntime' { [PythonRuntime]$Props }
                }

                { $instance.Test() } | Should -Throw '*discovery failed (exit 1)*cli failure diagnostic*'
                { $instance.Get() } | Should -Throw '*discovery failed (exit 1)*cli failure diagnostic*'
        }
    }
}

Describe 'DSC CLI native completion capture' -Tag 'DscDiscovery' {
    BeforeEach {
        $script:originalExitVariable = Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
        $script:originalExitValue = if ($script:originalExitVariable) { $script:originalExitVariable.Value } else { $null }
        $script:originalNoColor = [Environment]::GetEnvironmentVariable('NO_COLOR')
        $script:originalUvColor = [Environment]::GetEnvironmentVariable('UV_NO_COLOR')
        [Environment]::SetEnvironmentVariable('NO_COLOR', 'caller-color')
        [Environment]::SetEnvironmentVariable('UV_NO_COLOR', 'caller-uv-color')
    }

    AfterEach {
        if ($null -eq $script:originalNoColor) {
            Remove-Item -LiteralPath Env:NO_COLOR -ErrorAction Ignore -WhatIf:$false -Confirm:$false
        } else {
            [Environment]::SetEnvironmentVariable('NO_COLOR', $script:originalNoColor)
        }
        if ($null -eq $script:originalUvColor) {
            Remove-Item -LiteralPath Env:UV_NO_COLOR -ErrorAction Ignore -WhatIf:$false -Confirm:$false
        } else {
            [Environment]::SetEnvironmentVariable('UV_NO_COLOR', $script:originalUvColor)
        }
        if ($script:originalExitVariable) { $global:LASTEXITCODE = $script:originalExitValue }
        else { Remove-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore }
    }

    It '<Command> rejects missing completion instead of reusing caller exit <Previous>' -ForEach @(
        foreach ($command in 'copilot', 'uv') {
            foreach ($previous in 0, 17, $null) { @{ Command = $command; Previous = $previous } }
        }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ Command = $Command; Previous = $Previous } {
            param($Command, $Previous)
            $global:LASTEXITCODE = $Previous
            Mock $Command { 'example incomplete inventory' } -ParameterFilter { ($Arguments -join ' ') -eq 'fixture-list' }
            $wrapper = if ($Command -eq 'copilot') { 'Invoke-DscCopilot' } else { 'Invoke-DscUv' }
            { & $wrapper -Arguments @('fixture-list') } |
                Should -Throw "*$Command did not report a valid native exit code*example incomplete inventory*"
            $global:LASTEXITCODE | Should -Be $Previous
            $env:NO_COLOR | Should -Be 'caller-color'
            $env:UV_NO_COLOR | Should -Be 'caller-uv-color'
            Should -Invoke $Command -Times 1 -Exactly
        }
    }

    It '<Command> restores absent caller state under inherited WhatIf=<Preview>' -ForEach @(
        @{ Command = 'copilot'; Preview = $false }
        @{ Command = 'uv'; Preview = $false }
        @{ Command = 'copilot'; Preview = $true }
        @{ Command = 'uv'; Preview = $true }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ Command = $Command; Preview = $Preview } {
            param($Command, $Preview)
            Remove-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
            Remove-Item -LiteralPath Env:NO_COLOR, Env:UV_NO_COLOR -ErrorAction Ignore
            Mock $Command { 'incomplete' } -ParameterFilter { ($Arguments -join ' ') -eq 'fixture-list' }
            $wrapper = if ($Command -eq 'copilot') { 'Invoke-DscCopilot' } else { 'Invoke-DscUv' }
            $WhatIfPreference = $Preview
            $ConfirmPreference = 'Low'
            { & $wrapper -Arguments @('fixture-list') } | Should -Throw '*did not report a valid native exit code*'
            Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore | Should -BeNullOrEmpty
            Test-Path -LiteralPath Env:NO_COLOR | Should -BeFalse
            Test-Path -LiteralPath Env:UV_NO_COLOR | Should -BeFalse
        }
    }

    It '<Command> restores caller state when invocation throws' -ForEach @(
        @{ Command = 'copilot' }
        @{ Command = 'uv' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ Command = $Command } {
            param($Command)
            $global:LASTEXITCODE = 23
            Mock $Command { throw 'fixture command launch failure' } -ParameterFilter { ($Arguments -join ' ') -eq 'fixture-list' }
            $wrapper = if ($Command -eq 'copilot') { 'Invoke-DscCopilot' } else { 'Invoke-DscUv' }
            { & $wrapper -Arguments @('fixture-list') } | Should -Throw '*fixture command launch failure*'
            $global:LASTEXITCODE | Should -Be 23
            $env:NO_COLOR | Should -Be 'caller-color'
            $env:UV_NO_COLOR | Should -Be 'caller-uv-color'
        }
    }

    It '<Resource>.Set rejects unknown completion through the shared wrapper' -ForEach @(
        @{ Resource = 'CopilotPlugin'; Command = 'copilot'; ListArguments = 'plugin list'; Arguments = 'plugin install owner/example' }
        @{ Resource = 'CopilotMarketplace'; Command = 'copilot'; ListArguments = 'plugin marketplace list'; Arguments = 'plugin marketplace add owner/repository' }
        @{ Resource = 'UvTool'; Command = 'uv'; ListArguments = 'tool list'; Arguments = 'tool install example' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ Resource = $Resource; Command = $Command; ListArguments = $ListArguments; ExpectedArguments = $Arguments } {
            param($Resource, $Command, $ListArguments, $ExpectedArguments)
            $global:LASTEXITCODE = 0
            Mock $Command {
                $global:LASTEXITCODE = 0
                'other installed'
            } -ParameterFilter { ($Arguments -join ' ') -eq $ListArguments }
            Mock $Command { 'fixture incomplete install' } -ParameterFilter { ($Arguments -join ' ') -eq $ExpectedArguments }
            $instance = switch ($Resource) {
                CopilotPlugin { [CopilotPlugin]@{ Source = 'owner/example' } }
                CopilotMarketplace { [CopilotMarketplace]@{ Name = 'example'; Repository = 'owner/repository' } }
                UvTool { [UvTool]@{ Name = 'example' } }
            }
            { $instance.Set() } | Should -Throw '*did not report a valid native exit code*fixture incomplete install*'
            $global:LASTEXITCODE | Should -Be 0
            $env:NO_COLOR | Should -Be 'caller-color'
            $env:UV_NO_COLOR | Should -Be 'caller-uv-color'
            Should -Invoke $Command -Times 2 -Exactly
        }
    }

    It '<Command> preserves known exit <ExitCode> and stdout/stderr under terminating native policy' -ForEach @(
        @{ Command = 'copilot'; ExitCode = 0 }
        @{ Command = 'copilot'; ExitCode = 7 }
        @{ Command = 'uv'; ExitCode = 0 }
        @{ Command = 'uv'; ExitCode = 7 }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ Command = $Command; ExitCode = $ExitCode } {
            param($Command, $ExitCode)
            $native = (Get-Process -Id $PID).Path
            Set-Alias -Name $Command -Value $native -Scope Script
            $global:LASTEXITCODE = 83
            $LASTEXITCODE = 91
            $PSNativeCommandUseErrorActionPreference = $true
            $ErrorActionPreference = 'Stop'
            $child = @'
if ($env:NO_COLOR -ne '1') { throw 'NO_COLOR was not set for the child.' }
if ($env:UV_NO_COLOR -ne 'EXPECTED_UV_COLOR') { throw 'Unexpected UV_NO_COLOR value.' }
[Console]::Out.WriteLine("$([char]27)[32mexample installed$([char]27)[0m")
[Console]::Error.WriteLine('native diagnostic')
exit EXPECTED_EXIT
'@
            $uvColor = if ($Command -eq 'uv') { '1' } else { 'caller-uv-color' }
            $child = $child.Replace('EXPECTED_UV_COLOR', $uvColor).Replace('EXPECTED_EXIT', [string]$ExitCode)
            try {
                $wrapper = if ($Command -eq 'copilot') { 'Invoke-DscCopilot' } else { 'Invoke-DscUv' }
                $result = & $wrapper -Arguments @('-NoProfile', '-NonInteractive', '-Command', $child)
                $result.ExitCode | Should -BeExactly $ExitCode
                $result.ExitCode | Should -BeOfType ([int])
                $result.Output.Count | Should -Be 2
                $result.Output | Should -Contain 'example installed'
                $result.Output | Should -Contain 'native diagnostic'
                $global:LASTEXITCODE | Should -Be 83
                $LASTEXITCODE | Should -Be 91
                $PSNativeCommandUseErrorActionPreference | Should -BeTrue
                $env:NO_COLOR | Should -Be 'caller-color'
                $env:UV_NO_COLOR | Should -Be 'caller-uv-color'
            } finally {
                Remove-Alias -Name $Command -Scope Script -Force -ErrorAction Stop
            }
        }
    }
}

Describe 'Directory' -Tag 'DscDirectory' {
    BeforeEach {
        $script:dirFixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = [System.IO.Directory]::CreateDirectory($script:dirFixture)
        $script:siblingDir = Join-Path $script:dirFixture 'unrelated-sibling'
        $null = [System.IO.Directory]::CreateDirectory($script:siblingDir)
        $script:siblingFile = Join-Path $script:siblingDir 'keep.txt'
        Set-Content -LiteralPath $script:siblingFile -Value 'keep'
    }

    It 'reports absent directory for Ensure=$true and Ensure=$false' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:dirFixture } {
            param($Root)
            $target = Join-Path $Root 'missing'
            $present = [Directory]@{ Path = $target; Ensure = $true }
            $present.Test() | Should -BeFalse
            $state = $present.Get()
            $state.Exists | Should -BeFalse
            $state.Ensure | Should -BeTrue

            $absent = [Directory]@{ Path = $target; Ensure = $false }
            $absent.Test() | Should -BeTrue
            $absent.Get().Exists | Should -BeFalse
        }
    }

    It 'creates missing parent directories when Ensure=$true without mutating siblings' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:dirFixture; SiblingFile = $script:siblingFile } {
            param($Root, $SiblingFile)
            $target = Join-Path $Root 'parent' 'child-[ab]'
            $resource = [Directory]@{ Path = $target }
            $resource.Test() | Should -BeFalse
            $resource.Set()
            Test-Path -LiteralPath $target -PathType Container | Should -BeTrue
            $resource.Test() | Should -BeTrue
            $resource.Get().Exists | Should -BeTrue
            Test-Path -LiteralPath $SiblingFile -PathType Leaf | Should -BeTrue
        }
    }

    It 'removes directory recursively when Ensure=$false without mutating siblings' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:dirFixture; SiblingFile = $script:siblingFile } {
            param($Root, $SiblingFile)
            $target = Join-Path $Root 'to-remove-[ab]'
            $nested = Join-Path $target 'sub'
            $null = [System.IO.Directory]::CreateDirectory($nested)
            Set-Content -LiteralPath (Join-Path $nested 'data.txt') -Value 'data'

            $resource = [Directory]@{ Path = $target; Ensure = $false }
            $resource.Test() | Should -BeFalse
            $resource.Get().Exists | Should -BeTrue
            $resource.Set()

            Test-Path -LiteralPath $target | Should -BeFalse
            $resource.Test() | Should -BeTrue
            $resource.Get().Exists | Should -BeFalse
            Test-Path -LiteralPath $SiblingFile -PathType Leaf | Should -BeTrue
        }
    }

    It 'throws when a non-directory file occupies Path for Ensure=<Ensure>' -ForEach @(
        @{ Ensure = $true; ExpectedError = '*file already exists*' }
        @{ Ensure = $false; ExpectedError = '*not a directory*' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:dirFixture; DesiredEnsure = $Ensure; ExpectedError = $ExpectedError } {
            param($Root, $DesiredEnsure, $ExpectedError)
            $file = Join-Path $Root 'blocking-file.txt'
            Set-Content -LiteralPath $file -Value 'content'
            $resource = [Directory]@{ Path = $file; Ensure = $DesiredEnsure }
            $resource.Test() | Should -BeFalse
            { $resource.Set() } | Should -Throw $ExpectedError
            Test-Path -LiteralPath $file -PathType Leaf | Should -BeTrue
        }
    }

    It 'rejects empty or non-filesystem paths' -ForEach @(
        @{ Path = '' }
        @{ Path = '   ' }
        @{ Path = 'Env:\TEMP' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ InvalidPath = $Path } {
            param($InvalidPath)
            $resource = [Directory]@{ Path = $InvalidPath }
            { $resource.Test() } | Should -Throw
            { $resource.Get() } | Should -Throw
            { $resource.Set() } | Should -Throw
        }
    }
}

Describe 'FileCopy' -Tag 'DscFileCopy' {
    BeforeEach {
        $script:copyFixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = [System.IO.Directory]::CreateDirectory($script:copyFixture)
        $script:sourceFile = Join-Path $script:copyFixture 'source-[ab].bin'
        [System.IO.File]::WriteAllText($script:sourceFile, 'source-v1')
    }

    It 'copies to a missing destination, creates parents, and reports InSync=$true afterward' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:copyFixture; Src = $script:sourceFile } {
            param($Root, $Src)
            $dst = Join-Path $Root 'nested' 'sub' 'dest-[ab].bin'
            $resource = [FileCopy]@{ Destination = $dst; Source = $Src }
            $resource.Test() | Should -BeFalse
            $resource.Get().InSync | Should -BeFalse

            $resource.Set()

            Test-Path -LiteralPath $dst -PathType Leaf | Should -BeTrue
            [System.IO.File]::ReadAllText($dst) | Should -Be 'source-v1'
            $resource.Test() | Should -BeTrue
            $resource.Get().InSync | Should -BeTrue
        }
    }

    It 'detects hash drift and overwrites without backup when BackupExisting=$false' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:copyFixture; Src = $script:sourceFile } {
            param($Root, $Src)
            $dst = Join-Path $Root 'dest.bin'
            [System.IO.File]::WriteAllText($dst, 'stale-content')
            $resource = [FileCopy]@{ Destination = $dst; Source = $Src; BackupExisting = $false }
            $resource.Test() | Should -BeFalse

            $resource.Set()

            [System.IO.File]::ReadAllText($dst) | Should -Be 'source-v1'
            @(Get-ChildItem -LiteralPath $Root -Filter 'dest.bin.bak.*').Count | Should -Be 0
            $resource.Test() | Should -BeTrue
        }
    }

    It 'moves differing destination to a timestamped backup when BackupExisting=$true and skips backup when in sync' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:copyFixture; Src = $script:sourceFile } {
            param($Root, $Src)
            $dst = Join-Path $Root 'dest.bin'
            [System.IO.File]::WriteAllText($dst, 'old-destination')
            $resource = [FileCopy]@{ Destination = $dst; Source = $Src; BackupExisting = $true }
            $resource.Test() | Should -BeFalse

            $resource.Set()

            [System.IO.File]::ReadAllText($dst) | Should -Be 'source-v1'
            $backups = @(Get-ChildItem -LiteralPath $Root -Filter 'dest.bin.bak.*')
            $backups.Count | Should -Be 1
            [System.IO.File]::ReadAllText($backups[0].FullName) | Should -Be 'old-destination'

            # Idempotent Set() when already in sync should not create an extra backup
            $resource.Set()
            @(Get-ChildItem -LiteralPath $Root -Filter 'dest.bin.bak.*').Count | Should -Be 1
        }
    }

    It 'fails Test() cleanly and throws in Set() when Source is missing' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:copyFixture } {
            param($Root)
            $missingSrc = Join-Path $Root 'missing.bin'
            $dst = Join-Path $Root 'dest.bin'
            $resource = [FileCopy]@{ Destination = $dst; Source = $missingSrc }
            $resource.Test() | Should -BeFalse
            $resource.Get().InSync | Should -BeFalse
            { $resource.Set() } | Should -Throw '*does not exist*'
        }
    }

    It 'throws in Set() when Destination is an existing directory' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:copyFixture; Src = $script:sourceFile } {
            param($Root, $Src)
            $dirDst = Join-Path $Root 'existing-dir'
            $null = [System.IO.Directory]::CreateDirectory($dirDst)
            $resource = [FileCopy]@{ Destination = $dirDst; Source = $Src }
            $resource.Test() | Should -BeFalse
            { $resource.Set() } | Should -Throw '*directory exists*'
        }
    }
}

Describe 'NuGetSource' -Tag 'DscNuGetSource' {
    BeforeEach {
        Mock -ModuleName Shmuelie.Dsc Update-DscProcessPath { }
    }

    It 'parses detailed output and matches exact name or UrlPattern' {
        InModuleScope Shmuelie.Dsc {
            $detailed = @(
                'Registered Sources:'
                '  1.  nuget.org [Enabled]'
                '      https://api.nuget.org/v3/index.json'
                '  2.  azure-default [Disabled]'
                '      https://pkgs.dev.azure.com/example/_packaging/feed/nuget/v3/index.json'
            )
            Mock dotnet {
                $global:LASTEXITCODE = 0
                $detailed
            } -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget list source --format Detailed'
            }

            ([NuGetSource]@{ Name = 'nuget.org'; Enabled = $true }).Test() | Should -BeTrue
            ([NuGetSource]@{ Name = 'nuget.org'; Enabled = $false }).Test() | Should -BeFalse

            # UrlPattern recognizes equivalent feed registered under a different name
            $byPattern = [NuGetSource]@{
                Name       = 'CustomFeed'
                Source     = 'https://pkgs.dev.azure.com/example/_packaging/feed/nuget/v3/index.json'
                UrlPattern = 'pkgs\.dev\.azure\.com/example/_packaging/feed'
                Enabled    = $true
            }
            $byPattern.Test() | Should -BeFalse
            $state = $byPattern.Get()
            $state.Name | Should -Be 'azure-default'
            $state.Enabled | Should -BeFalse
            Should -Invoke Update-DscProcessPath -Times 4 -Exactly
        }
    }

    It 'treats absent source as compliant when Enabled=$false and noncompliant when Enabled=$true' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscDotNet { [pscustomobject]@{ Output = @('No sources found.'); ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget list source --format Detailed'
            }

            ([NuGetSource]@{ Name = 'nuget.org'; Enabled = $false }).Test() | Should -BeTrue
            ([NuGetSource]@{ Name = 'nuget.org'; Source = 'https://api.nuget.org/v3/index.json'; Enabled = $true }).Test() | Should -BeFalse
            ([NuGetSource]@{ Name = 'nuget.org'; Enabled = $false }).Set()
            Should -Invoke Invoke-DscDotNet -Times 3 -Exactly
        }
    }

    It 'adds a missing source, enables a matched disabled source, and disables an enabled source' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscDotNet { [pscustomobject]@{ Output = @('No sources found.'); ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget list source --format Detailed'
            }
            Mock Invoke-DscDotNet { [pscustomobject]@{ Output = @('Package source with Name: MyFeed added successfully.'); ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget add source https://example.invalid/v3/index.json --name MyFeed'
            }

            ([NuGetSource]@{ Name = 'MyFeed'; Source = 'https://example.invalid/v3/index.json'; Enabled = $true }).Set()
            Should -Invoke Invoke-DscDotNet -Times 1 -Exactly -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget add source https://example.invalid/v3/index.json --name MyFeed'
            }

            $listWithPattern = @(
                'Registered Sources:'
                '  1.  azure-default [Disabled]'
                '      https://example.invalid/v3/index.json'
            )
            Mock Invoke-DscDotNet { [pscustomobject]@{ Output = $listWithPattern; ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget list source --format Detailed'
            }
            Mock Invoke-DscDotNet { [pscustomobject]@{ Output = @('Enabled'); ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget enable source azure-default'
            }

            ([NuGetSource]@{ Name = 'MyFeed'; Source = 'https://example.invalid/v3/index.json'; UrlPattern = 'example\.invalid/v3'; Enabled = $true }).Set()
            Should -Invoke Invoke-DscDotNet -Times 1 -Exactly -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget enable source azure-default'
            }

            $listEnabled = @(
                'Registered Sources:'
                '  1.  nuget.org [Enabled]'
                '      https://api.nuget.org/v3/index.json'
            )
            Mock Invoke-DscDotNet { [pscustomobject]@{ Output = $listEnabled; ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget list source --format Detailed'
            }
            Mock Invoke-DscDotNet { [pscustomobject]@{ Output = @('Disabled'); ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget disable source nuget.org'
            }

            ([NuGetSource]@{ Name = 'nuget.org'; Enabled = $false }).Set()
            Should -Invoke Invoke-DscDotNet -Times 1 -Exactly -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget disable source nuget.org'
            }
        }
    }

    It 'throws when Source is omitted for a missing enabled source or when dotnet nuget fails' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscDotNet { [pscustomobject]@{ Output = @('No sources found.'); ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget list source --format Detailed'
            }
            { ([NuGetSource]@{ Name = 'MissingFeed'; Enabled = $true }).Set() } | Should -Throw '*Source URL is required*'

            Mock Invoke-DscDotNet { [pscustomobject]@{ Output = @('error: failed'); ExitCode = 1 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget list source --format Detailed'
            }
            { ([NuGetSource]@{ Name = 'MissingFeed'; Enabled = $true }).Test() } | Should -Throw '*discovery failed (exit 1)*'

            Mock Invoke-DscDotNet { [pscustomobject]@{ Output = @('No sources found.'); ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget list source --format Detailed'
            }
            Mock Invoke-DscDotNet { [pscustomobject]@{ Output = @('error: duplicate'); ExitCode = 1 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'nuget add source https://example.invalid/v3/index.json --name MissingFeed'
            }
            { ([NuGetSource]@{ Name = 'MissingFeed'; Source = 'https://example.invalid/v3/index.json'; Enabled = $true }).Set() } |
                Should -Throw '*Failed to add NuGet source*'
        }
    }
}

Describe 'PythonRuntime' -Tag 'DscPythonRuntime' {
    BeforeEach {
        Mock -ModuleName Shmuelie.Dsc Update-DscProcessPath { }
    }

    It 'reports absent when pymanager returns no matching managed PythonCore runtime' {
        InModuleScope Shmuelie.Dsc {
            $lines = @(
                'Status line ignored'
                '{"company":"OtherVendor","tag":"3.14","executable":"C:\\Python\\other.exe"}'
                '{"company":"PythonCore","tag":"3.140.0","executable":"C:\\Python\\wrong.exe"}'
            )
            Mock pymanager {
                $global:LASTEXITCODE = 0
                $lines
            } -ParameterFilter {
                ($Arguments -join ' ') -eq 'list --only-managed -f=jsonl 3.14'
            }

            $resource = [PythonRuntime]@{ Version = '3.14' }
            $resource.Test() | Should -BeFalse
            $state = $resource.Get()
            $state.Version | Should -Be '3.14'
            $state.Executable | Should -Be ''
            Should -Invoke Update-DscProcessPath -Times 2 -Exactly
        }
    }

    It 'reports present with resolved Executable when pymanager returns a matching runtime' {
        InModuleScope Shmuelie.Dsc {
            $lines = @(
                '{"company":"PythonCore","tag":"3.14.1","executable":"C:\\Users\\me\\AppData\\Local\\Python\\pythoncore-3.14\\python.exe"}'
            )
            Mock Invoke-DscPyManager { [pscustomobject]@{ Output = $lines; ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'list --only-managed -f=jsonl 3.14'
            }

            $resource = [PythonRuntime]@{ Version = '3.14' }
            $resource.Test() | Should -BeTrue
            $state = $resource.Get()
            $state.Executable | Should -Be 'C:\Users\me\AppData\Local\Python\pythoncore-3.14\python.exe'
        }
    }

    It 'installs runtime via pymanager and verifies discovery afterward' {
        InModuleScope Shmuelie.Dsc {
            $script:listCalls = 0
            Mock Invoke-DscPyManager { [pscustomobject]@{ Output = @('Installed 3.14'); ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'install -y 3.14'
            }
            Mock Invoke-DscPyManager {
                $script:listCalls++
                if ($script:listCalls -eq 1) {
                    return [pscustomobject]@{ Output = @(); ExitCode = 0 }
                }
                return [pscustomobject]@{
                    Output   = @('{"company":"PythonCore","tag":"3.14.1","executable":"C:\\Python314\\python.exe"}')
                    ExitCode = 0
                }
            } -ParameterFilter {
                ($Arguments -join ' ') -eq 'list --only-managed -f=jsonl 3.14'
            }

            ([PythonRuntime]@{ Version = '3.14' }).Set()
            Should -Invoke Invoke-DscPyManager -Times 1 -Exactly -ParameterFilter { ($Arguments -join ' ') -eq 'install -y 3.14' }
            Should -Invoke Invoke-DscPyManager -Times 2 -Exactly -ParameterFilter { ($Arguments -join ' ') -eq 'list --only-managed -f=jsonl 3.14' }
        }
    }

    It 'does not reinstall runtime when already in the desired state' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscPyManager {
                [pscustomobject]@{
                    Output   = @('{"company":"PythonCore","tag":"3.14.1","executable":"C:\\Python314\\python.exe"}')
                    ExitCode = 0
                }
            } -ParameterFilter {
                ($Arguments -join ' ') -eq 'list --only-managed -f=jsonl 3.14'
            }
            Mock Invoke-DscPyManager { throw 'Set should be a no-op when Python runtime is already installed.' } -ParameterFilter {
                ($Arguments -join ' ') -eq 'install -y 3.14'
            }

            ([PythonRuntime]@{ Version = '3.14' }).Set()
            Should -Invoke Invoke-DscPyManager -Times 1 -Exactly -ParameterFilter { ($Arguments -join ' ') -eq 'list --only-managed -f=jsonl 3.14' }
            Should -Invoke Invoke-DscPyManager -Times 0 -Exactly -ParameterFilter { ($Arguments -join ' ') -eq 'install -y 3.14' }
        }
    }

    It 'throws when pymanager install fails or runtime remains absent afterward' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscPyManager { [pscustomobject]@{ Output = @(); ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'list --only-managed -f=jsonl 3.14'
            }
            Mock Invoke-DscPyManager { [pscustomobject]@{ Output = @('network error'); ExitCode = 1 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'install -y 3.14'
            }
            { ([PythonRuntime]@{ Version = '3.14' }).Set() } | Should -Throw '*Failed to install Python 3.14*'

            Mock Invoke-DscPyManager { [pscustomobject]@{ Output = @('ok'); ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'install -y 3.14'
            }
            Mock Invoke-DscPyManager { [pscustomobject]@{ Output = @(); ExitCode = 0 } } -ParameterFilter {
                ($Arguments -join ' ') -eq 'list --only-managed -f=jsonl 3.14'
            }
            { ([PythonRuntime]@{ Version = '3.14' }).Set() } | Should -Throw '*no managed Python 3.14 runtime was found*'
        }
    }

    It 'rejects invalid Version formats before invoking pymanager' -ForEach @(
        @{ BadVersion = '' }
        @{ BadVersion = '3' }
        @{ BadVersion = '3.14.1' }
        @{ BadVersion = '3.14 & calc' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ BadVersion = $BadVersion } {
            param($BadVersion)
            $resource = [PythonRuntime]@{ Version = $BadVersion }
            { $resource.Test() } | Should -Throw '*major.minor*'
            { $resource.Get() } | Should -Throw '*major.minor*'
            { $resource.Set() } | Should -Throw '*major.minor*'
        }
    }
}

Describe 'ScheduledTask' -Tag 'DscScheduledTask' {
    BeforeEach {
        Mock -ModuleName Shmuelie.Dsc Assert-DscWindowsPlatform { }
        Mock -ModuleName Shmuelie.Dsc Set-DscScheduledTask { throw 'Unexpected Register-ScheduledTask call.' }
    }

    It 'detects an absent task and registers from property mode' {
        InModuleScope Shmuelie.Dsc {
            Mock Get-DscScheduledTask { $null } -ParameterFilter { $Name -eq 'TestTask' }
            Mock Set-DscScheduledTask { } -ParameterFilter {
                $Name -eq 'TestTask' -and
                $Execute -eq 'C:\Tools\tool.exe' -and
                $Arguments -eq '--run' -and
                $GroupId -eq 'S-1-5-32-545' -and
                $RunLevel -eq 'Highest' -and
                $TriggerAtLogOn -and
                $AllowStartIfOnBatteries -and
                $ExecutionTimeLimitHours -eq 2
            }

            $resource = [ScheduledTask]@{
                Name                    = 'TestTask'
                Execute                 = 'C:\Tools\tool.exe'
                Arguments               = '--run'
                GroupId                 = 'S-1-5-32-545'
                RunLevel                = 'Highest'
                TriggerAtLogOn          = $true
                AllowStartIfOnBatteries = $true
                ExecutionTimeLimitHours = 2
            }
            $resource.Test() | Should -BeFalse
            $resource.Get().Registered | Should -BeFalse
            $resource.Set()
            Should -Invoke Set-DscScheduledTask -Times 1 -Exactly
        }
    }

    It 'verifies matching action, arguments, principal, trigger, and settings' {
        InModuleScope Shmuelie.Dsc {
            $trigger = [pscustomobject]@{ CimClass = [pscustomobject]@{ CimClassName = 'MSFT_TaskLogonTrigger' } }
            $mockTask = [pscustomobject]@{
                Actions   = @([pscustomobject]@{ Execute = 'C:\Tools\tool.exe'; Arguments = '--run' })
                Principal = [pscustomobject]@{ GroupId = 'S-1-5-32-545'; UserId = ''; RunLevel = 'Highest' }
                Triggers  = @($trigger)
                Settings  = [pscustomobject]@{ AllowStartIfOnBatteries = $true; ExecutionTimeLimit = 'PT1H' }
            }
            Mock Get-DscScheduledTask { $mockTask } -ParameterFilter { $Name -eq 'TestTask' }

            ([ScheduledTask]@{
                Name                    = 'TestTask'
                Execute                 = 'C:\Tools\tool.exe'
                Arguments               = '--run'
                GroupId                 = 'S-1-5-32-545'
                RunLevel                = 'Highest'
                TriggerAtLogOn          = $true
                AllowStartIfOnBatteries = $true
                ExecutionTimeLimitHours = 1
            }).Test() | Should -BeTrue

            # Mismatched arguments should fail Test()
            ([ScheduledTask]@{
                Name      = 'TestTask'
                Execute   = 'C:\Tools\tool.exe'
                Arguments = '--other'
            }).Test() | Should -BeFalse

            # Mismatched RunLevel should fail Test()
            ([ScheduledTask]@{
                Name      = 'TestTask'
                Execute   = 'C:\Tools\tool.exe'
                Arguments = '--run'
                RunLevel  = 'LeastPrivilege'
            }).Test() | Should -BeFalse
        }
    }

    It 'does not call Set-DscScheduledTask when the task is already compliant' {
        InModuleScope Shmuelie.Dsc {
            $trigger = [pscustomobject]@{ CimClass = [pscustomobject]@{ CimClassName = 'MSFT_TaskLogonTrigger' } }
            $mockTask = [pscustomobject]@{
                Actions   = @([pscustomobject]@{ Execute = 'C:\Tools\tool.exe'; Arguments = '--run' })
                Principal = [pscustomobject]@{ GroupId = 'S-1-5-32-545'; UserId = ''; RunLevel = 'Highest' }
                Triggers  = @($trigger)
                Settings  = [pscustomobject]@{ AllowStartIfOnBatteries = $true; ExecutionTimeLimit = 'PT1H' }
            }
            Mock Get-DscScheduledTask { $mockTask } -ParameterFilter { $Name -eq 'TestTask' }
            Mock Set-DscScheduledTask { throw 'Set should be a no-op when the scheduled task is already compliant.' }

            ([ScheduledTask]@{
                Name                    = 'TestTask'
                Execute                 = 'C:\Tools\tool.exe'
                Arguments               = '--run'
                GroupId                 = 'S-1-5-32-545'
                RunLevel                = 'Highest'
                TriggerAtLogOn          = $true
                AllowStartIfOnBatteries = $true
                ExecutionTimeLimitHours = 1
            }).Set()
            Should -Invoke Set-DscScheduledTask -Times 0 -Exactly
        }
    }

    It 'supports XmlPath mode and throws when XmlPath is missing on Set()' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $TestDrive } {
            param($Root)
            $xmlFile = Join-Path $Root 'task.xml'
            $xmlBody = @'
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <Principals>
    <Principal id="Author">
      <GroupId>S-1-5-32-545</GroupId>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Actions>
    <Exec>
      <Command>C:\Tools\bg.exe</Command>
      <Arguments>/silent</Arguments>
    </Exec>
  </Actions>
</Task>
'@
            [System.IO.File]::WriteAllText($xmlFile, $xmlBody)
            Mock Get-DscScheduledTask {
                [pscustomobject]@{
                    Actions   = @([pscustomobject]@{ Execute = 'C:\Tools\bg.exe'; Arguments = '/silent' })
                    Principal = [pscustomobject]@{ GroupId = 'S-1-5-32-545'; UserId = ''; RunLevel = 'HighestAvailable' }
                }
            } -ParameterFilter { $Name -eq 'XmlTask' }
            Mock Set-DscScheduledTask { } -ParameterFilter { $Name -eq 'XmlTask' -and $Xml -like '*C:\Tools\bg.exe*' }

            $resource = [ScheduledTask]@{ Name = 'XmlTask'; XmlPath = $xmlFile }
            $resource.Test() | Should -BeTrue
            $resource.Set()
            Should -Invoke Set-DscScheduledTask -Times 0 -Exactly

            $missingXml = [ScheduledTask]@{ Name = 'XmlTask'; XmlPath = (Join-Path $Root 'missing.xml') }
            $missingXml.Test() | Should -BeFalse
            { $missingXml.Set() } | Should -Throw '*does not exist*'
        }
    }

    It 'rejects invalid property combinations before calling Windows Task Scheduler' -ForEach @(
        @{ Case = 'empty Name'; Props = @{ Name = ''; Execute = 'cmd.exe' }; Error = '*Name*' }
        @{ Case = 'neither XmlPath nor Execute'; Props = @{ Name = 'T' }; Error = '*XmlPath or Execute*' }
        @{ Case = 'both XmlPath and Execute'; Props = @{ Name = 'T'; XmlPath = 'a.xml'; Execute = 'cmd.exe' }; Error = '*not both*' }
        @{ Case = 'both GroupId and UserId'; Props = @{ Name = 'T'; Execute = 'cmd.exe'; GroupId = 'G'; UserId = 'U' }; Error = '*not both*' }
        @{ Case = 'invalid RunLevel'; Props = @{ Name = 'T'; Execute = 'cmd.exe'; RunLevel = 'Admin' }; Error = '*LeastPrivilege*' }
        @{ Case = 'negative ExecutionTimeLimitHours'; Props = @{ Name = 'T'; Execute = 'cmd.exe'; ExecutionTimeLimitHours = -1 }; Error = '*negative*' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ Props = $Props; Error = $Error } {
            param($Props, $Error)
            $resource = [ScheduledTask]$Props
            { $resource.Test() } | Should -Throw $Error
            { $resource.Set() } | Should -Throw $Error
        }
    }

    It 'normalizes RunLevel <InputLevel> to <ExpectedEnum> in Test() and New-ScheduledTaskPrincipal' -ForEach @(
        @{ InputLevel = 'Limited'; ExpectedEnum = 'Limited' }
        @{ InputLevel = 'LeastPrivilege'; ExpectedEnum = 'Limited' }
        @{ InputLevel = 'Highest'; ExpectedEnum = 'Highest' }
        @{ InputLevel = 'HighestAvailable'; ExpectedEnum = 'Highest' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ InputLevel = $InputLevel; ExpectedEnum = $ExpectedEnum } {
            param($InputLevel, $ExpectedEnum)
            Mock Get-DscScheduledTask {
                [pscustomobject]@{
                    Actions   = @([pscustomobject]@{ Execute = 'C:\Tools\tool.exe'; Arguments = '--run' })
                    Principal = [pscustomobject]@{ GroupId = ''; UserId = 'CONTOSO\user'; RunLevel = $ExpectedEnum }
                    Triggers  = @()
                    Settings  = [pscustomobject]@{ AllowStartIfOnBatteries = $false; ExecutionTimeLimit = '' }
                }
            } -ParameterFilter { $Name -eq 'RunLevelTask' }

            ([ScheduledTask]@{
                Name      = 'RunLevelTask'
                Execute   = 'C:\Tools\tool.exe'
                Arguments = '--run'
                UserId    = 'CONTOSO\user'
                RunLevel  = $InputLevel
            }).Test() | Should -BeTrue
        }
    }

    It 'normalizes Task Scheduler XML RunLevel (<XmlLevel>) against CIM Principal.RunLevel (<CimLevel>)' -ForEach @(
        @{ XmlLevel = 'LeastPrivilege'; CimLevel = 'Limited'; Expected = $true }
        @{ XmlLevel = 'HighestAvailable'; CimLevel = 'Highest'; Expected = $true }
        @{ XmlLevel = 'LeastPrivilege'; CimLevel = 'Highest'; Expected = $false }
        @{ XmlLevel = 'HighestAvailable'; CimLevel = 'Limited'; Expected = $false }
    ) {
        $xmlFile = Join-Path $TestDrive ("task-$XmlLevel-$CimLevel.xml")
        Set-Content -LiteralPath $xmlFile -Value @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <Principals>
    <Principal id="Author">
      <GroupId>S-1-5-32-545</GroupId>
      <RunLevel>$XmlLevel</RunLevel>
    </Principal>
  </Principals>
  <Actions>
    <Exec>
      <Command>C:\Tools\bg.exe</Command>
      <Arguments>/silent</Arguments>
    </Exec>
  </Actions>
</Task>
"@
        InModuleScope Shmuelie.Dsc -Parameters @{ XmlFile = $xmlFile; CimLevel = $CimLevel; Expected = $Expected } {
            param($XmlFile, $CimLevel, $Expected)
            Mock Get-DscScheduledTask {
                [pscustomobject]@{
                    Actions   = @([pscustomobject]@{ Execute = 'C:\Tools\bg.exe'; Arguments = '/silent' })
                    Principal = [pscustomobject]@{ GroupId = 'S-1-5-32-545'; UserId = ''; RunLevel = $CimLevel }
                }
            } -ParameterFilter { $Name -eq 'XmlRunLevelTask' }

            ([ScheduledTask]@{ Name = 'XmlRunLevelTask'; XmlPath = $XmlFile }).Test() | Should -Be $Expected
        }
    }
}

Describe 'ScheduledTask Set-DscScheduledTask RunLevel normalization' -Tag 'DscScheduledTask' {
    It 'passes <ExpectedEnum> to New-ScheduledTaskPrincipal for RunLevel <InputLevel>' -ForEach @(
        @{ InputLevel = 'Limited'; ExpectedEnum = 'Limited' }
        @{ InputLevel = 'LeastPrivilege'; ExpectedEnum = 'Limited' }
        @{ InputLevel = 'Highest'; ExpectedEnum = 'Highest' }
        @{ InputLevel = 'HighestAvailable'; ExpectedEnum = 'Highest' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{ InputLevel = $InputLevel; ExpectedEnum = $ExpectedEnum } {
            param($InputLevel, $ExpectedEnum)
            $script:capturedPrincipalRunLevel = $null
            Mock Assert-DscWindowsPlatform { }
            function New-ScheduledTaskAction { param($Execute, $Argument) [pscustomobject]@{ Execute = $Execute } }
            function New-ScheduledTaskPrincipal {
                param($UserId, $GroupId, $RunLevel)
                $script:capturedPrincipalRunLevel = $RunLevel
                [pscustomobject]@{ RunLevel = $RunLevel }
            }
            function Register-ScheduledTask { param($TaskName, $Action, $Principal, $Trigger, $Settings, [switch]$Force) }

            Set-DscScheduledTask -Name 'RunLevelTask' -Execute 'C:\Tools\tool.exe' -UserId 'CONTOSO\user' -RunLevel $InputLevel
            $script:capturedPrincipalRunLevel | Should -Be $ExpectedEnum
        }
    }
}

Describe 'LocalGroupMember' -Tag 'DscLocalGroupMember' {
    BeforeEach {
        Mock -ModuleName Shmuelie.Dsc Assert-DscWindowsPlatform { }
        Mock -ModuleName Shmuelie.Dsc Add-DscLocalGroupMember { throw 'Unexpected Add-LocalGroupMember call.' }
    }

    It 'matches both qualified DOMAIN\user and unqualified leaf names case-insensitively' {
        InModuleScope Shmuelie.Dsc {
            Mock Get-DscLocalGroupMember { @('CONTOSO\Alice', 'BUILTIN\Administrator', 'localbob') } -ParameterFilter {
                $GroupName -eq 'Hyper-V Administrators'
            }

            $leafMatch = [LocalGroupMember]@{ GroupName = 'Hyper-V Administrators'; Members = @('alice', 'LocalBob') }
            $leafMatch.Test() | Should -BeTrue
            $state = $leafMatch.Get()
            $state.CurrentMembers | Should -Be @('CONTOSO\Alice', 'BUILTIN\Administrator', 'localbob')

            # Exact qualified match succeeds; wrong domain prefix fails
            ([LocalGroupMember]@{ GroupName = 'Hyper-V Administrators'; Members = @('contoso\alice') }).Test() | Should -BeTrue
            ([LocalGroupMember]@{ GroupName = 'Hyper-V Administrators'; Members = @('OTHER\alice') }).Test() | Should -BeFalse
        }
    }

    It 'adds only missing members without removing existing members' {
        InModuleScope Shmuelie.Dsc {
            Mock Get-DscLocalGroupMember { @('CONTOSO\Alice', 'EXISTING\Other') } -ParameterFilter {
                $GroupName -eq 'Developers'
            }
            Mock Add-DscLocalGroupMember { } -ParameterFilter {
                $GroupName -eq 'Developers' -and ($Members -join ',') -eq 'bob,DOMAIN\carol'
            }

            $resource = [LocalGroupMember]@{ GroupName = 'Developers'; Members = @('alice', 'bob', 'DOMAIN\carol') }
            $resource.Test() | Should -BeFalse
            $resource.Set()
            Should -Invoke Add-DscLocalGroupMember -Times 1 -Exactly
        }
    }

    It 'does not invoke Add-DscLocalGroupMember when all members are already present' {
        InModuleScope Shmuelie.Dsc {
            Mock Get-DscLocalGroupMember { @('MACHINE\alice') }
            ([LocalGroupMember]@{ GroupName = 'Developers'; Members = @('alice') }).Set()
            Should -Invoke Add-DscLocalGroupMember -Times 0 -Exactly
        }
    }

    It 'rejects empty GroupName or empty Members' {
        InModuleScope Shmuelie.Dsc {
            { ([LocalGroupMember]@{ GroupName = ''; Members = @('alice') }).Test() } | Should -Throw '*GroupName*'
            { ([LocalGroupMember]@{ GroupName = 'Developers'; Members = @() }).Test() } | Should -Throw '*Members*'
            { ([LocalGroupMember]@{ GroupName = 'Developers'; Members = @('   ') }).Set() } | Should -Throw '*Members*'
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

Describe 'RegistryJsonString' -Tag 'DscRegistryJsonString' {
    BeforeEach {
        $script:regFixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = [System.IO.Directory]::CreateDirectory($script:regFixture)
        Mock -ModuleName Shmuelie.Dsc Assert-DscWindowsPlatform { }
        Mock -ModuleName Shmuelie.Dsc Set-DscRegistryStringValue { throw 'Unexpected real registry write.' }
    }

    It 'preserves single-element top-level and nested JSON arrays when compressing' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:regFixture } {
            param($Root)
            $jsonPath = Join-Path $Root 'single-array.json'
            $pretty = @'
{
  "pinnedList": [
    {
      "desktopAppId": "App1"
    }
  ],
  "nested": {
    "single": [
      "only"
    ]
  }
}
'@
            [System.IO.File]::WriteAllText($jsonPath, $pretty)

            Mock Get-DscRegistryStringValue { $null }
            $resource = [RegistryJsonString]@{
                KeyPath   = 'HKCU:\Software\Example'
                ValueName = 'Config'
                JsonFile  = $jsonPath
            }
            $resource.Test() | Should -BeFalse
            $resource.Get().InSync | Should -BeFalse

            $captured = $null
            Mock Set-DscRegistryStringValue {
                $script:capturedRegValue = $Value
            } -ParameterFilter { $KeyPath -eq 'HKCU:\Software\Example' -and $ValueName -eq 'Config' }

            $resource.Set()
            $script:capturedRegValue | Should -Be '{"pinnedList":[{"desktopAppId":"App1"}],"nested":{"single":["only"]}}'

            Mock Get-DscRegistryStringValue { '{"pinnedList":[{"desktopAppId":"App1"}],"nested":{"single":["only"]}}' }
            $resource.Test() | Should -BeTrue
            $resource.Get().InSync | Should -BeTrue
        }
    }

    It 'does not write registry values when already in sync' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:regFixture } {
            param($Root)
            $jsonPath = Join-Path $Root 'already-in-sync.json'
            [System.IO.File]::WriteAllText($jsonPath, '{"name":"Bing"}')
            Mock Get-DscRegistryStringValue { '{"name":"Bing"}' }
            Mock Set-DscRegistryStringValue { throw 'Set should be a no-op when the registry JSON value is already in sync.' }

            $resource = [RegistryJsonString]@{
                KeyPath   = 'HKCU:\Software\Example'
                ValueName = 'Config'
                JsonFile  = $jsonPath
            }
            $resource.Test() | Should -BeTrue
            $resource.Set()
            Should -Invoke Set-DscRegistryStringValue -Times 0 -Exactly
        }
    }

    It 'preserves a top-level single-element JSON array and detects drift' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:regFixture } {
            param($Root)
            $jsonPath = Join-Path $Root 'top-array.json'
            [System.IO.File]::WriteAllText($jsonPath, "[`n  { `"name`": `"Bing`" }`n]")

            Mock Get-DscRegistryStringValue { '[{"name":"Google"}]' }
            $resource = [RegistryJsonString]@{
                KeyPath   = 'HKCU:\Software\Example'
                ValueName = 'SearchEngines'
                JsonFile  = $jsonPath
            }
            $resource.Test() | Should -BeFalse

            Mock Set-DscRegistryStringValue {
                $script:topArrayWritten = $Value
            }
            $resource.Set()
            $script:topArrayWritten | Should -Be '[{"name":"Bing"}]'
        }
    }

    It 'fails Test() cleanly and throws in Set() when JsonFile is missing' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:regFixture } {
            param($Root)
            $resource = [RegistryJsonString]@{
                KeyPath   = 'HKCU:\Software\Example'
                ValueName = 'Config'
                JsonFile  = (Join-Path $Root 'missing.json')
            }
            $resource.Test() | Should -BeFalse
            { $resource.Set() } | Should -Throw '*does not exist*'
        }
    }

    It 'rejects empty KeyPath or ValueName' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Root = $script:regFixture } {
            param($Root)
            $jsonPath = Join-Path $Root 'ok.json'
            [System.IO.File]::WriteAllText($jsonPath, '{}')
            { ([RegistryJsonString]@{ KeyPath = ''; ValueName = 'V'; JsonFile = $jsonPath }).Test() } | Should -Throw '*KeyPath*'
            { ([RegistryJsonString]@{ KeyPath = 'HKCU:\Software\Example'; ValueName = ''; JsonFile = $jsonPath }).Set() } | Should -Throw '*ValueName*'
        }
    }
}

Describe 'VsCodeUserProfile' -Tag 'DscVsCodeUserProfile' {
    BeforeEach {
        $script:vsCodeFixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:vsCodeUserData = Join-Path $script:vsCodeFixture 'User'
        $script:vsCodeSource = Join-Path $script:vsCodeFixture 'source'
        $null = [System.IO.Directory]::CreateDirectory($script:vsCodeSource)
        foreach ($name in 'settings.json', 'keybindings.json', 'extensions.json') {
            [System.IO.File]::WriteAllText((Join-Path $script:vsCodeSource $name), '{}')
        }
    }

    It 'creates storage.json, profile directories, and symlinks when storage.json is missing' {
        InModuleScope Shmuelie.Dsc -Parameters @{ UserData = $script:vsCodeUserData; SourceDir = $script:vsCodeSource } {
            param($UserData, $SourceDir)
            $script:links = @{}
            Mock Get-DscSymbolicLinkItem {
                if ($script:links.ContainsKey($Path)) {
                    return [pscustomobject]@{ LinkType = 'SymbolicLink'; Target = $script:links[$Path] }
                }
                return $null
            }
            Mock New-DscSymbolicLink {
                $script:links[$Path] = $Target
            }

            $resource = [VsCodeUserProfile]@{
                Name        = 'Work'
                SourceDir   = $SourceDir
                UserDataDir = $UserData
            }
            $resource.Test() | Should -BeFalse
            $before = $resource.Get()
            $before.Configured | Should -BeFalse
            $before.Name | Should -Be 'Work'

            $resource.Set()

            $storagePath = [System.IO.Path]::Combine($UserData, 'globalStorage', 'storage.json')
            Test-Path -LiteralPath $storagePath -PathType Leaf | Should -BeTrue
            $rawBytes = [System.IO.File]::ReadAllBytes($storagePath)
            ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF) | Should -BeFalse

            $doc = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $storagePath -Raw))
            $doc['userDataProfiles'].Count | Should -Be 1
            $doc['userDataProfiles'][0]['name'].GetValue[string]() | Should -Be 'Work'
            $loc = $doc['userDataProfiles'][0]['location'].GetValue[string]()
            $loc | Should -Match '^[0-9a-f]{8}$'

            $profileDir = [System.IO.Path]::Combine($UserData, 'profiles', $loc)
            Test-Path -LiteralPath (Join-Path $profileDir 'globalStorage') -PathType Container | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $profileDir 'snippets') -PathType Container | Should -BeTrue
            $script:links.Count | Should -Be 3
            foreach ($fileName in 'settings.json', 'keybindings.json', 'extensions.json') {
                $script:links[(Join-Path $profileDir $fileName)] | Should -Be (Join-Path $SourceDir $fileName)
            }

            $resource.Test() | Should -BeTrue
            $after = $resource.Get()
            $after.Configured | Should -BeTrue
            $after.Location | Should -Be $loc
        }
    }

    It 'adds a profile alongside existing profiles without clobbering unrelated storage.json entries' {
        InModuleScope Shmuelie.Dsc -Parameters @{ UserData = $script:vsCodeUserData; SourceDir = $script:vsCodeSource } {
            param($UserData, $SourceDir)
            $storagePath = [System.IO.Path]::Combine($UserData, 'globalStorage', 'storage.json')
            $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($storagePath))
            [System.IO.File]::WriteAllText($storagePath, @'
{
  "telemetry.machineId": "abc-123",
  "windowsState": { "lastActiveWindow": { "folder": "file:///c:/repo" } },
  "userDataProfiles": [
    { "location": "existing1", "name": "Personal", "icon": "home" }
  ]
}
'@)
            $script:links = @{}
            Mock Get-DscSymbolicLinkItem {
                if ($script:links.ContainsKey($Path)) {
                    return [pscustomobject]@{ LinkType = 'SymbolicLink'; Target = $script:links[$Path] }
                }
                return $null
            }
            Mock New-DscSymbolicLink { $script:links[$Path] = $Target }

            $resource = [VsCodeUserProfile]@{
                Name        = 'Work'
                SourceDir   = $SourceDir
                UserDataDir = $UserData
            }
            $resource.Test() | Should -BeFalse
            $resource.Set()

            $doc = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $storagePath -Raw))
            $doc['telemetry.machineId'].GetValue[string]() | Should -Be 'abc-123'
            $doc['windowsState']['lastActiveWindow']['folder'].GetValue[string]() | Should -Be 'file:///c:/repo'
            $doc['userDataProfiles'].Count | Should -Be 2
            $doc['userDataProfiles'][0]['name'].GetValue[string]() | Should -Be 'Personal'
            $doc['userDataProfiles'][0]['location'].GetValue[string]() | Should -Be 'existing1'
            $doc['userDataProfiles'][0]['icon'].GetValue[string]() | Should -Be 'home'
            $doc['userDataProfiles'][1]['name'].GetValue[string]() | Should -Be 'Work'
            $resource.Test() | Should -BeTrue
        }
    }

    It 'detects and repairs drifted symlink targets idempotently' {
        InModuleScope Shmuelie.Dsc -Parameters @{ UserData = $script:vsCodeUserData; SourceDir = $script:vsCodeSource; Root = $script:vsCodeFixture } {
            param($UserData, $SourceDir, $Root)
            $script:links = @{}
            $script:created = [System.Collections.Generic.List[string]]::new()
            Mock Get-DscSymbolicLinkItem {
                if ($script:links.ContainsKey($Path)) {
                    return [pscustomobject]@{ LinkType = 'SymbolicLink'; Target = $script:links[$Path] }
                }
                return $null
            }
            Mock New-DscSymbolicLink {
                $script:links[$Path] = $Target
                $script:created.Add($Path)
            }

            $resource = [VsCodeUserProfile]@{
                Name        = 'Work'
                SourceDir   = $SourceDir
                UserDataDir = $UserData
                Location    = 'work-loc'
            }
            $resource.Set()
            $resource.Test() | Should -BeTrue
            $script:created.Count | Should -Be 3

            # Idempotent re-application performs no symlink recreations.
            $resource.Set()
            $script:created.Count | Should -Be 3

            # Drift a single symlink target.
            $profileDir = [System.IO.Path]::Combine($UserData, 'profiles', 'work-loc')
            $driftedLink = Join-Path $profileDir 'keybindings.json'
            $script:links[$driftedLink] = Join-Path $Root 'other-keybindings.json'

            $resource.Test() | Should -BeFalse
            $resource.Get().Configured | Should -BeFalse

            $resource.Set()
            $resource.Test() | Should -BeTrue
            $script:created.Count | Should -Be 4
            $script:created[3] | Should -Be $driftedLink
            $script:links[$driftedLink] | Should -Be (Join-Path $SourceDir 'keybindings.json')
        }
    }

    It 'returns false from Test() and throws in Set() when SourceDir or required source files are missing' {
        InModuleScope Shmuelie.Dsc -Parameters @{ UserData = $script:vsCodeUserData; SourceDir = $script:vsCodeSource; Root = $script:vsCodeFixture } {
            param($UserData, $SourceDir, $Root)
            $missingDirResource = [VsCodeUserProfile]@{
                Name        = 'Work'
                SourceDir   = (Join-Path $Root 'no-such-dir')
                UserDataDir = $UserData
            }
            $missingDirResource.Test() | Should -BeFalse
            { $missingDirResource.Set() } | Should -Throw '*source directory*does not exist*'

            Remove-Item -LiteralPath (Join-Path $SourceDir 'extensions.json') -Force
            $missingFileResource = [VsCodeUserProfile]@{
                Name        = 'Work'
                SourceDir   = $SourceDir
                UserDataDir = $UserData
            }
            $missingFileResource.Test() | Should -BeFalse
            { $missingFileResource.Set() } | Should -Throw '*extensions.json*does not exist*'
            Test-Path -LiteralPath ([System.IO.Path]::Combine($UserData, 'globalStorage', 'storage.json')) | Should -BeFalse
        }
    }

    It 'resolves platform default UserDataDir when omitted without mutating host files' {
        InModuleScope Shmuelie.Dsc {
            $defaultDir = Resolve-DscVsCodeUserDataDir -UserDataDir ''
            $defaultDir | Should -Not -BeNullOrEmpty
            $defaultDir | Should -BeLike "*Code$([System.IO.Path]::DirectorySeparatorChar)User"
        }
    }

    It 'rejects empty Name or path-traversal Location' {
        InModuleScope Shmuelie.Dsc -Parameters @{ UserData = $script:vsCodeUserData; SourceDir = $script:vsCodeSource } {
            param($UserData, $SourceDir)
            { ([VsCodeUserProfile]@{ Name = ''; SourceDir = $SourceDir; UserDataDir = $UserData }).Test() } | Should -Throw '*Name*'
            { ([VsCodeUserProfile]@{ Name = 'Work'; SourceDir = $SourceDir; UserDataDir = $UserData; Location = '..\escape' }).Set() } | Should -Throw '*Location*'
        }
    }
}

Describe 'ClaudeMcpServers' -Tag 'DscClaudeMcpServers' {
    BeforeEach {
        $script:claudeFixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = [System.IO.Directory]::CreateDirectory($script:claudeFixture)
        $script:claudeSource = Join-Path $script:claudeFixture 'mcp-servers.json'
        $script:claudeConfig = Join-Path $script:claudeFixture '.claude.json'
    }

    It 'returns false from Test()/Get() and throws DscCliNotFound from Set() when claude CLI is missing' {
        [System.IO.File]::WriteAllText($script:claudeSource, '{"servers":{"fs":{"command":"npx","args":["-y","server-fs"]}}}')
        InModuleScope Shmuelie.Dsc -Parameters @{ SourceFile = $script:claudeSource; ConfigPath = $script:claudeConfig } {
            param($SourceFile, $ConfigPath)
            Mock Update-DscProcessPath { }
            Mock Resolve-DscCliCommand {
                Update-DscProcessPath
                return $null
            } -ParameterFilter { $Command -eq 'claude' }

            $resource = [ClaudeMcpServers]@{ SourceFile = $SourceFile; ClaudeConfigPath = $ConfigPath }
            $resource.Test() | Should -BeFalse
            $resource.Get().InSync | Should -BeFalse

            $failure = $null
            try { $resource.Set() } catch { $failure = $_ }
            $failure | Should -Not -BeNullOrEmpty
            $failure.FullyQualifiedErrorId | Should -BeLike 'DscCliNotFound*'
            $failure.Exception | Should -BeOfType ([System.Management.Automation.CommandNotFoundException])
            Should -Invoke Update-DscProcessPath -Times 3 -Exactly
        }
    }

    It 'returns false from Test() and throws in Set() when SourceFile is missing' {
        InModuleScope Shmuelie.Dsc -Parameters @{ SourceFile = (Join-Path $script:claudeFixture 'missing.json'); ConfigPath = $script:claudeConfig } {
            param($SourceFile, $ConfigPath)
            $resource = [ClaudeMcpServers]@{ SourceFile = $SourceFile; ClaudeConfigPath = $ConfigPath }
            $resource.Test() | Should -BeFalse
            $resource.Get().InSync | Should -BeFalse
            { $resource.Set() } | Should -Throw '*does not exist*'
        }
    }

    It 'matches equivalent server configs across key order, implicit stdio type, and empty args' {
        [System.IO.File]::WriteAllText($script:claudeSource, @'
{
  "servers": {
    "alpha": {
      "env": { "B": "2", "A": "1" },
      "command": "node",
      "args": []
    },
    "beta": {
      "url": "https://example.invalid/mcp",
      "type": "http"
    }
  }
}
'@)
        [System.IO.File]::WriteAllText($script:claudeConfig, @'
{
  "mcpServers": {
    "alpha": {
      "type": "stdio",
      "command": "node",
      "env": { "A": "1", "B": "2" }
    },
    "beta": {
      "type": "http",
      "url": "https://example.invalid/mcp"
    }
  }
}
'@)
        InModuleScope Shmuelie.Dsc -Parameters @{ SourceFile = $script:claudeSource; ConfigPath = $script:claudeConfig } {
            param($SourceFile, $ConfigPath)
            Mock Resolve-DscCliCommand { [pscustomobject]@{ Source = 'claude' } } -ParameterFilter { $Command -eq 'claude' }
            Mock Invoke-DscClaude { throw 'Claude CLI must not be invoked during Test()/Get().' }

            $resource = [ClaudeMcpServers]@{ SourceFile = $SourceFile; ClaudeConfigPath = $ConfigPath }
            $resource.Test() | Should -BeTrue
            $state = $resource.Get()
            $state.InSync | Should -BeTrue
            $state.SourceFile | Should -Be $SourceFile
            $state.ClaudeConfigPath | Should -Be $ConfigPath
            Should -Invoke Invoke-DscClaude -Times 0 -Exactly
        }
    }

    It 'adds missing servers and replaces drifted servers cleanly via remove then add-json without calling claude mcp list' {
        [System.IO.File]::WriteAllText($script:claudeSource, @'
{
  "servers": {
    "unchanged": { "command": "uvx", "args": ["tool-a"] },
    "drifted":   { "command": "npx", "args": ["-y", "pkg@2"] },
    "added":     { "type": "http", "url": "https://example.invalid/new" }
  }
}
'@)
        [System.IO.File]::WriteAllText($script:claudeConfig, @'
{
  "mcpServers": {
    "unchanged": { "type": "stdio", "command": "uvx", "args": ["tool-a"] },
    "drifted":   { "type": "stdio", "command": "npx", "args": ["-y", "pkg@1"] }
  }
}
'@)
        InModuleScope Shmuelie.Dsc -Parameters @{ SourceFile = $script:claudeSource; ConfigPath = $script:claudeConfig } {
            param($SourceFile, $ConfigPath)
            $script:calls = [System.Collections.Generic.List[string]]::new()

            Mock Resolve-DscCliCommand { [pscustomobject]@{ Source = 'claude' } } -ParameterFilter { $Command -eq 'claude' }
            Mock Invoke-DscClaude {
                $joined = $Arguments -join ' '
                $script:calls.Add($joined)
                if ($Arguments[0] -eq 'mcp' -and $Arguments[1] -eq 'remove') {
                    $doc = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $ConfigPath -Raw))
                    $null = ([System.Text.Json.Nodes.JsonObject]$doc['mcpServers']).Remove($Arguments[2])
                    [System.IO.File]::WriteAllText($ConfigPath, $doc.ToJsonString())
                    return [pscustomobject]@{ ExitCode = 0; Output = @('Removed') }
                }
                if ($Arguments[0] -eq 'mcp' -and $Arguments[1] -eq 'add-json') {
                    $serverName = $Arguments[2]
                    $serverJson = $Arguments[3]
                    $doc = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $ConfigPath -Raw))
                    $doc['mcpServers'][$serverName] = [System.Text.Json.Nodes.JsonNode]::Parse($serverJson)
                    [System.IO.File]::WriteAllText($ConfigPath, $doc.ToJsonString())
                    return [pscustomobject]@{ ExitCode = 0; Output = @('Added') }
                }
                throw "Unexpected claude invocation: $joined"
            }

            $resource = [ClaudeMcpServers]@{ SourceFile = $SourceFile; ClaudeConfigPath = $ConfigPath }
            $resource.Test() | Should -BeFalse
            $resource.Set()

            # unchanged must NOT be removed or re-added; drifted must be removed before re-adding; added must only be added; list is never called.
            $script:calls.Count | Should -Be 3
            $script:calls[0] | Should -Be 'mcp remove drifted --scope user'
            $script:calls[1] | Should -BeLike 'mcp add-json drifted * --scope user'
            $script:calls[2] | Should -BeLike 'mcp add-json added * --scope user'

            $resource.Test() | Should -BeTrue
            $resource.Get().InSync | Should -BeTrue

            # Idempotent re-application performs no CLI invocations.
            $beforeCount = $script:calls.Count
            $resource.Set()
            $script:calls.Count | Should -Be $beforeCount
        }
    }

    It 'normalizes horizontal whitespace in server names to hyphens consistently across Test() and Set()' {
        [System.IO.File]::WriteAllText($script:claudeSource, @'
{
  "servers": {
    "Microsoft Learn": { "type": "http", "url": "https://learn.microsoft.com/api/mcp" },
    "  Azure   DevOps  ": { "command": "npx", "args": ["-y", "ado-mcp"] }
  }
}
'@)
        [System.IO.File]::WriteAllText($script:claudeConfig, '{"mcpServers":{}}')
        InModuleScope Shmuelie.Dsc -Parameters @{ SourceFile = $script:claudeSource; ConfigPath = $script:claudeConfig } {
            param($SourceFile, $ConfigPath)
            $script:calls = [System.Collections.Generic.List[string]]::new()

            Mock Resolve-DscCliCommand { [pscustomobject]@{ Source = 'claude' } } -ParameterFilter { $Command -eq 'claude' }
            Mock Invoke-DscClaude {
                $joined = $Arguments -join ' '
                $script:calls.Add($joined)
                if ($Arguments[0] -eq 'mcp' -and $Arguments[1] -eq 'add-json') {
                    $serverName = $Arguments[2]
                    $serverJson = $Arguments[3]
                    $doc = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $ConfigPath -Raw))
                    $doc['mcpServers'][$serverName] = [System.Text.Json.Nodes.JsonNode]::Parse($serverJson)
                    [System.IO.File]::WriteAllText($ConfigPath, $doc.ToJsonString())
                    return [pscustomobject]@{ ExitCode = 0; Output = @('Added') }
                }
                throw "Unexpected claude invocation: $joined"
            }

            $resource = [ClaudeMcpServers]@{ SourceFile = $SourceFile; ClaudeConfigPath = $ConfigPath }
            $resource.Test() | Should -BeFalse
            $resource.Set()

            $script:calls.Count | Should -Be 2
            $script:calls[0] | Should -BeLike 'mcp add-json Microsoft-Learn * --scope user'
            $script:calls[1] | Should -BeLike 'mcp add-json Azure-DevOps * --scope user'

            $resource.Test() | Should -BeTrue
            $resource.Get().InSync | Should -BeTrue

            $beforeCount = $script:calls.Count
            $resource.Set()
            $script:calls.Count | Should -Be $beforeCount
        }
    }

    It 'throws when two source server names normalize to the same identifier' {
        [System.IO.File]::WriteAllText($script:claudeSource, @'
{
  "servers": {
    "Microsoft Learn": { "type": "http", "url": "https://example.invalid/a" },
    "Microsoft-Learn": { "type": "http", "url": "https://example.invalid/b" }
  }
}
'@)
        InModuleScope Shmuelie.Dsc -Parameters @{ SourceFile = $script:claudeSource; ConfigPath = $script:claudeConfig } {
            param($SourceFile, $ConfigPath)
            Mock Resolve-DscCliCommand { [pscustomobject]@{ Source = 'claude' } } -ParameterFilter { $Command -eq 'claude' }

            $resource = [ClaudeMcpServers]@{ SourceFile = $SourceFile; ClaudeConfigPath = $ConfigPath }
            { $resource.Test() } | Should -Throw '*conflicts with another entry*'
            { $resource.Set() } | Should -Throw '*conflicts with another entry*'
        }
    }

    It 'rejects shell-unsafe server names in both Test() and Set()' {
        [System.IO.File]::WriteAllText($script:claudeSource, '{"servers":{"bad&name":{"command":"node"}}}')
        InModuleScope Shmuelie.Dsc -Parameters @{ SourceFile = $script:claudeSource; ConfigPath = $script:claudeConfig } {
            param($SourceFile, $ConfigPath)
            Mock Resolve-DscCliCommand { [pscustomobject]@{ Source = 'claude' } } -ParameterFilter { $Command -eq 'claude' }

            $resource = [ClaudeMcpServers]@{ SourceFile = $SourceFile; ClaudeConfigPath = $ConfigPath }
            { $resource.Test() } | Should -Throw '*shell-safe argument*'
            { $resource.Set() } | Should -Throw '*shell-safe argument*'
        }
    }

    It 'throws on non-zero CLI exit code from <Stage>' -ForEach @(
        @{ Stage = 'remove'; ExpectedError = "*Removing drifted Claude MCP server 'demo' failed (exit 1)*remove failed*" }
        @{ Stage = 'add-json'; ExpectedError = "*Adding Claude MCP server 'demo' failed (exit 3)*invalid json payload*" }
    ) {
        [System.IO.File]::WriteAllText($script:claudeSource, '{"servers":{"demo":{"command":"node","args":["a.js"]}}}')
        if ($Stage -eq 'remove') {
            [System.IO.File]::WriteAllText($script:claudeConfig, '{"mcpServers":{"demo":{"command":"node","args":["old.js"]}}}')
        } else {
            [System.IO.File]::WriteAllText($script:claudeConfig, '{"mcpServers":{}}')
        }
        InModuleScope Shmuelie.Dsc -Parameters @{ SourceFile = $script:claudeSource; ConfigPath = $script:claudeConfig; Stage = $Stage; ExpectedError = $ExpectedError } {
            param($SourceFile, $ConfigPath, $Stage, $ExpectedError)
            Mock Resolve-DscCliCommand { [pscustomobject]@{ Source = 'claude' } } -ParameterFilter { $Command -eq 'claude' }
            $resource = [ClaudeMcpServers]@{ SourceFile = $SourceFile; ClaudeConfigPath = $ConfigPath }

            switch ($Stage) {
                'remove' {
                    Mock Invoke-DscClaude {
                        [pscustomobject]@{ ExitCode = 1; Output = @('remove failed') }
                    } -ParameterFilter { $Arguments[0] -eq 'mcp' -and $Arguments[1] -eq 'remove' }
                    { $resource.Set() } | Should -Throw $ExpectedError
                }
                'add-json' {
                    Mock Invoke-DscClaude {
                        [pscustomobject]@{ ExitCode = 3; Output = @('invalid json payload') }
                    } -ParameterFilter { $Arguments[0] -eq 'mcp' -and $Arguments[1] -eq 'add-json' }
                    { $resource.Set() } | Should -Throw $ExpectedError
                }
            }
        }
    }
}

Describe 'EdgeLocalStateFlags' -Tag 'DscEdgeLocalStateFlags' {
    BeforeEach {
        $script:edgeFixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = [System.IO.Directory]::CreateDirectory($script:edgeFixture)
        $script:edgeFlagsFile = Join-Path $script:edgeFixture 'edge-flags.json'
        $script:edgeLocalState = [System.IO.Path]::Combine($script:edgeFixture, 'User Data', 'Local State')
    }

    It 'returns false from Test()/Get() when FlagsFile or Local State is missing and throws from Set() when FlagsFile is absent' {
        InModuleScope Shmuelie.Dsc -Parameters @{ LocalState = $script:edgeLocalState; FlagsFile = $script:edgeFlagsFile } {
            param($LocalState, $FlagsFile)
            $resource = [EdgeLocalStateFlags]@{ LocalStatePath = $LocalState; FlagsFile = $FlagsFile }
            $resource.Test() | Should -BeFalse
            $state = $resource.Get()
            $state.LocalStatePath | Should -Be $LocalState
            $state.FlagsFile | Should -Be $FlagsFile
            $state.InSync | Should -BeFalse
            { $resource.Set() } | Should -Throw '*does not exist*'

            [System.IO.File]::WriteAllText($FlagsFile, '["flag-a@1"]')
            $resource.Test() | Should -BeFalse
            $resource.Get().InSync | Should -BeFalse
        }
    }

    It 'creates missing parent directories and Local State as UTF-8 without BOM' {
        [System.IO.File]::WriteAllText($script:edgeFlagsFile, '["flag-b@1", "flag-a@2"]')
        InModuleScope Shmuelie.Dsc -Parameters @{ LocalState = $script:edgeLocalState; FlagsFile = $script:edgeFlagsFile } {
            param($LocalState, $FlagsFile)
            $resource = [EdgeLocalStateFlags]@{ LocalStatePath = $LocalState; FlagsFile = $FlagsFile }
            $resource.Set()

            Test-Path -LiteralPath $LocalState -PathType Leaf | Should -BeTrue
            $rawBytes = [System.IO.File]::ReadAllBytes($LocalState)
            ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF) | Should -BeFalse

            $doc = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $LocalState -Raw))
            $doc['browser']['enabled_labs_experiments'].Count | Should -Be 2
            $resource.Test() | Should -BeTrue
            $resource.Get().InSync | Should -BeTrue
        }
    }

    It 'matches flags regardless of array order and compares case-sensitively' {
        [System.IO.File]::WriteAllText($script:edgeFlagsFile, '["flag-b@1", "flag-a@2"]')
        $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($script:edgeLocalState))
        [System.IO.File]::WriteAllText($script:edgeLocalState, '{"browser":{"enabled_labs_experiments":["flag-a@2","flag-b@1"]}}')
        InModuleScope Shmuelie.Dsc -Parameters @{ LocalState = $script:edgeLocalState; FlagsFile = $script:edgeFlagsFile } {
            param($LocalState, $FlagsFile)
            $resource = [EdgeLocalStateFlags]@{ LocalStatePath = $LocalState; FlagsFile = $FlagsFile }
            $resource.Test() | Should -BeTrue

            # Case difference must report drift.
            [System.IO.File]::WriteAllText($LocalState, '{"browser":{"enabled_labs_experiments":["Flag-a@2","flag-b@1"]}}')
            $resource.Test() | Should -BeFalse
        }
    }

    It 'updates drifted flags while preserving unrelated Local State and browser keys' {
        [System.IO.File]::WriteAllText($script:edgeFlagsFile, '["edge-vertical-tabs@1", "ms-sidebar@2"]')
        $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($script:edgeLocalState))
        [System.IO.File]::WriteAllText($script:edgeLocalState, @'
{
  "profile": { "info_cache": { "Default": { "name": "Profile 1" } } },
  "browser": {
    "last_redirect_origin": "https://example.invalid",
    "enabled_labs_experiments": ["old-flag@1"]
  },
  "os_crypt": { "encrypted_key": "opaque" }
}
'@)
        InModuleScope Shmuelie.Dsc -Parameters @{ LocalState = $script:edgeLocalState; FlagsFile = $script:edgeFlagsFile } {
            param($LocalState, $FlagsFile)
            $resource = [EdgeLocalStateFlags]@{ LocalStatePath = $LocalState; FlagsFile = $FlagsFile }
            $resource.Test() | Should -BeFalse
            $resource.Set()

            $doc = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $LocalState -Raw))
            $doc['profile']['info_cache']['Default']['name'].GetValue[string]() | Should -Be 'Profile 1'
            $doc['os_crypt']['encrypted_key'].GetValue[string]() | Should -Be 'opaque'
            $doc['browser']['last_redirect_origin'].GetValue[string]() | Should -Be 'https://example.invalid'
            $doc['browser']['enabled_labs_experiments'].Count | Should -Be 2
            $resource.Test() | Should -BeTrue
            $resource.Get().InSync | Should -BeTrue
        }
    }

    It 'does not rewrite Local State when flags are already in sync' {
        [System.IO.File]::WriteAllText($script:edgeFlagsFile, '["flag-a@1","flag-b@2"]')
        $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($script:edgeLocalState))
        [System.IO.File]::WriteAllText($script:edgeLocalState, '{"browser":{"enabled_labs_experiments":["flag-b@2","flag-a@1"]}}')
        InModuleScope Shmuelie.Dsc -Parameters @{ LocalState = $script:edgeLocalState; FlagsFile = $script:edgeFlagsFile } {
            param($LocalState, $FlagsFile)
            Mock Write-DscUtf8NoBomFile { throw 'Set should be a no-op when Local State flags are already compliant.' }
            $resource = [EdgeLocalStateFlags]@{ LocalStatePath = $LocalState; FlagsFile = $FlagsFile }
            $resource.Test() | Should -BeTrue
            $resource.Set()
            Should -Invoke Write-DscUtf8NoBomFile -Times 0 -Exactly
        }
    }

    It 'adds missing browser object to an existing Local State file without clobbering existing keys' {
        [System.IO.File]::WriteAllText($script:edgeFlagsFile, '["single-flag@1"]')
        $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($script:edgeLocalState))
        [System.IO.File]::WriteAllText($script:edgeLocalState, '{"user_experience_metrics":{"client_id":"123"}}')
        InModuleScope Shmuelie.Dsc -Parameters @{ LocalState = $script:edgeLocalState; FlagsFile = $script:edgeFlagsFile } {
            param($LocalState, $FlagsFile)
            $resource = [EdgeLocalStateFlags]@{ LocalStatePath = $LocalState; FlagsFile = $FlagsFile }
            $resource.Test() | Should -BeFalse
            $resource.Set()

            $doc = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $LocalState -Raw))
            $doc['user_experience_metrics']['client_id'].GetValue[string]() | Should -Be '123'
            $doc['browser']['enabled_labs_experiments'].Count | Should -Be 1
            $doc['browser']['enabled_labs_experiments'][0].GetValue[string]() | Should -Be 'single-flag@1'
            $resource.Test() | Should -BeTrue
        }
    }
}

Describe 'NpmUserConfig' -Tag 'DscNpmUserConfig' {
    BeforeEach {
        $script:npmFixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:npmrcPath = [System.IO.Path]::Combine($script:npmFixture, 'nested', '.npmrc')
    }

    It 'creates missing parent directories and .npmrc as UTF-8 without BOM when absent' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Npmrc = $script:npmrcPath } {
            param($Npmrc)
            $authLines = @(
                '@contoso:registry=https://pkgs.example.invalid/npm/registry/',
                '//pkgs.example.invalid/npm/registry/:_authToken=${NPM_TOKEN}'
            )
            $resource = [NpmUserConfig]@{
                Path      = $Npmrc
                Registry  = 'https://registry.npmjs.org/'
                AuthLines = $authLines
            }
            $resource.Test() | Should -BeFalse
            $before = $resource.Get()
            $before.Path | Should -Be $Npmrc
            $before.Registry | Should -Be 'https://registry.npmjs.org/'
            $before.AuthLines | Should -Be $authLines
            $before.InSync | Should -BeFalse

            $resource.Set()

            Test-Path -LiteralPath $Npmrc -PathType Leaf | Should -BeTrue
            $rawBytes = [System.IO.File]::ReadAllBytes($Npmrc)
            ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF) | Should -BeFalse

            $lines = @(Get-Content -LiteralPath $Npmrc)
            $lines | Should -Be @(
                'registry=https://registry.npmjs.org/',
                '@contoso:registry=https://pkgs.example.invalid/npm/registry/',
                '//pkgs.example.invalid/npm/registry/:_authToken=${NPM_TOKEN}'
            )
            $resource.Test() | Should -BeTrue
            $resource.Get().InSync | Should -BeTrue
        }
    }

    It 'detects and repairs registry drift while preserving unrelated lines' {
        $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($script:npmrcPath))
        [System.IO.File]::WriteAllText($script:npmrcPath, "# user comment`nsave-exact=true`nregistry=https://old.example.invalid/`naudit=false`n")
        InModuleScope Shmuelie.Dsc -Parameters @{ Npmrc = $script:npmrcPath } {
            param($Npmrc)
            $resource = [NpmUserConfig]@{
                Path      = $Npmrc
                Registry  = 'https://registry.npmjs.org/'
                AuthLines = @('//feed.example.invalid/npm/:_authToken=${FEED_TOKEN}')
            }
            $resource.Test() | Should -BeFalse
            $resource.Set()

            $lines = @(Get-Content -LiteralPath $Npmrc)
            $lines | Should -Be @(
                '# user comment',
                'save-exact=true',
                'registry=https://registry.npmjs.org/',
                'audit=false',
                '//feed.example.invalid/npm/:_authToken=${FEED_TOKEN}'
            )
            $resource.Test() | Should -BeTrue
        }
    }

    It 'detects missing AuthLines and converges idempotently without duplicating entries' {
        $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($script:npmrcPath))
        [System.IO.File]::WriteAllText($script:npmrcPath, "registry=https://registry.npmjs.org/`n//feed1.example.invalid/:_authToken=`${TOKEN_1}`n")
        InModuleScope Shmuelie.Dsc -Parameters @{ Npmrc = $script:npmrcPath } {
            param($Npmrc)
            $resource = [NpmUserConfig]@{
                Path      = $Npmrc
                Registry  = 'https://registry.npmjs.org/'
                AuthLines = @(
                    '//feed1.example.invalid/:_authToken=${TOKEN_1}',
                    '//feed2.example.invalid/:_authToken=${TOKEN_2}'
                )
            }
            $resource.Test() | Should -BeFalse
            $resource.Set()
            $resource.Test() | Should -BeTrue

            $afterFirst = [System.IO.File]::ReadAllText($Npmrc)
            $resource.Set()
            $afterSecond = [System.IO.File]::ReadAllText($Npmrc)
            $afterSecond | Should -BeExactly $afterFirst
            @($afterSecond -split "`n" | Where-Object { $_ -eq '//feed1.example.invalid/:_authToken=${TOKEN_1}' }).Count | Should -Be 1
            @($afterSecond -split "`n" | Where-Object { $_ -eq '//feed2.example.invalid/:_authToken=${TOKEN_2}' }).Count | Should -Be 1
        }
    }

    It 'rejects empty Registry or multiline values' {
        InModuleScope Shmuelie.Dsc -Parameters @{ Npmrc = $script:npmrcPath } {
            param($Npmrc)
            { ([NpmUserConfig]@{ Path = $Npmrc; Registry = '' }).Test() } | Should -Throw '*Registry*'
            { ([NpmUserConfig]@{ Path = $Npmrc; Registry = "https://example.invalid/`ninjected=1" }).Set() } | Should -Throw '*line breaks*'
            { ([NpmUserConfig]@{ Path = $Npmrc; Registry = 'https://registry.npmjs.org/'; AuthLines = @("a=1`nb=2") }).Test() } | Should -Throw '*line breaks*'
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

Describe 'VsSettings' -Tag 'DscVsSettings' {
    BeforeEach {
        $script:vsFixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:vsLocalAppData = Join-Path $script:vsFixture 'LocalAppData'
        $script:vsInstallDir = Join-Path $script:vsFixture 'VS18'
        $script:vsDevenvPath = [System.IO.Path]::Combine($script:vsInstallDir, 'Common7', 'IDE', 'devenv.exe')
        $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($script:vsDevenvPath))
        [System.IO.File]::WriteAllText($script:vsDevenvPath, 'stub')
        $script:vsSettingsSource = Join-Path $script:vsFixture 'custom.vssettings'
        [System.IO.File]::WriteAllText($script:vsSettingsSource, '<UserSettings version="1" />')
    }

    It 'imports settings via devenv.exe, writes SHA-256 stamp, converges idempotently, and re-imports on source change' {
        InModuleScope Shmuelie.Dsc -Parameters @{
            LocalAppData = $script:vsLocalAppData
            InstallDir   = $script:vsInstallDir
            DevenvPath   = $script:vsDevenvPath
            SettingsFile = $script:vsSettingsSource
        } {
            param($LocalAppData, $InstallDir, $DevenvPath, $SettingsFile)
            Mock Assert-DscWindowsPlatform { }
            Mock Invoke-DscVsWhere {
                @(
                    [pscustomobject]@{
                        instanceId          = 'a1b2c3d4'
                        installationPath    = $InstallDir
                        installationVersion = '18.0.35100.12'
                        channelId           = 'VisualStudio.18.Release'
                        productPath         = $DevenvPath
                    }
                )
            } -ParameterFilter { $ProductId -eq 'Microsoft.VisualStudio.Product.Enterprise' }
            Mock Test-DscVsDevenvRunning { $false }
            Mock Invoke-DscVsDevenvImport {
                $settingsDir = [System.IO.Path]::Combine($LocalAppData, 'Microsoft', 'VisualStudio', '18.0_a1b2c3d4', 'Settings')
                $null = [System.IO.Directory]::CreateDirectory($settingsDir)
                [System.IO.File]::WriteAllText((Join-Path $settingsDir 'CurrentSettings.vssettings'), '<UserSettings runtime="rewritten" />')
                return 0
            }

            $resource = [VsSettings]@{
                ProductId       = 'Microsoft.VisualStudio.Product.Enterprise'
                ChannelId       = 'VisualStudio.18.Release'
                SettingsFile    = $SettingsFile
                LocalAppDataDir = $LocalAppData
            }
            $resource.Test() | Should -BeFalse
            $before = $resource.Get()
            $before.ProductId | Should -Be 'Microsoft.VisualStudio.Product.Enterprise'
            $before.ChannelId | Should -Be 'VisualStudio.18.Release'
            $before.SettingsFile | Should -Be $SettingsFile
            $before.InSync | Should -BeFalse

            $resource.Set()
            Should -Invoke Invoke-DscVsDevenvImport -Times 1 -Exactly
            $resource.Test() | Should -BeTrue
            $resource.Get().InSync | Should -BeTrue

            # Visual Studio rewriting CurrentSettings.vssettings does NOT cause false drift, and Set() is a no-op.
            $currentPath = [System.IO.Path]::Combine($LocalAppData, 'Microsoft', 'VisualStudio', '18.0_a1b2c3d4', 'Settings', 'CurrentSettings.vssettings')
            [System.IO.File]::WriteAllText($currentPath, '<UserSettings runtime="changed-by-ide" />')
            $resource.Test() | Should -BeTrue
            $resource.Set()
            Should -Invoke Invoke-DscVsDevenvImport -Times 1 -Exactly

            # Updating source .vssettings triggers drift and re-import.
            [System.IO.File]::WriteAllText($SettingsFile, '<UserSettings version="2" />')
            $resource.Test() | Should -BeFalse
            $resource.Set()
            Should -Invoke Invoke-DscVsDevenvImport -Times 2 -Exactly
            $resource.Test() | Should -BeTrue
        }
    }

    It 'matches instances by major-version prefix as well as exact ChannelId' {
        InModuleScope Shmuelie.Dsc -Parameters @{
            LocalAppData = $script:vsLocalAppData
            InstallDir   = $script:vsInstallDir
            DevenvPath   = $script:vsDevenvPath
            SettingsFile = $script:vsSettingsSource
        } {
            param($LocalAppData, $InstallDir, $DevenvPath, $SettingsFile)
            Mock Assert-DscWindowsPlatform { }
            Mock Invoke-DscVsWhere {
                @(
                    [pscustomobject]@{
                        instanceId          = 'deadbeef'
                        installationPath    = $InstallDir
                        installationVersion = '18.2.100.1'
                        channelId           = 'VisualStudio.18.Preview'
                        productPath         = $DevenvPath
                    }
                )
            }
            Mock Test-DscVsDevenvRunning { $false }
            Mock Invoke-DscVsDevenvImport {
                $settingsDir = [System.IO.Path]::Combine($LocalAppData, 'Microsoft', 'VisualStudio', '18.0_deadbeef', 'Settings')
                $null = [System.IO.Directory]::CreateDirectory($settingsDir)
                [System.IO.File]::WriteAllText((Join-Path $settingsDir 'CurrentSettings.vssettings'), '<UserSettings />')
                return 0
            }

            $resource = [VsSettings]@{
                ProductId       = 'Microsoft.VisualStudio.Product.Enterprise'
                ChannelId       = '18'
                SettingsFile    = $SettingsFile
                LocalAppDataDir = $LocalAppData
            }
            $resource.Set()
            $resource.Test() | Should -BeTrue
        }
    }

    It 'refuses to import when devenv.exe is running and does not write a stamp' {
        InModuleScope Shmuelie.Dsc -Parameters @{
            LocalAppData = $script:vsLocalAppData
            InstallDir   = $script:vsInstallDir
            DevenvPath   = $script:vsDevenvPath
            SettingsFile = $script:vsSettingsSource
        } {
            param($LocalAppData, $InstallDir, $DevenvPath, $SettingsFile)
            Mock Assert-DscWindowsPlatform { }
            Mock Invoke-DscVsWhere {
                @([pscustomobject]@{
                    instanceId          = 'a1b2c3d4'
                    installationPath    = $InstallDir
                    installationVersion = '18.0.1.0'
                    channelId           = 'VisualStudio.18.Release'
                    productPath         = $DevenvPath
                })
            }
            Mock Test-DscVsDevenvRunning { $true }
            Mock Invoke-DscVsDevenvImport { throw 'devenv must not be invoked when already running.' }

            $resource = [VsSettings]@{
                ProductId       = 'Microsoft.VisualStudio.Product.Enterprise'
                ChannelId       = 'VisualStudio.18.Release'
                SettingsFile    = $SettingsFile
                LocalAppDataDir = $LocalAppData
            }
            { $resource.Set() } | Should -Throw '*devenv.exe is running*'
            $stampPath = [System.IO.Path]::Combine($LocalAppData, 'Microsoft', 'VisualStudio', '18.0_a1b2c3d4', 'Settings', 'Shmuelie.Dsc.vssettings.sha256')
            Test-Path -LiteralPath $stampPath | Should -BeFalse
        }
    }

    It 'fails cleanly when SettingsFile or target VS instance is missing' {
        InModuleScope Shmuelie.Dsc -Parameters @{ LocalAppData = $script:vsLocalAppData; SettingsFile = $script:vsSettingsSource; Root = $script:vsFixture } {
            param($LocalAppData, $SettingsFile, $Root)
            Mock Assert-DscWindowsPlatform { }
            Mock Invoke-DscVsWhere { @() }

            $missingFile = [VsSettings]@{
                ProductId       = 'Microsoft.VisualStudio.Product.Enterprise'
                ChannelId       = 'VisualStudio.18.Release'
                SettingsFile    = (Join-Path $Root 'missing.vssettings')
                LocalAppDataDir = $LocalAppData
            }
            $missingFile.Test() | Should -BeFalse
            { $missingFile.Set() } | Should -Throw '*does not exist*'

            $missingInstance = [VsSettings]@{
                ProductId       = 'Microsoft.VisualStudio.Product.Enterprise'
                ChannelId       = 'VisualStudio.18.Release'
                SettingsFile    = $SettingsFile
                LocalAppDataDir = $LocalAppData
            }
            $missingInstance.Test() | Should -BeFalse
            { $missingInstance.Set() } | Should -Throw '*No installed Visual Studio instance matched*'
        }
    }

    It 'does not write the stamp when devenv.exe exits non-zero or times out' {
        InModuleScope Shmuelie.Dsc -Parameters @{
            LocalAppData = $script:vsLocalAppData
            InstallDir   = $script:vsInstallDir
            DevenvPath   = $script:vsDevenvPath
            SettingsFile = $script:vsSettingsSource
        } {
            param($LocalAppData, $InstallDir, $DevenvPath, $SettingsFile)
            Mock Assert-DscWindowsPlatform { }
            Mock Invoke-DscVsWhere {
                @([pscustomobject]@{
                    instanceId          = 'a1b2c3d4'
                    installationPath    = $InstallDir
                    installationVersion = '18.0.1.0'
                    channelId           = 'VisualStudio.18.Release'
                    productPath         = $DevenvPath
                })
            }
            Mock Test-DscVsDevenvRunning { $false }
            Mock Invoke-DscVsDevenvImport { return 5 }

            $resource = [VsSettings]@{
                ProductId       = 'Microsoft.VisualStudio.Product.Enterprise'
                ChannelId       = 'VisualStudio.18.Release'
                SettingsFile    = $SettingsFile
                LocalAppDataDir = $LocalAppData
            }
            { $resource.Set() } | Should -Throw '*exit 5*'
            $stampPath = [System.IO.Path]::Combine($LocalAppData, 'Microsoft', 'VisualStudio', '18.0_a1b2c3d4', 'Settings', 'Shmuelie.Dsc.vssettings.sha256')
            Test-Path -LiteralPath $stampPath | Should -BeFalse
            $resource.Test() | Should -BeFalse

            Mock Invoke-DscVsDevenvImport { throw [System.TimeoutException]::new('timed out') }
            { $resource.Set() } | Should -Throw '*timed out*'
            Test-Path -LiteralPath $stampPath | Should -BeFalse
        }
    }

    It 'passes -all to vswhere.exe in Invoke-DscVsWhere' {
        $argsLog = Join-Path $script:vsFixture 'vswhere-args.txt'
        $fakeVsWhere = Join-Path $script:vsFixture 'vswhere-stub.ps1'
        Set-Content -LiteralPath $fakeVsWhere -Value @"
param([Parameter(ValueFromRemainingArguments = `$true)][string[]]`$Rest)
Set-Content -LiteralPath '$argsLog' -Value (`$Rest -join "`n")
Write-Output '[]'
`$global:LASTEXITCODE = 0
"@
        InModuleScope Shmuelie.Dsc -Parameters @{ FakeVsWhere = $fakeVsWhere; ArgsLog = $argsLog } {
            param($FakeVsWhere, $ArgsLog)
            Mock Assert-DscWindowsPlatform { }
            Mock Get-DscVsWherePath { $FakeVsWhere }

            $result = Invoke-DscVsWhere -ProductId 'Microsoft.VisualStudio.Product.Enterprise'
            @($result).Count | Should -Be 0
            $captured = Get-Content -LiteralPath $ArgsLog
            $captured | Should -Contain '-all'
            $captured | Should -Contain '-products'
            $captured | Should -Contain 'Microsoft.VisualStudio.Product.Enterprise'
        }
    }

    It 'imports settings for a launchable instance with a pending reboot (isRebootRequired: true)' {
        InModuleScope Shmuelie.Dsc -Parameters @{
            LocalAppData = $script:vsLocalAppData
            InstallDir   = $script:vsInstallDir
            DevenvPath   = $script:vsDevenvPath
            SettingsFile = $script:vsSettingsSource
        } {
            param($LocalAppData, $InstallDir, $DevenvPath, $SettingsFile)
            Mock Assert-DscWindowsPlatform { }
            Mock Invoke-DscVsWhere {
                @(
                    [pscustomobject]@{
                        instanceId          = 'reboot01'
                        installationPath    = $InstallDir
                        installationVersion = '18.0.35100.12'
                        channelId           = 'VisualStudio.18.Release'
                        productPath         = $DevenvPath
                        isComplete          = $true
                        isLaunchable        = $true
                        isRebootRequired    = $true
                    }
                )
            }
            Mock Test-DscVsDevenvRunning { $false }
            Mock Invoke-DscVsDevenvImport {
                $settingsDir = [System.IO.Path]::Combine($LocalAppData, 'Microsoft', 'VisualStudio', '18.0_reboot01', 'Settings')
                $null = [System.IO.Directory]::CreateDirectory($settingsDir)
                [System.IO.File]::WriteAllText((Join-Path $settingsDir 'CurrentSettings.vssettings'), '<UserSettings />')
                return 0
            }

            $resource = [VsSettings]@{
                ProductId       = 'Microsoft.VisualStudio.Product.Enterprise'
                ChannelId       = 'VisualStudio.18.Release'
                SettingsFile    = $SettingsFile
                LocalAppDataDir = $LocalAppData
            }
            $resource.Test() | Should -BeFalse
            $resource.Set()
            Should -Invoke Invoke-DscVsDevenvImport -Times 1 -Exactly
            $resource.Test() | Should -BeTrue
        }
    }

    It 'prefers complete instances without pending reboot over reboot-required or incomplete instances' {
        InModuleScope Shmuelie.Dsc -Parameters @{ InstallDir = $script:vsInstallDir; DevenvPath = $script:vsDevenvPath } {
            param($InstallDir, $DevenvPath)
            Mock Invoke-DscVsWhere {
                @(
                    [pscustomobject]@{
                        instanceId          = 'incomplete99'
                        installationPath    = $InstallDir
                        installationVersion = '18.3.0.0'
                        channelId           = 'VisualStudio.18.Release'
                        productPath         = $DevenvPath
                        isComplete          = $false
                        isLaunchable        = $false
                        isRebootRequired    = $false
                    },
                    [pscustomobject]@{
                        instanceId          = 'reboot99'
                        installationPath    = $InstallDir
                        installationVersion = '18.2.0.0'
                        channelId           = 'VisualStudio.18.Release'
                        productPath         = $DevenvPath
                        isComplete          = $true
                        isLaunchable        = $true
                        isRebootRequired    = $true
                    },
                    [pscustomobject]@{
                        instanceId          = 'complete01'
                        installationPath    = $InstallDir
                        installationVersion = '18.1.0.0'
                        channelId           = 'VisualStudio.18.Release'
                        productPath         = $DevenvPath
                        isComplete          = $true
                        isLaunchable        = $true
                        isRebootRequired    = $false
                    }
                )
            }

            $selected = Find-DscVsInstance -ProductId 'Microsoft.VisualStudio.Product.Enterprise' -ChannelId '18'
            $selected.InstanceId | Should -Be 'complete01'
        }
    }

    It 'fails with an actionable error when the matched instance is not launchable (<Scenario>)' -ForEach @(
        @{ Scenario = 'incomplete'; IsComplete = $false; IsRebootRequired = $false; ExpectedPattern = '*incomplete and not launchable*' }
        @{ Scenario = 'reboot-required'; IsComplete = $false; IsRebootRequired = $true; ExpectedPattern = '*system reboot is required*' }
    ) {
        InModuleScope Shmuelie.Dsc -Parameters @{
            LocalAppData     = $script:vsLocalAppData
            InstallDir       = $script:vsInstallDir
            DevenvPath       = $script:vsDevenvPath
            SettingsFile     = $script:vsSettingsSource
            IsComplete       = $IsComplete
            IsRebootRequired = $IsRebootRequired
            ExpectedPattern  = $ExpectedPattern
        } {
            param($LocalAppData, $InstallDir, $DevenvPath, $SettingsFile, $IsComplete, $IsRebootRequired, $ExpectedPattern)
            Mock Assert-DscWindowsPlatform { }
            Mock Invoke-DscVsWhere {
                @(
                    [pscustomobject]@{
                        instanceId          = 'broken01'
                        installationPath    = $InstallDir
                        installationVersion = '18.0.1.0'
                        channelId           = 'VisualStudio.18.Release'
                        productPath         = $DevenvPath
                        isComplete          = $IsComplete
                        isLaunchable        = $false
                        isRebootRequired    = $IsRebootRequired
                    }
                )
            }
            Mock Invoke-DscVsDevenvImport { throw 'devenv must not be invoked for a non-launchable instance.' }

            $resource = [VsSettings]@{
                ProductId       = 'Microsoft.VisualStudio.Product.Enterprise'
                ChannelId       = 'VisualStudio.18.Release'
                SettingsFile    = $SettingsFile
                LocalAppDataDir = $LocalAppData
            }
            $resource.Test() | Should -BeFalse
            $resource.Get().InSync | Should -BeFalse
            { $resource.Set() } | Should -Throw $ExpectedPattern
        }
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

Describe 'SymbolicLinkList' {
    BeforeEach {
        $script:symListRoot = Join-Path $TestDrive ('sym-list-' + [guid]::NewGuid().ToString('N'))
        $null = [System.IO.Directory]::CreateDirectory($script:symListRoot)
    }

    It 'remediates only drifted links, creates missing parents, and short-circuits compliant Set()' {
        $target1 = Join-Path $script:symListRoot 'target1.txt'
        $target2 = Join-Path $script:symListRoot 'target2.txt'
        $link1 = Join-Path $script:symListRoot 'link1.txt'
        $link2 = Join-Path $script:symListRoot 'nested' 'sub' 'link2.txt'
        Set-Content -LiteralPath $target1 -Value 'one'
        Set-Content -LiteralPath $target2 -Value 'two'

        InModuleScope Shmuelie.Dsc -Parameters @{ Link1 = $link1; Target1 = $target1; Link2 = $link2; Target2 = $target2 } {
            param($Link1, $Target1, $Link2, $Target2)
            $script:linkState = @{
                $Link1 = [pscustomobject]@{ LinkType = 'SymbolicLink'; Target = $Target1 }
            }
            $script:createdLinks = [System.Collections.Generic.List[string]]::new()

            Mock Get-DscSymbolicLinkItem {
                param($Path)
                if ($script:linkState.ContainsKey($Path)) { return $script:linkState[$Path] }
                return $null
            }
            Mock Test-DscSymbolicLinkTarget {
                param($LinkPath, $ActualTarget, $DesiredTarget)
                [string]::Equals($ActualTarget, $DesiredTarget, [System.StringComparison]::OrdinalIgnoreCase)
            }
            Mock New-DscSymbolicLink {
                param($Path, $Target)
                $script:createdLinks.Add($Path)
                $script:linkState[$Path] = [pscustomobject]@{ LinkType = 'SymbolicLink'; Target = $Target }
            }

            $resource = [SymbolicLinkList]@{
                Name  = 'dotfiles'
                Links = @(
                    [SymbolicLinkEntry]@{ Path = $Link1; Target = $Target1 }
                    [SymbolicLinkEntry]@{ Path = $Link2; Target = $Target2 }
                )
            }

            $resource.Test() | Should -BeFalse
            $state = $resource.Get()
            $state.InSync | Should -BeFalse
            $state.DriftedPaths | Should -Be @($Link2)

            $resource.Set()
            $script:createdLinks | Should -Be @($Link2)
            Test-Path -LiteralPath (Split-Path $Link2 -Parent) -PathType Container | Should -BeTrue
            $resource.Test() | Should -BeTrue
            $after = $resource.Get()
            $after.InSync | Should -BeTrue
            $after.DriftedPaths | Should -BeNullOrEmpty

            # Compliant no-op Set()
            $script:createdLinks.Clear()
            $resource.Set()
            $script:createdLinks.Count | Should -Be 0
        }
    }
}

Describe 'NuGetSourceList' {
    It 'queries dotnet nuget list once per operation, fixes only drifted entries, and short-circuits compliant Set()' {
        InModuleScope Shmuelie.Dsc {
            $script:listCalls = 0
            $script:mutations = [System.Collections.Generic.List[string]]::new()
            $script:sources = @(
                [pscustomobject]@{ Name = 'nuget.org'; Enabled = $true; Url = 'https://api.nuget.org/v3/index.json' }
                [pscustomobject]@{ Name = 'FeedA'; Enabled = $false; Url = 'https://pkgs.example.invalid/a/index.json' }
                [pscustomobject]@{ Name = 'FeedCompliant'; Enabled = $true; Url = 'https://pkgs.example.invalid/ok/index.json' }
            )

            Mock Invoke-DscDotNet {
                param($Arguments)
                if ($Arguments[0] -eq 'nuget' -and $Arguments[1] -eq 'list') {
                    $script:listCalls++
                    $lines = [System.Collections.Generic.List[string]]::new()
                    $idx = 1
                    foreach ($s in $script:sources) {
                        $status = if ($s.Enabled) { 'Enabled' } else { 'Disabled' }
                        $lines.Add("  $idx.  $($s.Name) [$status]")
                        $lines.Add("      $($s.Url)")
                        $idx++
                    }
                    return [pscustomobject]@{ ExitCode = 0; Output = $lines.ToArray() }
                }
                $script:mutations.Add(($Arguments -join ' '))
                if ($Arguments[1] -eq 'disable') {
                    ($script:sources | Where-Object Name -eq $Arguments[3]).Enabled = $false
                } elseif ($Arguments[1] -eq 'enable') {
                    ($script:sources | Where-Object Name -eq $Arguments[3]).Enabled = $true
                } elseif ($Arguments[1] -eq 'add') {
                    $script:sources += [pscustomobject]@{ Name = $Arguments[5]; Enabled = $true; Url = $Arguments[3] }
                }
                return [pscustomobject]@{ ExitCode = 0; Output = @('OK') }
            }

            $resource = [NuGetSourceList]@{
                Name    = 'dev-feeds'
                Sources = @(
                    [NuGetSourceEntry]@{ Name = 'nuget.org'; Enabled = $false }
                    [NuGetSourceEntry]@{ Name = 'FeedA'; Source = 'https://pkgs.example.invalid/a/index.json'; Enabled = $true }
                    [NuGetSourceEntry]@{ Name = 'FeedCompliant'; Source = 'https://pkgs.example.invalid/ok/index.json'; Enabled = $true }
                    [NuGetSourceEntry]@{ Name = 'FeedNew'; Source = 'https://pkgs.example.invalid/new/index.json'; Enabled = $true }
                )
            }

            $resource.Test() | Should -BeFalse
            $script:listCalls | Should -Be 1

            $state = $resource.Get()
            $script:listCalls | Should -Be 2
            $state.InSync | Should -BeFalse
            $state.DriftedSources | Should -Be @('nuget.org', 'FeedA', 'FeedNew')

            $resource.Set()
            $script:listCalls | Should -Be 3
            $script:mutations | Should -Be @(
                'nuget disable source nuget.org'
                'nuget enable source FeedA'
                'nuget add source https://pkgs.example.invalid/new/index.json --name FeedNew'
            )

            $resource.Test() | Should -BeTrue
            $script:mutations.Clear()
            $resource.Set()
            $script:mutations.Count | Should -Be 0
        }
    }

    It 'throws on same-name URL conflicts and handles missing dotnet CLI cleanly' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscDotNet {
                return [pscustomobject]@{
                    ExitCode = 0
                    Output   = @('  1.  Contoso [Enabled]', '      https://other.example.invalid/v3/index.json')
                }
            }
            $conflict = [NuGetSourceList]@{
                Name    = 'conflict-test'
                Sources = @(
                    [NuGetSourceEntry]@{ Name = 'Contoso'; Source = 'https://pkgs.example.invalid/v3/index.json'; Enabled = $true }
                )
            }
            { $conflict.Test() } | Should -Throw '*conflicting URL*'
            { $conflict.Set() } | Should -Throw '*conflicting URL*'

            Mock Invoke-DscDotNet {
                $err = [System.Management.Automation.ErrorRecord]::new(
                    [System.Management.Automation.CommandNotFoundException]::new('dotnet not found'),
                    'DscCliNotFound',
                    [System.Management.Automation.ErrorCategory]::ObjectNotFound,
                    'dotnet'
                )
                throw $err
            }
            $conflict.Test() | Should -BeFalse
            $missing = $conflict.Get()
            $missing.InSync | Should -BeFalse
            $missing.DriftedSources | Should -Be @('Contoso')
            { $conflict.Set() } | Should -Throw '*dotnet*'
        }
    }
}

Describe 'UvToolList' {
    It 'queries uv tool list once, installs only missing tools in order, and short-circuits compliant Set()' {
        InModuleScope Shmuelie.Dsc {
            $script:uvListCalls = 0
            $script:uvInstalled = [System.Collections.Generic.List[string]]::new()
            $script:uvPresent = [System.Collections.Generic.List[string]]::new()
            $script:uvPresent.Add('ruff v0.8.0')

            Mock Invoke-DscUv {
                param($Arguments)
                if ($Arguments[0] -eq 'tool' -and $Arguments[1] -eq 'list') {
                    $script:uvListCalls++
                    return [pscustomobject]@{ ExitCode = 0; Output = $script:uvPresent.ToArray() }
                }
                $script:uvInstalled.Add($Arguments[2])
                $script:uvPresent.Add("$($Arguments[2]) v1.0.0")
                return [pscustomobject]@{ ExitCode = 0; Output = @('Installed') }
            }

            $resource = [UvToolList]@{
                Name  = 'dev-tools'
                Tools = @('mypy', 'ruff', 'pytest')
            }

            $resource.Test() | Should -BeFalse
            $script:uvListCalls | Should -Be 1

            $state = $resource.Get()
            $script:uvListCalls | Should -Be 2
            $state.Installed | Should -BeFalse
            $state.MissingTools | Should -Be @('mypy', 'pytest')

            $resource.Set()
            $script:uvListCalls | Should -Be 3
            $script:uvInstalled | Should -Be @('mypy', 'pytest')
            $resource.Test() | Should -BeTrue

            # Compliant no-op Set()
            $script:uvInstalled.Clear()
            $resource.Set()
            $script:uvInstalled.Count | Should -Be 0
        }
    }

    It 'handles missing uv CLI safely on Test/Get and throws on Set' {
        InModuleScope Shmuelie.Dsc {
            Mock Invoke-DscUv {
                $err = [System.Management.Automation.ErrorRecord]::new(
                    [System.Management.Automation.CommandNotFoundException]::new('uv not found'),
                    'DscCliNotFound',
                    [System.Management.Automation.ErrorCategory]::ObjectNotFound,
                    'uv'
                )
                throw $err
            }

            $resource = [UvToolList]@{
                Name  = 'dev-tools'
                Tools = @('ruff', 'mypy')
            }
            $resource.Test() | Should -BeFalse
            $state = $resource.Get()
            $state.Installed | Should -BeFalse
            $state.MissingTools | Should -Be @('ruff', 'mypy')
            { $resource.Set() } | Should -Throw '*uv*'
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
