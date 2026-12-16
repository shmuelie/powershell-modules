function Get-DotNetSdkPlatform {
    if ($IsWindows) { return 'Windows' }
    if ($IsLinux) { return 'Linux' }
    if ($IsMacOS) { return 'macOS' }
    throw [System.PlatformNotSupportedException]::new('SDK installation supports Windows, Linux, and macOS.')
}

function Get-DotNetSdkEnvironment {
    [CmdletBinding()]
    param([string]$Name, [System.EnvironmentVariableTarget]$Target = 'Process')
    $ErrorActionPreference = 'Stop'
    [System.Environment]::GetEnvironmentVariable($Name, $Target)
}

function Set-DotNetSdkEnvironment {
    [CmdletBinding()]
    param([string]$Name, [string]$Value, [System.EnvironmentVariableTarget]$Target)
    $ErrorActionPreference = 'Stop'
    [System.Environment]::SetEnvironmentVariable($Name, $Value, $Target)
}

function New-DotNetSdkProcess {
    [Diagnostics.Process]::new()
}

function Invoke-DotNetSdkProcess {
    [CmdletBinding()]
    param(
        [string]$FilePath,
        [string[]]$Arguments,
        [hashtable]$Environment,
        [int]$TimeoutSeconds = 1800
    )
    if ([IO.Path]::GetExtension($FilePath) -in '.cmd', '.bat') {
        throw 'SDK operations require native executables, not batch shims.'
    }
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $FilePath
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.WorkingDirectory = $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.ProviderPath
    foreach ($argument in $Arguments) { $start.ArgumentList.Add($argument) }
    if ($Environment) {
        foreach ($key in $Environment.Keys) { $start.Environment[$key] = $Environment[$key] }
    }
    $process = New-DotNetSdkProcess
    $started = $false
    try {
        $process.StartInfo = $start
        $started = $process.Start()
        $process.StandardInput.Close()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            throw [TimeoutException]::new("SDK process '$FilePath' timed out after $TimeoutSeconds seconds.")
        }
        $output = $stdout.GetAwaiter().GetResult()
        $errorOutput = $stderr.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 0) {
            throw "SDK process '$FilePath' failed (exit $($process.ExitCode)): $errorOutput`n$output"
        }
        $output
    } finally {
        try {
            if ($started -and -not $process.HasExited) {
                $process.Kill($true)
                $process.WaitForExit()
            }
        } finally {
            $process.Dispose()
        }
    }
}

function Get-DotNetSdkInstallerFile {
    [CmdletBinding()]
    param(
        [ValidateSet('dotnet-install.ps1', 'dotnet-install.sh', 'dotnet-install.asc', 'dotnet-install.sig')]
        [string]$Name,
        [string]$Directory
    )
    $uri = [uri]"https://dot.net/v1/$Name"
    $destination = Join-Path $Directory $Name
    for ($redirect = 0; $redirect -le 5; $redirect++) {
        # Follow only the canonical redirect, never an arbitrary redirect target.
        if ($uri.AbsoluteUri -cnotin @(
            "https://dot.net/v1/$Name",
            "https://builds.dotnet.microsoft.com/dotnet/scripts/v1/$Name"
        )) { throw "Untrusted installer URL: $uri" }
        # PowerShell emits MaximumRedirectExceeded even for an intentional
        # zero-redirect request. Handle only that record; surface every other error.
        $requestErrors = @()
        $response = Invoke-WebRequest -Uri $uri -OutFile $destination -PassThru `
            -MaximumRedirection 0 -SkipHttpErrorCheck -ErrorAction SilentlyContinue -ErrorVariable requestErrors
        foreach ($requestError in $requestErrors) {
            if ($requestError.FullyQualifiedErrorId -notlike 'MaximumRedirectExceeded,*' -or
                [int]$response.StatusCode -notin 301, 302, 303, 307, 308) {
                $PSCmdlet.ThrowTerminatingError($requestError)
            }
        }
        if ([int]$response.StatusCode -eq 200) { return $destination }
        if ([int]$response.StatusCode -notin 301, 302, 303, 307, 308 -or -not $response.Headers.Location) {
            throw "Installer download failed: HTTP $($response.StatusCode) from $uri"
        }
        $uri = [uri]::new($uri, [string]@($response.Headers.Location)[0])
    }
    throw 'Installer download exceeded the redirect limit.'
}

function Test-DotNetSdkInstaller {
    [CmdletBinding()]
    param([string]$Installer, [string]$Platform, [string]$Directory)
    if ($Platform -eq 'Windows') {
        $signature = Get-AuthenticodeSignature -LiteralPath $Installer -ErrorAction Stop
        if ($signature.Status -eq 'NotSigned') {
            Write-Verbose 'The canonical PowerShell installer is unsigned; authenticity relies on canonical HTTPS delivery.'
        } elseif ($signature.Status -ne 'Valid') {
            throw "Installer Authenticode validation failed: $($signature.Status)"
        }
        return
    }
    $gpg = Get-Command gpg -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $key = Get-DotNetSdkInstallerFile -Name dotnet-install.asc -Directory $Directory
    $signature = Get-DotNetSdkInstallerFile -Name dotnet-install.sig -Directory $Directory
    $keyring = Join-Path $Directory 'keyring'
    $null = New-Item -ItemType Directory -Path $keyring -ErrorAction Stop
    [IO.File]::SetUnixFileMode($keyring, [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::UserExecute)
    # An isolated keyring avoids trusting unrelated keys or changing the user's GPG state.
    $options = @('--batch', '--no-options', '--homedir', $keyring, '--no-autostart')
    $null = Invoke-DotNetSdkProcess -FilePath $gpg.Source -Arguments ($options + @('--import', $key))
    $null = Invoke-DotNetSdkProcess -FilePath $gpg.Source -Arguments ($options + @('--verify', $signature, $Installer))
}

function Get-DotNetSdkHostArchitecture {
    param([string]$Path)
    $stream = [IO.File]::OpenRead($Path)
    $reader = [IO.BinaryReader]::new($stream)
    try {
        $magic = $reader.ReadUInt32()
        if (($magic -band 0xffff) -eq 0x5a4d) {
            $stream.Position = 0x3c
            $offset = $reader.ReadUInt32()
            $stream.Position = $offset
            if ($reader.ReadUInt32() -ne 0x4550) { throw 'Invalid PE header.' }
            switch ($reader.ReadUInt16()) {
                0x8664 { return 'x64' }
                0x14c { return 'x86' }
                0xaa64 { return 'arm64' }
                0x1c4 { return 'arm' }
            }
        } elseif ($magic -eq 0x464c457f) {
            $stream.Position = 5
            $endian = $reader.ReadByte()
            $stream.Position = 18
            $machine = $reader.ReadBytes(2)
            $value = if ($endian -eq 1) { $machine[0] + 256 * $machine[1] } else { 256 * $machine[0] + $machine[1] }
            switch ($value) {
                62 { return 'x64' }
                3 { return 'x86' }
                183 { return 'arm64' }
                40 { return 'arm' }
                22 { return 's390x' }
                21 { if ($endian -eq 1) { return 'ppc64le' } }
                243 { return 'riscv64' }
            }
        } elseif ($magic -eq 0xfeedfacfu) {
            switch ($reader.ReadUInt32()) {
                0x1000007 { return 'x64' }
                0x100000c { return 'arm64' }
            }
        }
        throw "Unsupported dotnet host architecture in '$Path'. Use a separate installation directory."
    } finally {
        $reader.Dispose()
    }
}

function Test-DotNetSdkInstalled {
    param([string]$InstallDir, [string]$Version)
    Test-Path -LiteralPath (Join-Path $InstallDir 'sdk' $Version 'dotnet.dll') -PathType Leaf -ErrorAction Stop
}

function Assert-DotNetSdkCompatibility {
    [CmdletBinding()]
    param([string]$HostPath, [string]$InstallDir, [string]$Version)
    $ErrorActionPreference = 'Stop'
    $directory = Join-Path $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.ProviderPath ('.dotnet-install-' + [guid]::NewGuid().ToString('N'))
    $created = $false
    try {
        $null = New-Item -ItemType Directory -Path $directory -ErrorAction Stop
        $created = $true
        $environment = @{
            DOTNET_CLI_HOME = $directory
            DOTNET_CLI_TELEMETRY_OPTOUT = '1'
            DOTNET_SKIP_FIRST_TIME_EXPERIENCE = '1'
            DOTNET_NOLOGO = '1'
            DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE = 'true'
            DOTNET_MULTILEVEL_LOOKUP = '0'
            DOTNET_CLI_UI_LANGUAGE = 'en-US'
            TEMP = $directory
            TMP = $directory
            TMPDIR = $directory
        }
        # Execute this SDK directly, without PATH or global.json SDK selection.
        $sdk = Join-Path $InstallDir 'sdk' $Version 'dotnet.dll'
        $output = Invoke-DotNetSdkProcess -FilePath $HostPath -Arguments @('exec', $sdk, '--version') -Environment $environment -TimeoutSeconds 60
        if ($output.Trim() -cne $Version) {
            throw "The selected host did not run SDK '$Version'. Use a separate InstallDir or service the existing host explicitly."
        }
    } finally {
        if ($created) { Remove-Item -LiteralPath $directory -Recurse -Force -Confirm:$false -WhatIf:$false -ErrorAction Stop }
    }
}

function Get-DotNetSdkPathUpdate {
    param([AllowNull()][string]$Path, [string]$InstallDir, [string]$Platform)
    $windows = $Platform -eq 'Windows'
    $separator = if ($windows) { ';' } else { ':' }
    $comparison = if ($windows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    $target = $InstallDir.TrimEnd([char[]]@('/', '\'))
    if ($windows) { $target = $target.Replace('/', '\') }
    foreach ($entry in ($Path -split [regex]::Escape($separator))) {
        if ([string]::IsNullOrEmpty($entry)) { continue }
        $candidate = $entry.Trim('"').TrimEnd([char[]]@('/', '\'))
        if ($windows) {
            $candidate = [Environment]::ExpandEnvironmentVariables($candidate).Replace('/', '\')
        }
        if ($candidate.Equals($target, $comparison)) { return $Path }
    }
    if ([string]::IsNullOrEmpty($Path)) { return $InstallDir }
    "$InstallDir$separator$Path"
}
