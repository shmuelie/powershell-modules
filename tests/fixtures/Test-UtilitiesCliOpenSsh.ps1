param(
    [Parameter(Mandatory)][string]$AssemblyPath,
    [Parameter(Mandatory)][string]$ModuleManifestPath
)

$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
if ('UtilitiesCliPredictor.UtilitiesCliCommandPredictor' -as [type]) {
    throw 'Run this fixture in a fresh no-profile process without UtilitiesCliPredictor loaded.'
}

function Assert-Fixture {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw $Message
    }
}

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("openssh-fixture-" + [guid]::NewGuid().ToString('N'))
$fakeHome = Join-Path $tempRoot 'home'
$sshDir = Join-Path $fakeHome '.ssh'
$includeDir = Join-Path $sshDir 'config.d'
$workDir = Join-Path $tempRoot 'work'

$savedUserProfile = [Environment]::GetEnvironmentVariable('USERPROFILE')
$savedHome = [Environment]::GetEnvironmentVariable('HOME')
$savedProgramData = [Environment]::GetEnvironmentVariable('ProgramData')
$originalLocation = Get-Location

try {
    New-Item -ItemType Directory -Path $includeDir, $workDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $workDir 'local-report.txt') -Value 'data'
    Set-Content -LiteralPath (Join-Path $workDir 'batch commands.sftp') -Value 'ls'

    # User SSH config with Include, wildcards, negations, quotes, apostrophe, and cycle back to config
    Set-Content -LiteralPath (Join-Path $sshDir 'config') -Value @(
        '# Main SSH config'
        'Include config.d/*.conf'
        'Host prod-web bastion *.internal !denied-host'
        '    User deploy'
        'Host "space host" team''s-box'
        '    Port 2222'
    )
    Set-Content -LiteralPath (Join-Path $includeDir 'extra.conf') -Value @(
        'Include ../config'
        'Host=staging-api db-primary'
    )

    # known_hosts with plain, comma-separated, bracketed port, @cert-authority, and hashed entry
    Set-Content -LiteralPath (Join-Path $sshDir 'known_hosts') -Value @(
        '# known hosts'
        'known-alpha,10.0.0.5 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest'
        '[known-port]:2222 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest'
        '@cert-authority *.corp.example,ca-host ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest'
        '|1|abcdef123456=|hashedvalue= ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest'
    )

    # Key candidates (filename-only discovery) and excluded files
    Set-Content -LiteralPath (Join-Path $sshDir 'id_ed25519') -Value 'NEVER_READ_PRIVATE_KEY'
    Set-Content -LiteralPath (Join-Path $sshDir 'id_ed25519.pub') -Value 'ssh-ed25519 AAAATest'
    Set-Content -LiteralPath (Join-Path $sshDir 'work key') -Value 'NEVER_READ_PRIVATE_KEY'
    Set-Content -LiteralPath (Join-Path $sshDir "team's_key") -Value 'NEVER_READ_PRIVATE_KEY'
    Set-Content -LiteralPath (Join-Path $sshDir 'authorized_keys') -Value 'ssh-ed25519 AAAATest'
    Set-Content -LiteralPath (Join-Path $sshDir 'config.bak') -Value 'backup'

    # Redirect home & ProgramData so discovery is 100% isolated from the machine
    [Environment]::SetEnvironmentVariable('USERPROFILE', $fakeHome)
    [Environment]::SetEnvironmentVariable('HOME', $fakeHome)
    [Environment]::SetEnvironmentVariable('ProgramData', (Join-Path $tempRoot 'programdata'))

    # Stage module copy with compiled UtilitiesCliPredictor.dll in bin\
    $stagedModuleDir = Join-Path $tempRoot 'Shmuelie.Utilities'
    Copy-Item -LiteralPath (Split-Path $ModuleManifestPath -Parent) -Destination $stagedModuleDir -Recurse -Force
    $binDir = Join-Path $stagedModuleDir 'bin'
    New-Item -ItemType Directory -Path $binDir -Force | Out-Null
    Copy-Item -LiteralPath $AssemblyPath -Destination (Join-Path $binDir 'UtilitiesCliPredictor.dll') -Force

    Import-Module (Join-Path $stagedModuleDir 'Shmuelie.Utilities.psd1') -Force

    $predictor = [UtilitiesCliPredictor.UtilitiesCliCommandPredictor]::new()
    $client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
        'OpenSshFixture', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

    function Get-FixtureSuggestions {
        param([string]$InputText)
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($InputText, [ref]$tokens, [ref]$errors)
        $context = [System.Management.Automation.Subsystem.Prediction.PredictionContext]::new($ast, $tokens)
        $package = $predictor.GetSuggestion($client, $context, [Threading.CancellationToken]::None)
        @(
            $package.SuggestionEntries |
                Where-Object { $null -ne $_ -and -not [string]::IsNullOrWhiteSpace($_.SuggestionText) } |
                ForEach-Object { $_.SuggestionText }
        )
    }

    function Wait-FixtureSuggestions {
        param([string]$InputText, [string]$Expected, [int]$TimeoutMs = 5000)
        $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
        do {
            $items = @(Get-FixtureSuggestions -InputText $InputText)
            if ($items -contains $Expected) {
                return $items
            }
            Start-Sleep -Milliseconds 40
        } while ([DateTime]::UtcNow -lt $deadline)
        return @(Get-FixtureSuggestions -InputText $InputText)
    }

    function Get-TabMatches {
        param([string]$Line)
        @((TabExpansion2 -InputScript $Line -CursorColumn $Line.Length).CompletionMatches |
            ForEach-Object { $_.CompletionText })
    }

    Set-Location -LiteralPath $workDir
    $passed = 0

    # 1. ssh host discovery (config, Include with cycle guard, known_hosts, wildcards/hashed excluded)
    $sshAll = @(Wait-FixtureSuggestions -InputText 'ssh ' -Expected 'ssh prod-web')
    Assert-Fixture ($sshAll -contains 'ssh prod-web') 'Expected ssh config host prod-web.'
    Assert-Fixture ($sshAll -contains 'ssh staging-api') 'Expected Included host staging-api.'
    Assert-Fixture ($sshAll -contains 'ssh known-alpha') 'Expected known_hosts entry known-alpha.'
    Assert-Fixture ($sshAll -contains 'ssh known-port') 'Expected bracketed known_hosts entry known-port.'
    Assert-Fixture ($sshAll -contains 'ssh ca-host') 'Expected @cert-authority host ca-host.'
    Assert-Fixture ($sshAll -contains "ssh 'space host'") 'Expected quoted host with spaces.'
    Assert-Fixture ($sshAll -contains "ssh 'team''s-box'") 'Expected quoted host with apostrophe.'
    Assert-Fixture (@($sshAll | Where-Object { $_ -like '*internal*' -or $_ -like '*denied-host*' -or $_ -like '*|1|*' }).Count -eq 0) 'Wildcard, negated, and hashed hosts must be excluded.'
    $passed++

    # 2. ssh fuzzy substring, user@host, .exe alias, jump host chaining, -o options, -i keys, remote command fail-closed
    $sshUser = @(Get-FixtureSuggestions -InputText 'ssh.exe alice@stag')
    Assert-Fixture ($sshUser -contains 'ssh.exe alice@staging-api') "Expected user@host fuzzy match, got: $($sshUser -join ', ')"
    $sshJump = @(Get-FixtureSuggestions -InputText 'ssh -J bastion,prod')
    Assert-Fixture ($sshJump -contains "ssh -J 'bastion,prod-web'") "Expected safely quoted jump chain match, got: $($sshJump -join ', ')"
    $sshJumpQuoted = @(Get-FixtureSuggestions -InputText "ssh -J 'bastion,prod")
    Assert-Fixture ($sshJumpQuoted -contains "ssh -J 'bastion,prod-web'") "Expected quoted jump chain match, got: $($sshJumpQuoted -join ', ')"
    $sshOpt = @(Get-FixtureSuggestions -InputText 'ssh -o StrictHostKeyChecking=acc')
    Assert-Fixture ($sshOpt -contains 'ssh -o StrictHostKeyChecking=accept-new') "Expected -o value match, got: $($sshOpt -join ', ')"
    $sshKey = @(Get-FixtureSuggestions -InputText 'ssh -i ')
    Assert-Fixture ($sshKey -contains 'ssh -i ~/.ssh/id_ed25519') "Expected id_ed25519 key, got: $($sshKey -join ', ')"
    Assert-Fixture ($sshKey -contains "ssh -i '~/.ssh/work key'") 'Expected quoted key with space.'
    Assert-Fixture ($sshKey -contains "ssh -i '~/.ssh/team''s_key'") 'Expected quoted key with apostrophe.'
    Assert-Fixture (@($sshKey | Where-Object { $_ -like '*.pub*' -or $_ -like '*authorized_keys*' -or $_ -like '*config.bak*' }).Count -eq 0) 'Excluded non-key files leaked into -i suggestions.'
    $sshRemoteCmd = @(Get-FixtureSuggestions -InputText 'ssh prod-web up')
    Assert-Fixture ($sshRemoteCmd.Count -eq 0) 'Must fail closed after host positional slot.'
    $passed++

    # 3. scp remote host:, user@host:, Windows drive disambiguation, remote path fail-closed
    $scpHost = @(Get-FixtureSuggestions -InputText 'scp -r local-report.txt prod')
    Assert-Fixture ($scpHost -contains 'scp -r local-report.txt prod-web:') "Expected scp host:, got: $($scpHost -join ', ')"
    $scpUser = @(Get-FixtureSuggestions -InputText 'scp.exe bob@db')
    Assert-Fixture ($scpUser -contains 'scp.exe bob@db-primary:') "Expected scp user@host:, got: $($scpUser -join ', ')"
    $scpDrive = @(Get-FixtureSuggestions -InputText 'scp C:\temp\file.txt')
    Assert-Fixture ($scpDrive.Count -eq 0) 'Windows drive path must not produce SSH host predictions.'
    $scpDriveOnly = @(Get-FixtureSuggestions -InputText 'scp C:')
    Assert-Fixture ($scpDriveOnly.Count -eq 0) 'Bare Windows drive prefix C: must not be treated as SSH host.'
    $scpRemotePath = @(Get-FixtureSuggestions -InputText 'scp prod-web:/etc/ho')
    Assert-Fixture ($scpRemotePath.Count -eq 0) 'Remote path after host: must fail closed without probing.'
    $passed++

    # 4. sftp host, user@host, sftp:// scheme, and -b local batch file tab completion
    $sftpScheme = @(Get-FixtureSuggestions -InputText 'sftp sftp://alice@stag')
    Assert-Fixture ($sftpScheme -contains 'sftp sftp://alice@staging-api') "Expected sftp:// completion, got: $($sftpScheme -join ', ')"
    $sftpBatchTab = @(Get-TabMatches -Line 'sftp -b batch')
    Assert-Fixture ($sftpBatchTab -contains "'batch commands.sftp'") "Expected quoted batch file tab completion, got: $($sftpBatchTab -join ', ')"
    $passed++

    # 5. ssh-add key discovery & flags
    $sshAddKeys = @(Get-FixtureSuggestions -InputText 'ssh-add ')
    Assert-Fixture ($sshAddKeys -contains 'ssh-add ~/.ssh/id_ed25519') "Expected ssh-add key suggestion, got: $($sshAddKeys -join ', ')"
    $sshAddFlags = @(Get-TabMatches -Line 'ssh-add -')
    Assert-Fixture ($sshAddFlags -contains '-l' -and $sshAddFlags -contains '-D') 'Expected ssh-add flags in tab completion.'
    $passed++

    # 6. ssh-keygen options & strict passphrase fail-closed
    $kgType = @(Get-FixtureSuggestions -InputText 'ssh-keygen -t ed')
    Assert-Fixture ($kgType -contains 'ssh-keygen -t ed25519' -and $kgType -contains 'ssh-keygen -t ed25519-sk') "Expected key types, got: $($kgType -join ', ')"
    $kgFormat = @(Get-TabMatches -Line 'ssh-keygen -m ')
    Assert-Fixture ($kgFormat -contains 'RFC4716' -and $kgFormat -contains 'PKCS8' -and $kgFormat -contains 'PEM') 'Expected key formats for -m.'
    $kgHash = @(Get-TabMatches -Line 'ssh-keygen -E ')
    Assert-Fixture ($kgHash -contains 'sha256' -and $kgHash -contains 'md5') 'Expected hash algorithms for -E.'
    $kgSig = @(Get-TabMatches -Line 'ssh-keygen -Y ver')
    Assert-Fixture ($kgSig -contains 'verify') 'Expected sshsig op verify for -Y.'
    $kgKnown = @(Get-TabMatches -Line 'ssh-keygen -R known')
    Assert-Fixture ($kgKnown -contains 'known-alpha' -and $kgKnown -contains 'known-port') "Expected known_hosts for -R, got: $($kgKnown -join ', ')"
    $kgPassNew = @(Get-FixtureSuggestions -InputText 'ssh-keygen -N ')
    $kgPassOld = @(Get-FixtureSuggestions -InputText 'ssh-keygen -P ')
    $kgTokens = $null; $kgErrors = $null
    $kgAst = ([System.Management.Automation.Language.Parser]::ParseInput('ssh-keygen -N ', [ref]$kgTokens, [ref]$kgErrors)).EndBlock.Statements[0].PipelineElements[0]
    $kgPassTab = @([UtilitiesCliPredictor.UtilitiesCliCommandPredictor]::CompleteNativeCommand('ssh-keygen', '', $kgAst, 14, $workDir))
    Assert-Fixture ($kgPassNew.Count -eq 0 -and $kgPassOld.Count -eq 0 -and $kgPassTab.Count -eq 0) 'ssh-keygen -N and -P must fail closed.'
    $passed++

    # 7. Native TabExpansion2 end-to-end across ssh/scp/sftp/ssh-add/ssh-keygen
    $sshTab = @(Get-TabMatches -Line 'ssh pro')
    Assert-Fixture ($sshTab -contains 'prod-web') "Expected TabExpansion2 ssh host prod-web, got: $($sshTab -join ', ')"
    $sshQuoteTab = @(Get-TabMatches -Line 'ssh space')
    Assert-Fixture ($sshQuoteTab -contains "'space host'") "Expected quoted TabExpansion2 host, got: $($sshQuoteTab -join ', ')"
    $scpTab = @(Get-TabMatches -Line 'scp stag')
    Assert-Fixture ($scpTab -contains 'staging-api:') "Expected TabExpansion2 scp remote host, got: $($scpTab -join ', ')"
    $scpLocalTab = @(Get-TabMatches -Line 'scp .\local')
    Assert-Fixture ($scpLocalTab -contains '.\local-report.txt') "Expected TabExpansion2 scp local path, got: $($scpLocalTab -join ', ')"
    $passed++

    # 8. Missing ~/.ssh directory fails closed cleanly
    [Environment]::SetEnvironmentVariable('USERPROFILE', (Join-Path $tempRoot 'missing-home'))
    [Environment]::SetEnvironmentVariable('HOME', (Join-Path $tempRoot 'missing-home'))
    [UtilitiesCliPredictor.UtilitiesCliCommandPredictor]::InvalidateCache()
    $missingTokens = $null; $missingErrors = $null
    $missingAst = ([System.Management.Automation.Language.Parser]::ParseInput('ssh ', [ref]$missingTokens, [ref]$missingErrors)).EndBlock.Statements[0].PipelineElements[0]
    $missingTab = @([UtilitiesCliPredictor.UtilitiesCliCommandPredictor]::CompleteNativeCommand('ssh', '', $missingAst, 4, $workDir))
    $missingPred = @(Get-FixtureSuggestions -InputText 'ssh ')
    Assert-Fixture ($missingTab.Count -eq 0 -and $missingPred.Count -eq 0) 'Missing ~/.ssh must fail closed with no results.'
    $passed++

    [pscustomobject]@{
        Passed = $passed
        Failed = 0
    } | ConvertTo-Json -Compress
} finally {
    Set-Location -LiteralPath $originalLocation.ProviderPath -ErrorAction SilentlyContinue
    [Environment]::SetEnvironmentVariable('USERPROFILE', $savedUserProfile)
    [Environment]::SetEnvironmentVariable('HOME', $savedHome)
    [Environment]::SetEnvironmentVariable('ProgramData', $savedProgramData)
    Remove-Module Shmuelie.Utilities -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
