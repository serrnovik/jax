Describe 'Standalone Jax packaging' {
    BeforeAll {
        $script:sourceRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
        $script:testRoot = Join-Path ([IO.Path]::GetTempPath()) ('jax-packaging-' + [guid]::NewGuid().ToString('N'))
        $script:installRoot = Join-Path $script:testRoot 'installed'
        $script:profilePath = Join-Path $script:testRoot 'profile.ps1'
        $script:consumerRoot = Join-Path $script:testRoot 'consumer'
        New-Item -ItemType Directory -Path $script:consumerRoot -Force | Out-Null
        & git -C $script:consumerRoot init --quiet
        if ($LASTEXITCODE -ne 0) { throw 'Failed to initialize the test consumer repository.' }
    }

    AfterAll {
        Get-Module Jax, Jax.Autocomplete | Remove-Module -Force -ErrorAction SilentlyContinue
        Get-Module Jax.Core | Where-Object Path -Like "$script:installRoot*" | Remove-Module -Force -ErrorAction SilentlyContinue
        Import-Module (Join-Path $script:sourceRoot 'core/Jax.Core.psm1') -Global -Force
        if (Test-Path -LiteralPath $script:testRoot) {
            Remove-Item -LiteralPath $script:testRoot -Recurse -Force
        }
    }

    It 'installs an allowlisted runtime and updates the profile idempotently' {
        $installer = Join-Path $script:sourceRoot 'Install-Jax.ps1'
        $installOutput = & $installer -InstallRoot $script:installRoot -ProfilePath $script:profilePath `
            -Shell powershell *>&1 | Out-String
        & $installer -InstallRoot $script:installRoot -ProfilePath $script:profilePath -Shell powershell

        $LASTEXITCODE | Should -BeIn @(0, $null)
        Test-Path -LiteralPath (Join-Path $script:installRoot 'Jax.psd1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:installRoot 'INSTALLATION.json') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:installRoot 'core/Jax.Core.psm1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:installRoot 'psake/src/psake.psm1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:installRoot 'skills/jax/SKILL.md') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:installRoot 'shell/jax.zsh') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:installRoot 'shell/bin/jx') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:installRoot 'LICENSE') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:installRoot 'tests') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:installRoot 'plugins/tests') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:installRoot 'psake/tests') | Should -BeFalse

        $profileContent = Get-Content -LiteralPath $script:profilePath -Raw
        ([regex]::Matches($profileContent, '# >>> jax CLI >>>')).Count | Should -Be 1
        $installOutput | Should -Match "Import-Module '.*Jax\.psd1' -Global"
        $profileContent | Should -Match ([regex]::Escape((Join-Path $script:installRoot 'Jax.psd1')))
        $profileContent | Should -Not -Match 'Get-Module -ListAvailable Jax'
        $profileContent | Should -Match 'Remove-Module -Force'
        $profileContent | Should -Not -Match 'Register-JaxCompletion'
    }

    It 'builds an allowlisted PowerShell Gallery package' {
        $packageRoot = Join-Path $script:testRoot 'gallery-package'

        & (Join-Path $script:sourceRoot 'Build-JaxPackage.ps1') -OutputPath $packageRoot

        Test-Path -LiteralPath (Join-Path $packageRoot 'Jax.psd1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $packageRoot 'core') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $packageRoot 'shell/Jax.ShellLauncher.ps1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $packageRoot 'LICENSE') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $packageRoot 'README.md') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $packageRoot 'INSTALLATION.json') | Should -BeTrue
        $packageMetadata = Get-Content -LiteralPath (Join-Path $packageRoot 'INSTALLATION.json') -Raw |
            ConvertFrom-Json
        $packageMetadata.Version | Should -Be (Get-Content -LiteralPath (Join-Path $script:sourceRoot 'VERSION') -Raw).Trim()
        $packageMetadata.SourceCommit | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath (Join-Path $packageRoot 'tests') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $packageRoot 'docs') | Should -BeFalse
        # Shipped on purpose: `jax update` runs the downloaded package's own
        # installer. Dev-only trees (tests, docs) stay out.
        Test-Path -LiteralPath (Join-Path $packageRoot 'Install-Jax.ps1') | Should -BeTrue
        $packageMetadata.Origin | Should -Be 'Gallery'
        { Test-ModuleManifest -Path (Join-Path $packageRoot 'Jax.psd1') -ErrorAction Stop } |
            Should -Not -Throw
    }

    It 'accepts comma-separated shells through pwsh -File argument forwarding' {
        $installer = Join-Path $script:sourceRoot 'Install-Jax.ps1'
        $commaInstallRoot = Join-Path $script:testRoot 'comma-shell-install'

        & pwsh -NoLogo -NoProfile -File $installer -InstallRoot $commaInstallRoot `
            -SkipProfile -Shell powershell,zsh,bash

        $LASTEXITCODE | Should -Be 0
        Test-Path -LiteralPath (Join-Path $commaInstallRoot 'Jax.psd1') | Should -BeTrue
    }

    It 'rejects distribution manifest paths that escape the source root' {
        $maliciousRoot = Join-Path $script:testRoot 'path-escape-source'
        New-Item -ItemType Directory -Path $maliciousRoot -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:sourceRoot 'Build-JaxPackage.ps1') -Destination $maliciousRoot
        Copy-Item -LiteralPath (Join-Path $script:sourceRoot 'Install-Jax.ps1') -Destination $maliciousRoot
        Set-Content -LiteralPath (Join-Path $maliciousRoot 'VERSION') -Value '0.1.10'
        Set-Content -LiteralPath (Join-Path $maliciousRoot 'Jax.psd1') -Value "@{ ModuleVersion = '0.1.10' }"
        Set-Content -LiteralPath (Join-Path $script:testRoot 'outside.txt') -Value 'must not be packaged'
        @'
@{
    Version = '0.1.10'
    Files = @('../outside.txt')
    Directories = @()
    DirectorySets = @()
}
'@ | Set-Content -LiteralPath (Join-Path $maliciousRoot 'distribution-manifest.psd1')

        { & (Join-Path $maliciousRoot 'Build-JaxPackage.ps1') `
                -OutputPath (Join-Path $script:testRoot 'escape-package') } |
            Should -Throw '*escapes the Jax source root*'
        { & (Join-Path $maliciousRoot 'Install-Jax.ps1') `
                -InstallRoot (Join-Path $script:testRoot 'escape-install') -SkipProfile } |
            Should -Throw '*escapes the Jax source root*'
    }

    It 'refuses to package POSIX shell files with CRLF line endings' {
        $crlfRoot = Join-Path $script:testRoot 'crlf-source'
        New-Item -ItemType Directory -Path (Join-Path $crlfRoot 'shell/bin') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:sourceRoot 'Build-JaxPackage.ps1') -Destination $crlfRoot
        Set-Content -LiteralPath (Join-Path $crlfRoot 'VERSION') -Value '0.1.10'
        Set-Content -LiteralPath (Join-Path $crlfRoot 'Jax.psd1') -Value "@{ ModuleVersion = '0.1.10' }"
        [IO.File]::WriteAllText((Join-Path $crlfRoot 'shell/bin/jx'), "#!/bin/sh`r`nexec pwsh`r`n")
        # .cmd files keep CRLF and must not trip the guard.
        [IO.File]::WriteAllText((Join-Path $crlfRoot 'shell/jx.cmd'), "@echo off`r`n")
        @'
@{
    Version = '0.1.10'
    Files = @()
    Directories = @('shell')
    DirectorySets = @()
}
'@ | Set-Content -LiteralPath (Join-Path $crlfRoot 'distribution-manifest.psd1')

        { & (Join-Path $crlfRoot 'Build-JaxPackage.ps1') `
                -OutputPath (Join-Path $script:testRoot 'crlf-package') } |
            Should -Throw '*CR/CRLF line endings*shell*jx*'
        Test-Path -LiteralPath (Join-Path $script:testRoot 'crlf-package') | Should -BeFalse
    }

    It 'rejects symbolic links in packaged and installed manifest entries' -Skip:$IsWindows {
        $maliciousRoot = Join-Path $script:testRoot 'symlink-source'
        New-Item -ItemType Directory -Path $maliciousRoot -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:sourceRoot 'Build-JaxPackage.ps1') -Destination $maliciousRoot
        Copy-Item -LiteralPath (Join-Path $script:sourceRoot 'Install-Jax.ps1') -Destination $maliciousRoot
        Set-Content -LiteralPath (Join-Path $maliciousRoot 'VERSION') -Value '0.1.10'
        Set-Content -LiteralPath (Join-Path $maliciousRoot 'Jax.psd1') -Value "@{ ModuleVersion = '0.1.10' }"
        $outsidePath = Join-Path $script:testRoot 'private-value.txt'
        Set-Content -LiteralPath $outsidePath -Value 'must not be packaged'
        New-Item -ItemType SymbolicLink -Path (Join-Path $maliciousRoot 'linked.txt') -Target $outsidePath | Out-Null
        @'
@{
    Version = '0.1.10'
    Files = @('linked.txt')
    Directories = @()
    DirectorySets = @()
}
'@ | Set-Content -LiteralPath (Join-Path $maliciousRoot 'distribution-manifest.psd1')

        { & (Join-Path $maliciousRoot 'Build-JaxPackage.ps1') `
                -OutputPath (Join-Path $script:testRoot 'symlink-package') } |
            Should -Throw '*symbolic link or reparse point*'
        { & (Join-Path $maliciousRoot 'Install-Jax.ps1') `
                -InstallRoot (Join-Path $script:testRoot 'symlink-install') -SkipProfile } |
            Should -Throw '*symbolic link or reparse point*'
    }

    It 'registers idempotent PowerShell profile integration' {
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $powerShellProfile = Join-Path $script:testRoot 'profiles/profile.ps1'

        Install-JaxShellIntegration -Shell powershell -PowerShellProfilePath $powerShellProfile
        Install-JaxShellIntegration -Shell powershell -PowerShellProfilePath $powerShellProfile

        $profileContent = Get-Content -LiteralPath $powerShellProfile -Raw
        ([regex]::Matches($profileContent, '# >>> jax CLI >>>')).Count | Should -Be 1
        $profileContent | Should -Match 'Get-Module -ListAvailable Jax'
        $profileContent | Should -Match "Join-Path [`$]HOME '.jax/module/Jax\.psd1'"
        $profileContent | Should -Match 'Remove-Module -Force'
        $profileContent | Should -Match 'Import-Module [`$]jaxProfileModulePath -Global'
    }

    It 'does not claim shell integration was registered under WhatIf' {
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $powerShellProfile = Join-Path $script:testRoot 'profiles/whatif-profile.ps1'

        $output = Install-JaxShellIntegration -Shell powershell `
            -PowerShellProfilePath $powerShellProfile -WhatIf *>&1 | Out-String

        Test-Path -LiteralPath $powerShellProfile | Should -BeFalse
        $output | Should -Not -Match 'integration registered'
    }

    It 'registers idempotent zsh and bash shell integration' -Skip:($IsWindows) {
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $shellRoot = Join-Path $script:testRoot 'shell-integration'
        $zshProfile = Join-Path $script:testRoot 'profiles/.zshrc'
        $bashProfile = Join-Path $script:testRoot 'profiles/.bashrc'
        $bashLoginProfile = Join-Path $script:testRoot 'profiles/.bash_profile'

        Install-JaxShellIntegration -Shell zsh, bash -InstallRoot $shellRoot `
            -ZshProfilePath $zshProfile -BashProfilePath $bashProfile `
            -BashLoginProfilePath $bashLoginProfile
        Install-JaxShellIntegration -Shell zsh, bash -InstallRoot $shellRoot `
            -ZshProfilePath $zshProfile -BashProfilePath $bashProfile `
            -BashLoginProfilePath $bashLoginProfile

        Test-Path -LiteralPath (Join-Path $shellRoot 'Jax.ShellLauncher.ps1') | Should -BeTrue
        ([regex]::Matches((Get-Content -LiteralPath $zshProfile -Raw), '# >>> jax CLI >>>')).Count |
            Should -Be 1
        ([regex]::Matches((Get-Content -LiteralPath $bashProfile -Raw), '# >>> jax CLI >>>')).Count |
            Should -Be 1
        ([regex]::Matches((Get-Content -LiteralPath $bashLoginProfile -Raw), '# >>> jax CLI >>>')).Count |
            Should -Be 1
    }

    It 'normalizes CRLF shell sources to BOM-free LF and keeps shims executable' -Skip:($IsWindows) {
        $crlfRoot = Join-Path $script:testRoot 'crlf-integration-source'
        Copy-Item -LiteralPath $script:installRoot -Destination $crlfRoot -Recurse
        $files = @('jax.zsh', 'jax.bash', 'bin/jax', 'bin/jx', 'bin/jxs')
        foreach ($file in $files) {
            $path = Join-Path $crlfRoot "shell/$file"
            $content = [IO.File]::ReadAllText($path).Replace("`r`n", "`n").Replace("`n", "`r`n")
            [IO.File]::WriteAllText($path, $content, [Text.UTF8Encoding]::new($true))
        }

        try {
            Import-Module (Join-Path $crlfRoot 'Jax.psd1') -Force
            $shellRoot = Join-Path $script:testRoot 'lf-installed'
            Install-JaxShellIntegration -Shell zsh, bash -InstallRoot $shellRoot `
                -ZshProfilePath (Join-Path $script:testRoot 'lf.zshrc') `
                -BashProfilePath (Join-Path $script:testRoot 'lf.bashrc') `
                -BashLoginProfilePath (Join-Path $script:testRoot 'lf.bash_profile')

            foreach ($file in $files) {
                $path = Join-Path $shellRoot $file
                [IO.File]::ReadAllText($path) | Should -Not -Match "`r"
                [Convert]::ToHexString([IO.File]::ReadAllBytes($path)) | Should -Not -Match '^EFBBBF'
                if ($file -like 'bin/*') {
                    & /bin/test -x $path
                    $LASTEXITCODE | Should -Be 0 -Because "$file must be executable"
                }
            }
        } finally {
            Remove-Module Jax -Force -ErrorAction SilentlyContinue
            Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        }
    }

    It 'uses the platform default Unix shell when SHELL is unavailable' -Skip:($IsWindows) {
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $shellRoot = Join-Path $script:testRoot 'default-shell-integration'
        $powerShellProfile = Join-Path $script:testRoot 'default-shell-profiles/profile.ps1'
        $zshProfile = Join-Path $script:testRoot 'default-shell-profiles/.zshrc'
        $bashProfile = Join-Path $script:testRoot 'default-shell-profiles/.bashrc'
        $previousShell = $env:SHELL
        try {
            Remove-Item Env:SHELL -ErrorAction SilentlyContinue
            Install-JaxShellIntegration -InstallRoot $shellRoot `
                -PowerShellProfilePath $powerShellProfile `
                -ZshProfilePath $zshProfile -BashProfilePath $bashProfile
        } finally {
            if ($null -eq $previousShell) {
                Remove-Item Env:SHELL -ErrorAction SilentlyContinue
            } else {
                $env:SHELL = $previousShell
            }
        }

        Test-Path -LiteralPath $powerShellProfile | Should -BeTrue
        if ($IsMacOS) {
            Test-Path -LiteralPath $zshProfile | Should -BeTrue
        } else {
            Test-Path -LiteralPath $bashProfile | Should -BeTrue
        }
    }

    It 'pins source installs in PowerShell, zsh, and bash profiles' -Skip:($IsWindows) {
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $shellRoot = Join-Path $script:testRoot 'source-shell-integration'
        $powerShellProfile = Join-Path $script:testRoot 'source-profiles/profile.ps1'
        $zshProfile = Join-Path $script:testRoot 'source-profiles/.zshrc'
        $bashProfile = Join-Path $script:testRoot 'source-profiles/.bashrc'
        $modulePath = Join-Path $script:installRoot 'Jax.psd1'

        Install-JaxShellIntegration -Shell 'powershell,zsh,bash' -ModulePath $modulePath `
            -InstallRoot $shellRoot -PowerShellProfilePath $powerShellProfile `
            -ZshProfilePath $zshProfile -BashProfilePath $bashProfile

        (Get-Content -LiteralPath $powerShellProfile -Raw) |
            Should -Match ([regex]::Escape($modulePath))
        (Get-Content -LiteralPath $zshProfile -Raw) |
            Should -Match 'export JAX_MODULE_PATH='
        (Get-Content -LiteralPath $bashProfile -Raw) |
            Should -Match 'export JAX_MODULE_PATH='
    }

    It 'rewrites a script-module pin to the manifest' {
        # Get-Module Jax.Path is Jax.psm1 even after a manifest import. Session
        # scripts used to persist that path, which makes Get-Module.Version 0.0.
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $powerShellProfile = Join-Path $script:testRoot 'profiles/psm1-pin.ps1'
        $zshProfile = Join-Path $script:testRoot 'profiles/psm1-pin.zshrc'
        $psm1 = Join-Path $script:installRoot 'Jax.psm1'
        $psd1 = Join-Path $script:installRoot 'Jax.psd1'
        $integrationParameters = @{
            Shell = 'powershell'
            ModulePath = $psm1
            PowerShellProfilePath = $powerShellProfile
        }
        if (-not $IsWindows) {
            $integrationParameters.Shell = 'powershell,zsh'
            $integrationParameters.InstallRoot = Join-Path $script:testRoot 'psm1-pin-shell'
            $integrationParameters.ZshProfilePath = $zshProfile
        }

        Install-JaxShellIntegration @integrationParameters

        $powerShellContent = Get-Content -LiteralPath $powerShellProfile -Raw
        $powerShellContent | Should -Match ([regex]::Escape($psd1))
        $powerShellContent | Should -Not -Match ([regex]::Escape($psm1))
        if (-not $IsWindows) {
            $zshContent = Get-Content -LiteralPath $zshProfile -Raw
            $zshContent | Should -Match ([regex]::Escape($psd1))
            $zshContent | Should -Not -Match ([regex]::Escape($psm1))
        }
    }

    It 'resolves a script-module path or directory to the sibling manifest' {
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $psd1 = [IO.Path]::GetFullPath((Join-Path $script:installRoot 'Jax.psd1'))
        $psm1 = Join-Path $script:installRoot 'Jax.psm1'

        InModuleScope Jax -Parameters @{ Psm1 = $psm1; Psd1 = $psd1; Root = $script:installRoot } {
            param($Psm1, $Psd1, $Root)
            Resolve-JaxModuleManifestPath -Path $Psm1 | Should -Be $Psd1
            Resolve-JaxModuleManifestPath -Path $Root | Should -Be $Psd1
            Resolve-JaxModuleManifestPath -Path $Psd1 | Should -Be $Psd1
        }
    }

    It 'routes zsh and bash arguments through the installed PowerShell module' `
        -Skip:($IsWindows -or $null -eq (Get-Command zsh -ErrorAction SilentlyContinue) -or $null -eq (Get-Command bash -ErrorAction SilentlyContinue)) {
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $shellRoot = Join-Path $script:testRoot 'shell-routing'
        Install-JaxShellIntegration -Shell zsh, bash -InstallRoot $shellRoot `
            -ZshProfilePath (Join-Path $script:testRoot 'routing.zshrc') `
            -BashProfilePath (Join-Path $script:testRoot 'routing.bashrc')
        $previousModulePath = $env:JAX_MODULE_PATH
        $env:JAX_MODULE_PATH = Join-Path $script:installRoot 'Jax.psd1'
        try {
            $zshOutput = & zsh -fc 'source "$1"; shift; jax "$@"' jax-test `
                (Join-Path $shellRoot 'jax.zsh') -C $script:consumerRoot info -q 2>&1 | Out-String
            $zshExit = $LASTEXITCODE
            $bashOutput = & bash -c 'source "$1"; shift; jax "$@"' jax-test `
                (Join-Path $shellRoot 'jax.bash') -C $script:consumerRoot info -q 2>&1 | Out-String
            $bashExit = $LASTEXITCODE
        } finally {
            if ($null -eq $previousModulePath) {
                Remove-Item Env:JAX_MODULE_PATH -ErrorAction SilentlyContinue
            } else {
                $env:JAX_MODULE_PATH = $previousModulePath
            }
        }

        $zshExit | Should -Be 0 -Because $zshOutput
        $bashExit | Should -Be 0 -Because $bashOutput
        $zshOutput | Should -Match 'Target repository:'
        $bashOutput | Should -Match 'Target repository:'
    }

    It 'runs jx from PATH alone, without a sourced shell function' `
        -Skip:($IsWindows -or $null -eq (Get-Command sh -ErrorAction SilentlyContinue)) {
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $shellRoot = Join-Path $script:testRoot 'shell-shims'
        Install-JaxShellIntegration -Shell zsh, bash -InstallRoot $shellRoot `
            -ZshProfilePath (Join-Path $script:testRoot 'shims.zshrc') `
            -BashProfilePath (Join-Path $script:testRoot 'shims.bashrc')

        foreach ($shim in @('jax', 'jx', 'jxs')) {
            $shimPath = Join-Path $shellRoot "bin/$shim"
            Test-Path -LiteralPath $shimPath -PathType Leaf | Should -BeTrue
            & /bin/test -x $shimPath
            $LASTEXITCODE | Should -Be 0 -Because "$shim must be executable"
        }

        $previousPath = $env:PATH
        $previousModulePath = $env:JAX_MODULE_PATH
        try {
            $env:PATH = (Join-Path $shellRoot 'bin') + [IO.Path]::PathSeparator + $previousPath
            $env:JAX_MODULE_PATH = Join-Path $script:installRoot 'Jax.psd1'
            # No profile is sourced here: the command must resolve from PATH.
            $output = & sh -c 'jx "$@"' jax-test -C $script:consumerRoot info -q 2>&1 | Out-String
            $exitCode = $LASTEXITCODE
        } finally {
            $env:PATH = $previousPath
            if ($null -eq $previousModulePath) {
                Remove-Item Env:JAX_MODULE_PATH -ErrorAction SilentlyContinue
            } else {
                $env:JAX_MODULE_PATH = $previousModulePath
            }
        }

        $exitCode | Should -Be 0 -Because $output
        $output | Should -Match 'Target repository:'
    }

    It 'runs jx when JAX_MODULE_PATH still points at the script module' `
        -Skip:($IsWindows -or $null -eq (Get-Command sh -ErrorAction SilentlyContinue)) {
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $shellRoot = Join-Path $script:testRoot 'shell-shims-psm1'
        Install-JaxShellIntegration -Shell zsh, bash -InstallRoot $shellRoot `
            -ZshProfilePath (Join-Path $script:testRoot 'shims-psm1.zshrc') `
            -BashProfilePath (Join-Path $script:testRoot 'shims-psm1.bashrc')

        $previousPath = $env:PATH
        $previousModulePath = $env:JAX_MODULE_PATH
        try {
            $env:PATH = (Join-Path $shellRoot 'bin') + [IO.Path]::PathSeparator + $previousPath
            $env:JAX_MODULE_PATH = Join-Path $script:installRoot 'Jax.psm1'
            $output = & sh -c 'jx "$@"' jax-test -C $script:consumerRoot info -q 2>&1 | Out-String
            $exitCode = $LASTEXITCODE
        } finally {
            $env:PATH = $previousPath
            if ($null -eq $previousModulePath) {
                Remove-Item Env:JAX_MODULE_PATH -ErrorAction SilentlyContinue
            } else {
                $env:JAX_MODULE_PATH = $previousModulePath
            }
        }

        $exitCode | Should -Be 0 -Because $output
        $output | Should -Match 'Target repository:'
    }

    It 'adds the shim directory to PATH and removes legacy wrapper functions' `
        -Skip:($IsWindows -or $null -eq (Get-Command zsh -ErrorAction SilentlyContinue)) {
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $shellRoot = Join-Path $script:testRoot 'shell-path'
        Install-JaxShellIntegration -Shell zsh -InstallRoot $shellRoot `
            -ZshProfilePath (Join-Path $script:testRoot 'path.zshrc')

        & zsh -fc @'
jax() { return 3 }
source "$1"
bin_dir="${1:A:h}/bin"
[[ ":$PATH:" == *":$bin_dir:"* ]] || exit 1
whence -w jax | grep -q 'jax: command' || exit 1
whence -w jx | grep -q 'jx: command' || exit 1
'@ jax-test (Join-Path $shellRoot 'jax.zsh')

        $LASTEXITCODE | Should -Be 0
    }

    It 'prefers a local source install when shell profile pinning is absent' -Skip:($IsWindows) {
        $fakeHome = Join-Path $script:testRoot 'shell-home'
        $sourceInstall = Join-Path $fakeHome '.jax/module'
        $galleryRoot = Join-Path $script:testRoot 'fake-gallery/Jax/99.0.0'
        New-Item -ItemType Directory -Path (Split-Path -Parent $sourceInstall) -Force | Out-Null
        Copy-Item -LiteralPath $script:installRoot -Destination $sourceInstall -Recurse
        New-Item -ItemType Directory -Path (Split-Path -Parent $galleryRoot) -Force | Out-Null
        Copy-Item -LiteralPath $script:installRoot -Destination $galleryRoot -Recurse
        $galleryManifest = Join-Path $galleryRoot 'Jax.psd1'
        (Get-Content -LiteralPath $galleryManifest -Raw) -replace
            "(?m)^(\s*ModuleVersion\s*=\s*)'[^']+'", "`$1'99.0.0'" |
            Set-Content -LiteralPath $galleryManifest -Encoding utf8
        Remove-Item -LiteralPath (Join-Path $galleryRoot 'jax.auto-completion.ps1')

        $previousHome = $env:HOME
        $previousModulePath = $env:JAX_MODULE_PATH
        $previousPSModulePath = $env:PSModulePath
        try {
            $env:HOME = $fakeHome
            Remove-Item Env:JAX_MODULE_PATH -ErrorAction SilentlyContinue
            $env:PSModulePath = "$($script:testRoot)/fake-gallery$([IO.Path]::PathSeparator)$previousPSModulePath"
            $output = & pwsh -NoLogo -NoProfile `
                -File (Join-Path $script:installRoot 'shell/Jax.ShellLauncher.ps1') `
                -C $script:consumerRoot info -q 2>&1 | Out-String
            $exitCode = $LASTEXITCODE
            $completionOutput = & pwsh -NoLogo -NoProfile `
                -File (Join-Path $script:installRoot 'shell/Jax.ShellCompletion.ps1') `
                'jax -' 5
        } finally {
            $env:HOME = $previousHome
            $env:PSModulePath = $previousPSModulePath
            if ($null -eq $previousModulePath) {
                Remove-Item Env:JAX_MODULE_PATH -ErrorAction SilentlyContinue
            } else {
                $env:JAX_MODULE_PATH = $previousModulePath
            }
        }

        $exitCode | Should -Be 0 -Because $output
        $output | Should -Match ([regex]::Escape("Runtime root: $sourceInstall"))
        $output | Should -Not -Match 'Version: 99\.0\.0'
        @($completionOutput) | Should -Contain '-env'
    }

    It 'registers zsh completion even when compinit runs after the wrapper' `
        -Skip:($IsWindows -or $null -eq (Get-Command zsh -ErrorAction SilentlyContinue)) {
        $wrapper = Join-Path $script:installRoot 'shell/jax.zsh'
        & zsh -fc @'
source "$1"
autoload -Uz compinit
compinit
_jax_register_zsh_completion
[[ "${_comps[jx]-}" == "_jax_zsh_completion" ]]
'@ jax-test $wrapper

        $LASTEXITCODE | Should -Be 0
    }

    It 'enables arrow-key zsh menu selection without replacing a user preference' `
        -Skip:($IsWindows -or $null -eq (Get-Command zsh -ErrorAction SilentlyContinue)) {
        $wrapper = Join-Path $script:installRoot 'shell/jax.zsh'
        & zsh -fc @'
LANG=C.UTF-8
unset LC_ALL LC_CTYPE
autoload -Uz compinit
compinit
source "$1"
zmodload -e zsh/complist || exit 1
[[ -o printeightbit ]] || exit 1
menu_style=''
zstyle -s ':completion:*' menu menu_style || exit 1
[[ "$menu_style" == "select=1" ]] || exit 1
'@ jax-test $wrapper

        $LASTEXITCODE | Should -Be 0

        & zsh -fc @'
autoload -Uz compinit
compinit
zstyle ':completion:*' menu select=7
source "$1"
menu_style=''
zstyle -s ':completion:*' menu menu_style || exit 1
[[ "$menu_style" == "select=7" ]] || exit 1
'@ jax-test $wrapper

        $LASTEXITCODE | Should -Be 0
    }

    It 'provides dynamic completion to non-PowerShell shell bridges' -Skip:($IsWindows) {
        $completionConsumer = Join-Path $script:testRoot 'completion-consumer'
        New-Item -ItemType Directory -Path $completionConsumer -Force | Out-Null
        & git -C $completionConsumer init --quiet
        & (Join-Path $script:installRoot 'jax.ps1') -C $completionConsumer `
            init -client sample -env dev -q | Out-Null
        $previousModulePath = $env:JAX_MODULE_PATH
        $env:JAX_MODULE_PATH = Join-Path $script:installRoot 'Jax.psd1'
        $previousRepoRoot = $env:JAX_REPO_ROOT
        $env:JAX_REPO_ROOT = $completionConsumer
        try {
            $completionOutput = & pwsh -NoLogo -NoProfile `
                -File (Join-Path $script:installRoot 'shell/Jax.ShellCompletion.ps1') `
                'jax -e ' 7

            $zshCompletionOutput = & pwsh -NoLogo -NoProfile `
                -File (Join-Path $script:installRoot 'shell/Jax.ShellCompletion.ps1') `
                'jax -e ' 7 zsh
        } finally {
            if ($null -eq $previousModulePath) {
                Remove-Item Env:JAX_MODULE_PATH -ErrorAction SilentlyContinue
            } else {
                $env:JAX_MODULE_PATH = $previousModulePath
            }
            if ($null -eq $previousRepoRoot) {
                Remove-Item Env:JAX_REPO_ROOT -ErrorAction SilentlyContinue
            } else {
                $env:JAX_REPO_ROOT = $previousRepoRoot
            }
        }

        @($completionOutput) | Should -Contain 'sample/dev/build'

        $sampleCompletion = @($zshCompletionOutput) |
            Where-Object { $_ -like "sample/dev/build`t*" } |
            Select-Object -First 1
        $sampleCompletion | Should -Not -BeNullOrEmpty
        $sampleCompletion | Should -Match "^sample/dev/build`t\S+ 🔨 sample/dev  \[build\]$"
    }

    It 'caches Gallery version checks and makes offline retries cheap' {
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $cachePath = Join-Path $script:testRoot 'update-check.json'
        Mock -CommandName Invoke-WebRequest -ModuleName Jax {
            throw 'offline'
        }

        $first = Get-JaxUpdateStatus -CachePath $cachePath -Force
        $second = Get-JaxUpdateStatus -CachePath $cachePath

        $first.Status | Should -Be 'Unavailable'
        $first.Source | Should -Be 'gallery'
        $second.Status | Should -Be 'Unavailable'
        $second.Source | Should -Be 'cache'
        Assert-MockCalled -CommandName Invoke-WebRequest -ModuleName Jax -Times 1
    }

    It 'reports the manifest version after a script-module import' {
        Get-Module Jax | Remove-Module -Force
        Import-Module (Join-Path $script:installRoot 'Jax.psm1') -Force -DisableNameChecking
        (Get-Module Jax).Version | Should -Be ([version]'0.0')

        $expected = [version](Import-PowerShellDataFile -LiteralPath (Join-Path $script:installRoot 'Jax.psd1')).ModuleVersion
        $cachePath = Join-Path $script:testRoot 'update-check-manifest-version.json'
        [ordered]@{
            CheckedAtUtc  = [DateTime]::UtcNow.ToString('O')
            LatestVersion = $expected.ToString()
            Status        = 'Available'
        } | ConvertTo-Json | Set-Content -LiteralPath $cachePath -Encoding utf8

        $status = Get-JaxUpdateStatus -CachePath $cachePath
        $status.CurrentVersion | Should -Be $expected
        $status.UpdateAvailable | Should -BeFalse
    }

    It 'refuses to replace an unrelated existing directory' {
        $installer = Join-Path $script:sourceRoot 'Install-Jax.ps1'
        $unrelatedRoot = Join-Path $script:testRoot 'unrelated-install'
        New-Item -ItemType Directory -Path $unrelatedRoot -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $unrelatedRoot 'keep.txt') -Value 'keep'

        { & $installer -InstallRoot $unrelatedRoot -SkipProfile } |
            Should -Throw '*not an installed Jax module*'
        (Get-Content -LiteralPath (Join-Path $unrelatedRoot 'keep.txt') -Raw).Trim() | Should -Be 'keep'
    }

    It 'rejects a filesystem root as an install target' {
        $installer = Join-Path $script:sourceRoot 'Install-Jax.ps1'
        $filesystemRoot = [IO.Path]::GetPathRoot($script:testRoot)
        { & $installer -InstallRoot $filesystemRoot -SkipProfile } | Should -Throw '*unsafe install root*'
    }

    It 'exposes the jax command from the installed module' {
        Import-Module (Join-Path $script:installRoot 'Jax.psd1') -Force
        $jaxCommand = Get-Command jax -ErrorAction Stop
        $jxCommand = Get-Command jx -ErrorAction Stop
        $jaxCommand.CommandType | Should -Be 'Alias'
        $jaxCommand.Definition | Should -Be (Join-Path $script:installRoot 'jax.ps1')
        $jxCommand.Definition | Should -Be 'jax'
        $jaxCommand.Parameters.Keys | Should -Contain 'env'
    }

    It 'initializes and runs a clean consumer from outside its repository' {
        $launcher = Join-Path $script:installRoot 'jax.ps1'
        $outside = Join-Path $script:testRoot 'outside'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null

        Push-Location $outside
        try {
            $initOutput = & $launcher -C $script:consumerRoot init -client sample -env dev -q *>&1 | Out-String
            $envOutput = & $launcher -RepoRoot $script:consumerRoot list-envs -q *>&1 | Out-String
            $taskOutput = & $launcher -C $script:consumerRoot list-tasks -env sample/dev -q *>&1 | Out-String
            $runOutput = & $launcher -C $script:consumerRoot run -env sample/dev -only Build -noSavedSettings -q *>&1 | Out-String
        } finally {
            Pop-Location
        }

        $initOutput | Should -Not -Match 'Exception|Error'
        Test-Path -LiteralPath (Join-Path $script:consumerRoot '.jax/jax.config.yml') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:consumerRoot 'env/sample/dev/flows/build.yml') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:consumerRoot 'env/sample/dev/psakefile.ps1') | Should -BeTrue
        $envOutput | Should -Match 'sample/dev'
        $taskOutput | Should -Match 'Build'
        $runOutput | Should -Match 'Build task'
    }

    It 'completes environments through the installed jax and jx aliases' {
        Register-JaxCompletion
        $previousRepoRoot = $env:JAX_REPO_ROOT
        $env:JAX_REPO_ROOT = $script:consumerRoot
        try {
            foreach ($input in @('jax -e ', 'jx -e ')) {
                $completion = TabExpansion2 -InputScript $input -CursorColumn $input.Length
                @($completion.CompletionMatches | ForEach-Object CompletionText) |
                    Should -Contain 'sample/dev/build'
            }
        } finally {
            if ($null -ne $previousRepoRoot) {
                $env:JAX_REPO_ROOT = $previousRepoRoot
            } else {
                Remove-Item Env:JAX_REPO_ROOT -ErrorAction SilentlyContinue
            }
        }
    }

    It 'keeps repository-mutating commands scoped to -C' {
        $launcher = Join-Path $script:installRoot 'jax.ps1'
        $callerRoot = Join-Path $script:testRoot 'caller'
        New-Item -ItemType Directory -Path $callerRoot -Force | Out-Null

        Push-Location $callerRoot
        try {
            & $launcher -C $script:consumerRoot create-flavour '-Name=targeted' '-Description=targeted'
            & $launcher -C $script:consumerRoot env init targeted-env targeted-client build default
            & $launcher -C $script:consumerRoot run -env sample/dev -only Build -ssc targeted -q
            $shortcutOutput = & $launcher -C $script:consumerRoot -sc targeted -q *>&1 | Out-String
            & $launcher -C $script:consumerRoot -rsc targeted -q
        } finally {
            Pop-Location
        }

        Test-Path -LiteralPath (Join-Path $script:consumerRoot 'configs/jax-flavours/targeted.yml') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:consumerRoot 'env/targeted-client/targeted-env') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $callerRoot 'configs/jax-flavours/targeted.yml') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $callerRoot '.jax/jax.shortcut.yml') | Should -BeFalse
        $shortcutOutput | Should -Match 'Build task'
        Get-Content -LiteralPath (Join-Path $script:consumerRoot '.jax/jax.shortcut.yml') -Raw |
            Should -Not -Match '(?m)^\s*targeted:'
    }

    It 'installs the bundled agent skill into a consumer repository' {
        $launcher = Join-Path $script:installRoot 'jax.ps1'
        $skillOutput = & $launcher -C $script:consumerRoot skill -q *>&1 | Out-String
        $skillPath = Join-Path $script:consumerRoot '.agents/skills/jax/SKILL.md'

        $skillOutput | Should -Match 'Jax AI-agent skill installed'
        Test-Path -LiteralPath $skillPath | Should -BeTrue
        Get-Content -LiteralPath $skillPath -Raw | Should -Match '(?m)^name: jax\r?$'
    }

    It 'reports installed runtime and consumer configuration diagnostics' {
        $launcher = Join-Path $script:installRoot 'jax.ps1'
        $infoOutput = & $launcher -C $script:consumerRoot info -q *>&1 | Out-String

        $infoOutput | Should -Match 'Jax diagnostics'
        $expectedVersion = [regex]::Escape((Get-Content -LiteralPath (Join-Path $script:sourceRoot 'VERSION') -Raw).Trim())
        $infoOutput | Should -Match "Version: $expectedVersion"
        $infoOutput | Should -Match 'Runtime root:'
        $infoOutput | Should -Match 'Install source commit:'
        $infoOutput | Should -Match 'Target repository:'
        $infoOutput | Should -Match 'Repository config: present'
        $infoOutput | Should -Match 'Local state: absent'
    }

    It 'reports a configured non-default environment root' {
        $launcher = Join-Path $script:installRoot 'jax.ps1'
        $configPath = Join-Path $script:consumerRoot '.jax/jax.config.yml'
        $customEnvRoot = Join-Path $script:consumerRoot 'custom-env'
        Set-Content -LiteralPath $configPath -Value @'
jax:
  envRoot: custom-env
'@
        New-Item -ItemType Directory -Path $customEnvRoot -Force | Out-Null

        $infoOutput = & $launcher -C $script:consumerRoot info -q *>&1 | Out-String

        $infoOutput | Should -Match 'Environment root: present \(custom-env/\)'
    }

    It 'refuses to uninstall an unrelated directory' {
        $uninstaller = Join-Path $script:sourceRoot 'Uninstall-Jax.ps1'
        $unrelatedRoot = Join-Path $script:testRoot 'unrelated'
        New-Item -ItemType Directory -Path $unrelatedRoot -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $unrelatedRoot 'keep.txt') -Value 'keep'

        { & $uninstaller -InstallRoot $unrelatedRoot -ProfilePath $script:profilePath `
                -ZshProfilePath (Join-Path $script:testRoot '.zshrc') `
                -BashProfilePath (Join-Path $script:testRoot '.bashrc') -Confirm:$false } |
            Should -Throw '*not a Jax installation*'
        Test-Path -LiteralPath (Join-Path $unrelatedRoot 'keep.txt') | Should -BeTrue
    }

    It 'refuses to uninstall the Jax source checkout' {
        $uninstaller = Join-Path $script:sourceRoot 'Uninstall-Jax.ps1'

        { & $uninstaller -InstallRoot $script:sourceRoot -ProfilePath $script:profilePath `
                -ZshProfilePath (Join-Path $script:testRoot '.zshrc') `
                -BashProfilePath (Join-Path $script:testRoot '.bashrc') -Confirm:$false } |
            Should -Throw '*not a Jax installation*'
        Test-Path -LiteralPath (Join-Path $script:sourceRoot 'Jax.psd1') | Should -BeTrue
    }

    It 'uninstalls the module and removes only its marked profile block' {
        $uninstaller = Join-Path $script:sourceRoot 'Uninstall-Jax.ps1'
        $zshProfile = Join-Path $script:testRoot '.zshrc'
        $bashProfile = Join-Path $script:testRoot '.bashrc'
        $bashLoginProfile = Join-Path $script:testRoot '.bash_profile'
        Set-Content -LiteralPath $zshProfile -Value "# >>> jax CLI >>>`nsource jax.zsh`n# <<< jax CLI <<<"
        Set-Content -LiteralPath $bashProfile -Value "# >>> jax CLI >>>`nsource jax.bash`n# <<< jax CLI <<<"
        Set-Content -LiteralPath $bashLoginProfile -Value "# >>> jax CLI >>>`nsource jax.bash`n# <<< jax CLI <<<"
        & $uninstaller -InstallRoot $script:installRoot -ProfilePath $script:profilePath `
            -ZshProfilePath $zshProfile -BashProfilePath $bashProfile `
            -BashLoginProfilePath $bashLoginProfile -Confirm:$false

        Test-Path -LiteralPath $script:installRoot | Should -BeFalse
        (Get-Content -LiteralPath $script:profilePath -Raw) | Should -Not -Match '# >>> jax CLI >>>'
        (Get-Content -LiteralPath $zshProfile -Raw) | Should -Not -Match '# >>> jax CLI >>>'
        (Get-Content -LiteralPath $bashProfile -Raw) | Should -Not -Match '# >>> jax CLI >>>'
        (Get-Content -LiteralPath $bashLoginProfile -Raw) | Should -Not -Match '# >>> jax CLI >>>'
    }
}
