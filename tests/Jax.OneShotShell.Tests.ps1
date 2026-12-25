Describe 'One-shot shells get the jax commands without the module' {
    BeforeAll {
        $script:sourceRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
        $script:pwsh = (Get-Process -Id $PID).Path
        $script:testRoot = Join-Path ([IO.Path]::GetTempPath()) ('jax-one-shot-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:testRoot | Out-Null

        # The script sets global aliases, so the cases run in one process of their own.
        $casesPath = Join-Path $script:testRoot 'cases.ps1'
        @'
param([string] $OneShotShell, [string] $CasesJson)
$result = @{}
foreach ($case in ($CasesJson | ConvertFrom-Json)) {
    $arguments = @(if ($case) { $case -split '\|' })
    $result[$case] = [bool](& $OneShotShell -CommandLine $arguments)
}
$result | ConvertTo-Json -Compress
'@ | Set-Content -LiteralPath $casesPath
        $script:oneShotCases = @(
            '-Command|1', '-c|1', '-NoLogo|-File|s.ps1', 's.ps1', '-NonInteractive', '-ep|Bypass|-Command|1',
            '-enc|AAAA', '-File|s.ps1|-NoExit', '-Command|tool|-noe', '-wd|/x|-Command|1',
            '--Command|1', '--wd|/x|--File|s.ps1'
        )
        $script:interactiveCases = @(
            '', '-NoLogo', '-NoExit|-Command|1', '-noe|-c|1', '-NonInteractive|-NoExit|-c|1',
            '-WorkingDirectory|/c', '-wd|/f', '-Login', '-ExecutionPolicy|Bypass',
            '--NoExit|-Command|1', '--noe|-c|1', '--NoLogo'
        )
        $json = ConvertTo-Json @($script:oneShotCases + $script:interactiveCases) -Compress
        $output = & $script:pwsh -NoProfile -File $casesPath (Join-Path $script:sourceRoot 'shell/Jax.OneShotShell.ps1') $json
        $script:results = $output | ConvertFrom-Json -AsHashtable

        # A profile as Install-Jax.ps1 writes it (pinned path).
        Import-Module (Join-Path $script:sourceRoot 'Jax.psd1') -Force
        $script:profilePath = Join-Path $script:testRoot 'profile.ps1'
        Install-JaxShellIntegration -Shell powershell -PowerShellProfilePath $script:profilePath `
            -ModulePath (Join-Path $script:sourceRoot 'Jax.psd1') *> $null
        $script:probe = ". '$($script:profilePath)'; " +
            "'module=' + [bool](Get-Module Jax); 'jx=' + (Get-Command jx).ResolvedCommand.Path; " +
            "'jxs=' + (Get-Command jxs).ResolvedCommand.Path"
    }

    AfterAll {
        Get-Module Jax, Jax.Autocomplete | Remove-Module -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $script:testRoot -Recurse -Force
    }

    It 'reads the options of pwsh, not those of the command' {
        foreach ($case in $script:oneShotCases) { $script:results[$case] | Should -BeTrue -Because "'$case' is one-shot" }
        foreach ($case in $script:interactiveCases) { $script:results[$case] | Should -BeFalse -Because "'$case' is interactive" }
    }

    It 'sets the same commands as the module, without importing it' {
        $output = & $script:pwsh -NoProfile -Command $script:probe
        $output | Should -Contain 'module=False'
        $output | Should -Contain "jx=$(Join-Path $script:sourceRoot 'jax.ps1')"
        $output | Should -Contain "jxs=$(Join-Path $script:sourceRoot 'jxs.ps1')"
    }

    It 'still imports the module in a shell that stays open' {
        $output = & $script:pwsh -NoProfile -NoExit -Command "$($script:probe); exit"
        $output | Should -Contain 'module=True'
        $output | Should -Contain "jx=$(Join-Path $script:sourceRoot 'jax.ps1')"
    }

    It 'imports the module when the installed Jax has no one-shot file' {
        $oldRoot = Join-Path $script:testRoot 'old'
        New-Item -ItemType Directory -Path $oldRoot | Out-Null
        Set-Content -LiteralPath (Join-Path $oldRoot 'Jax.psm1') -Value ''
        Set-Content -LiteralPath (Join-Path $oldRoot 'Jax.psd1') -Value "@{ RootModule = 'Jax.psm1'; ModuleVersion = '0.0.1' }"
        $oldProfile = Join-Path $script:testRoot 'old-profile.ps1'
        (Get-Content -LiteralPath $script:profilePath -Raw).Replace(
            (Join-Path $script:sourceRoot 'Jax.psd1'), (Join-Path $oldRoot 'Jax.psd1')) |
            Set-Content -LiteralPath $oldProfile
        & $script:pwsh -NoProfile -Command ". '$oldProfile'; 'module=' + [bool](Get-Module Jax)" | Should -Contain 'module=True'
    }
}
