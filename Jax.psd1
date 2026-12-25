@{
    RootModule = 'Jax.psm1'
    ModuleVersion = '0.1.29'
    GUID = '1ea40670-b2f8-4daa-bc38-724f570ee4d9'
    Author = 'Sergey Novikov <sergey@novik.fr>'
    Copyright = 'Copyright 2026 Sergey Novikov'
    Description = 'Repository-independent PowerShell task and environment runner.'
    PowerShellVersion = '7.2'
    RequiredModules = @(
        @{
            ModuleName = 'powershell-yaml'
            RequiredVersion = '0.4.12'
        }
    )
    FunctionsToExport = @(
        'Get-JaxUpdateStatus'
        'Install-JaxShellIntegration'
        'Invoke-Jax'
        'Invoke-JaxShortcut'
        'Register-JaxCompletion'
    )
    AliasesToExport = @('jax', 'jx', 'jxs')
    CmdletsToExport = @()
    VariablesToExport = @()
    PrivateData = @{
        PSData = @{
            Tags = @('automation', 'cli', 'powershell', 'psake', 'tasks')
            ProjectUri = 'https://github.com/serrnovik/jax'
            LicenseUri = 'https://github.com/serrnovik/jax/blob/main/LICENSE'
            ReleaseNotes = '0.1.29: PowerShell started for one command (`pwsh -Command`, `pwsh -File`) gets `jax`, `jx` and `jxs` without loading the module, about 2 s faster on Windows; run `Install-JaxShellIntegration` once to update your profile. Scripts that call module functions such as `Invoke-Jax` in such a shell must import Jax first. 0.1.28: new vault option `extraTokenPaths`: for legacy setups where another tool also logs in, `jx vault login` writes the token to each listed file and jax reads the newest copy, so both tools stay logged in (`~/.vault-token` is refused). 0.1.27: installing zsh/bash integration normalizes wrappers and executable shims to BOM-free UTF-8 with LF line endings, including older CRLF packages. 0.1.26: shell shims and wrappers are always packaged with LF line endings; the package build refuses CRLF (a CRLF `#!/bin/sh` shim fails to run on Linux and macOS). 0.1.25: each repo keeps its own Vault token: `jx vault env` sets VAULT_ADDR and VAULT_TOKEN from the repository token for pwsh or bash; new repos default to a repo-keyed token folder; jax warns when a saved token was issued by a different Vault address. 0.1.24: bob plugin supports legacy-format repos (opt-in): `variables`, `applyLayersToModules`, `missingLibraryItem: skip`, `modulePathInGit` module roots, empty `library:`, `{{ env.git.branch }}` and `{{ boss.configuration }}`; new `toCanonicalDotnet` placeholder function. 0.1.23: `jax update` always asks the PowerShell Gallery instead of trusting the 24h update-notice cache, so a fresh release is found right away. 0.1.22: A PowerShell session whose Jax is older than the copy on disk (updated from another terminal, or by an updater that predates the automatic reload) reloads it on the next jx command. If the reload fails, jx prints the Import-Module command to run.'
        }
    }
}
