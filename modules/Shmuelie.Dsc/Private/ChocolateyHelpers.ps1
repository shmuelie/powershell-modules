function Invoke-DscChocolateyInstaller {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$InstallDir
        )

        Assert-DscWindowsPlatform -ResourceName 'ChocoInstaller'
        $previousTls = [System.Net.ServicePointManager]::SecurityProtocol
        $scriptPath = Join-Path ([System.IO.Path]::GetTempPath()) "choco-install-$([guid]::NewGuid().ToString('N')).ps1"
        try {
            [System.Net.ServicePointManager]::SecurityProtocol = $previousTls -bor [System.Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri 'https://community.chocolatey.org/install.ps1' -OutFile $scriptPath -UseBasicParsing -ErrorAction Stop
            if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf -ErrorAction Stop) -or (Get-Item -LiteralPath $scriptPath -ErrorAction Stop).Length -eq 0) {
                throw 'Downloaded Chocolatey installer script is empty.'
            }
            & $scriptPath
        } finally {
            [System.Net.ServicePointManager]::SecurityProtocol = $previousTls
            if (Test-Path -LiteralPath $scriptPath -ErrorAction SilentlyContinue) {
                Remove-Item -LiteralPath $scriptPath -Force -ErrorAction SilentlyContinue
            }
        }
}
