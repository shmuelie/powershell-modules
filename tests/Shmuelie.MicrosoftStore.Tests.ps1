#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    $manifestPath = Join-Path $repoRoot 'modules' 'Shmuelie.MicrosoftStore' 'Shmuelie.MicrosoftStore.psd1'
    Import-Module $manifestPath -Force
}

AfterAll {
    Remove-Module Shmuelie.MicrosoftStore -Force -ErrorAction SilentlyContinue
}

Describe 'Shmuelie.MicrosoftStore module contract' {
    It 'exports all 11 discovery and category functions and zero aliases' {
        $mod = Get-Module Shmuelie.MicrosoftStore
        $mod | Should -Not -BeNullOrEmpty
        $mod.ExportedAliases.Keys | Should -BeNullOrEmpty
        $mod.ExportedFunctions.Count | Should -Be 11
        $mod.ExportedFunctions.Keys | Should -Contain 'Search-MicrosoftStore'
        $mod.ExportedFunctions.Keys | Should -Contain 'Get-MicrosoftStoreProduct'
        $mod.ExportedFunctions.Keys | Should -Contain 'Get-MicrosoftStoreAppCategory'
        $mod.ExportedFunctions.Keys | Should -Contain 'Get-MicrosoftStoreGameCategory'
    }

    It 'imports cleanly without invoking store.exe when PATH is empty' {
        $pwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $manifest = Join-Path (Split-Path (Split-Path $PSCommandPath -Parent) -Parent) 'modules' 'Shmuelie.MicrosoftStore' 'Shmuelie.MicrosoftStore.psd1'
        $escaped = $manifest.Replace("'", "''")
        $out = & $pwsh -NoProfile -NonInteractive -Command "`$env:PATH = ''; Import-Module '$escaped' -Force; (Get-Module Shmuelie.MicrosoftStore).ExportedFunctions.Count" 2>&1
        $LASTEXITCODE | Should -Be 0
        [int](($out | Select-Object -Last 1).ToString().Trim()) | Should -Be 11
    }
}

Describe 'Platform and CLI resolution fail-closed behavior' {
    It 'fails closed with PlatformNotSupportedException on non-Windows hosts' {
        Mock -ModuleName Shmuelie.MicrosoftStore Test-MicrosoftStoreWindowsPlatform { $false }
        { Search-MicrosoftStore 'Teams' } | Should -Throw -ExpectedMessage '*requires Windows*'
    }

    It 'fails closed when store.exe is not found on PATH' {
        Mock -ModuleName Shmuelie.MicrosoftStore Test-MicrosoftStoreWindowsPlatform { $true }
        Mock -ModuleName Shmuelie.MicrosoftStore Get-Command { $null }
        { Get-MicrosoftStoreAppCategory } | Should -Throw -ExpectedMessage '*store.exe) was not found*'
    }

    It 'rejects batch/command shims instead of native .exe' {
        Mock -ModuleName Shmuelie.MicrosoftStore Test-MicrosoftStoreWindowsPlatform { $true }
        Mock -ModuleName Shmuelie.MicrosoftStore Get-Command {
            [PSCustomObject]@{ Source = 'C:\fake\store.cmd' }
        }
        { Get-MicrosoftStoreGameCategory } | Should -Throw -ExpectedMessage '*native .exe*'
    }

    It 'appends --format jsonl when invoking store.exe' {
        $script:procArgs = $null
        Mock -ModuleName Shmuelie.MicrosoftStore Resolve-MicrosoftStoreCli { 'C:\fake\store.exe' }
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess {
            $script:procArgs = $Arguments
            [PSCustomObject]@{
                ExitCode = 0
                StdErr   = ''
                StdOut   = '{"schemaVersion":1,"command":"app-categories","type":"item","data":{"id":"Business","subcategories":["CRM"]}}'
            }
        }

        $cats = @(Get-MicrosoftStoreAppCategory)
        $cats | Should -HaveCount 1
        $script:procArgs | Should -Be @('app-categories', '--format', 'jsonl')
    }
}

Describe 'Input validation and JSONL error handling' {
    BeforeEach {
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            throw 'Invoke-MicrosoftStoreCli must not be called for invalid arguments.'
        }
    }

    It 'rejects invalid market codes (<Market>)' -ForEach @(
        @{ Market = 'USA' }
        @{ Market = '12' }
        @{ Market = '-US' }
    ) {
        { Search-MicrosoftStore 'Teams' -Market $Market } | Should -Throw '*Invalid market code*'
    }

    It 'rejects invalid language codes (<Language>)' -ForEach @(
        @{ Language = 'e' }
        @{ Language = 'en_US' }
        @{ Language = '-en-US' }
    ) {
        { Search-MicrosoftStore 'Teams' -Language $Language } | Should -Throw '*Invalid language code*'
    }

    It 'rejects leading dash and control characters on query/product arguments' {
        { Search-MicrosoftStore '--inject' } | Should -Throw '*cannot start with*'
        { Get-MicrosoftStoreProduct "9NCBCSZSJRSB`n--bad" } | Should -Throw '*control characters*'
    }

    It 'rejects invalid file extensions and protocol schemes' {
        { Find-MicrosoftStoreExtensionApp '...' } | Should -Throw '*Invalid file extension*'
        { Find-MicrosoftStoreExtensionApp 'pdf bad' } | Should -Throw '*Invalid file extension*'
        { Find-MicrosoftStoreProtocolApp '123bad' } | Should -Throw '*Invalid protocol scheme*'
        { Find-MicrosoftStoreProtocolApp 'http://bad' } | Should -Throw '*Invalid protocol scheme*'
    }

    It 'throws on JSONL error envelopes and non-JSONL output' {
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            [PSCustomObject]@{
                ExitCode = 0; StdErr = ''
                StdOut   = '{"schemaVersion":1,"command":"show","type":"error","data":{"message":"Product not found"}}'
            }
        }
        { Get-MicrosoftStoreProduct '9ZZZZZZZZZZZ' } | Should -Throw '*Product not found*'

        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = 'not valid jsonl' }
        }
        { Get-MicrosoftStoreProduct '9NCBCSZSJRSB' } | Should -Throw '*Unexpected non-JSONL output*'
    }

    It 'returns empty output when store.exe emits no item records' {
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            [PSCustomObject]@{
                ExitCode = 0; StdErr = ''
                StdOut   = @'
{"schemaVersion":1,"command":"search","type":"metadata","data":{"title":"No results"}}
{"schemaVersion":1,"command":"search","type":"completed","data":{"status":"succeeded","count":0,"partial":false}}
'@
            }
        }
        @(Search-MicrosoftStore 'NoSuchProductXYZ') | Should -HaveCount 0
    }
}

Describe 'Discovery and category cmdlets' {
    BeforeEach {
        $script:lastArgs = $null
        $script:sampleItemLine = '{"schemaVersion":1,"command":"search","type":"item","data":{"productId":"9NCBCSZSJRSB","name":"Spotify","publisherName":"Spotify AB","categories":["Music"],"logo":"https://example.invalid/logo.png","displayPrice":"Free","price":0,"includedWithGamepass":false,"productFamilyName":"Apps","packageFamilyNames":["SpotifyAB.SpotifyMusic_zpdnekdrzrea0"]}}'
    }

    It 'builds arguments and parses typed Product objects for Search-MicrosoftStore' {
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            $script:lastArgs = $Arguments
            [PSCustomObject]@{
                ExitCode = 0; StdErr = ''
                StdOut   = "{""schemaVersion"":1,""command"":""search"",""type"":""metadata"",""data"":{""title"":""Search""}}`n$script:sampleItemLine"
            }
        }

        $items = @(Search-MicrosoftStore -Query 'Spotify' -Type apps -Market US -Language en-US)
        $items | Should -HaveCount 1
        $items[0].PSObject.TypeNames[0] | Should -BeExactly 'Shmuelie.MicrosoftStore.Product'
        $items[0].ProductId | Should -BeExactly '9NCBCSZSJRSB'
        $items[0].Categories | Should -Be @('Music')
        $script:lastArgs | Should -Be @('search', 'Spotify', '--type', 'apps', '--market', 'US', '--language', 'en-US')
    }

    It 'parses Get-MicrosoftStoreProduct detail and rating summary and accepts pipeline input' {
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            $script:lastArgs = $Arguments
            [PSCustomObject]@{
                ExitCode = 0; StdErr = ''
                StdOut   = '{"schemaVersion":1,"command":"show","type":"result","data":{"productDetails":{"productId":"9NCBCSZSJRSB","name":"Spotify","publisherName":"Spotify AB","publisherId":"10113470","developerName":"","description":"Music app","categories":["Music"],"displayPrice":"Free","price":0,"includedWithGamepass":false,"hasTrial":true,"installerType":"WindowsUpdate","installerKey":"9NCBCSZSJRSB","productFamilyName":"Apps","packageFamilyNames":["SpotifyAB.SpotifyMusic_zpdnekdrzrea0"],"ratingLabel":"TEEN","ratingAge":13,"logo":"","screenshots":["https://example.invalid/s1.png"],"notes":""},"ratingSummary":{"averageRating":4.2,"reviewCount":268}}}'
            }
        }

        $detail = [PSCustomObject]@{ ProductId = '9NCBCSZSJRSB' } | Get-MicrosoftStoreProduct -Market US
        $detail.PSObject.TypeNames[0] | Should -BeExactly 'Shmuelie.MicrosoftStore.ProductDetail'
        $detail.ProductId | Should -BeExactly '9NCBCSZSJRSB'
        $detail.AverageRating | Should -Be 4.2
        $detail.ReviewCount | Should -Be 268
        $detail.HasTrial | Should -BeTrue
        $script:lastArgs | Should -Be @('show', '9NCBCSZSJRSB', '--market', 'US')
    }

    It 'builds exact arguments for Find-MicrosoftStoreSimilarProduct, Get-MicrosoftStoreAddOn, and Get-MicrosoftStorePublisherProduct' {
        $script:recorded = [System.Collections.Generic.List[string[]]]::new()
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            $script:recorded.Add($Arguments)
            [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $script:sampleItemLine }
        }

        $null = Find-MicrosoftStoreSimilarProduct -Product '9NXP44L49SHJ' -Category 'games' -Market US
        $null = Get-MicrosoftStoreAddOn -Product '9PNCL2R6G8D0' -ItemTypes durable
        $null = Get-MicrosoftStorePublisherProduct -Publisher 'Microsoft Corporation' -Language en-US

        $script:recorded[0] | Should -Be @('similar', '9NXP44L49SHJ', '--category', 'games', '--market', 'US')
        $script:recorded[1] | Should -Be @('addons', '9PNCL2R6G8D0', '--item-types', 'durable')
        $script:recorded[2] | Should -Be @('publisher', 'Microsoft Corporation', '--language', 'en-US')
    }

    It 'builds exact arguments for Get-MicrosoftStoreApp and Get-MicrosoftStoreGame' {
        $script:recorded = [System.Collections.Generic.List[string[]]]::new()
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            $script:recorded.Add($Arguments)
            [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $script:sampleItemLine }
        }

        $null = Get-MicrosoftStoreApp -ListingType 'top-paid' -Category 'Developer tools' -Subcategory 'Utilities' -Page 2 -OnlySale -Market US
        $null = Get-MicrosoftStoreGame -ListingType 'top-free' -Category 'Action' -Page 1 -OnlySale -OnlyGamePass -NumberOfPlayers 'online-coop'

        $script:recorded[0] | Should -Be @('browse-apps', 'top-paid', '--category', 'Developer tools', '--subcategory', 'Utilities', '--page', '2', '--only-sale', 'true', '--market', 'US')
        $script:recorded[1] | Should -Be @('browse-games', 'top-free', '--category', 'Action', '--page', '1', '--only-sale', 'true', '--only-game-pass', 'true', '--number-of-players', 'online-coop')
    }

    It 'normalizes leading dot on extension and trailing colon on protocol' {
        $script:recorded = [System.Collections.Generic.List[string[]]]::new()
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            $script:recorded.Add($Arguments)
            [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $script:sampleItemLine }
        }

        $null = Find-MicrosoftStoreExtensionApp -Extension '.pdf' -Market US
        $null = Find-MicrosoftStoreProtocolApp -Protocol 'ms-settings:' -Language en-US

        $script:recorded[0] | Should -Be @('extension', 'pdf', '--market', 'US')
        $script:recorded[1] | Should -Be @('protocol', 'ms-settings', '--language', 'en-US')
    }

    It 'parses app-categories and game-categories into typed Category objects' {
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            if ($Arguments[0] -eq 'app-categories') {
                return [PSCustomObject]@{
                    ExitCode = 0; StdErr = ''
                    StdOut   = '{"schemaVersion":1,"command":"app-categories","type":"item","data":{"id":"Developer tools","subcategories":["Utilities","Networking"]}}'
                }
            }
            return [PSCustomObject]@{
                ExitCode = 0; StdErr = ''
                StdOut   = '{"schemaVersion":1,"command":"game-categories","type":"item","data":{"id":"Action & adventure","subcategories":[]}}'
            }
        }

        $appCats = @(Get-MicrosoftStoreAppCategory)
        $appCats | Should -HaveCount 1
        $appCats[0].Kind | Should -BeExactly 'App'
        $appCats[0].Id | Should -BeExactly 'Developer tools'
        $appCats[0].Subcategories | Should -Be @('Utilities', 'Networking')

        $gameCats = @(Get-MicrosoftStoreGameCategory)
        $gameCats | Should -HaveCount 1
        $gameCats[0].Kind | Should -BeExactly 'Game'
        $gameCats[0].Id | Should -BeExactly 'Action & adventure'
        $gameCats[0].Subcategories | Should -HaveCount 0
    }
}
