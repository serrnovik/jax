function Get-JaxVaultExtraTokenPaths {
    <#
    .SYNOPSIS
    Resolves plugins.config.vault.extraTokenPaths to absolute file paths.

    .DESCRIPTION
    Some repositories have older tools that read a token file of their own.
    `jax vault login` writes the token to each of these paths as well, so those
    tools never keep a stale token next to a fresh jax one. A relative path is
    relative to HOME. The shared Vault CLI file (~/.vault-token) is refused:
    jax never writes it, because every repository and Vault would share it.
    #>
    [CmdletBinding()]
    param(
        [System.Collections.IDictionary] $VaultConfig,
        [string] $PrimaryTokenPath
    )

    # Linux file systems are case-sensitive; macOS and Windows are not by default.
    $comparison = if ($IsLinux) { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
    $comparer = if ($IsLinux) { [StringComparer]::Ordinal } else { [StringComparer]::OrdinalIgnoreCase }
    $result = New-Object System.Collections.Generic.List[string]
    $seen = New-Object System.Collections.Generic.HashSet[string] -ArgumentList $comparer
    if ($null -eq $VaultConfig -or -not $VaultConfig.Contains('extraTokenPaths')) {
        return $result.ToArray()
    }

    $raw = $VaultConfig['extraTokenPaths']
    $entries = @()
    if ($raw -is [string]) {
        $entries = @($raw)
    } elseif ($raw -is [System.Collections.IDictionary] -or $raw -isnot [System.Collections.IEnumerable]) {
        Write-Warning "Ignoring plugins.config.vault.extraTokenPaths: expected a path or a list of paths."
    } else {
        $entries = @($raw)
    }

    $sharedCliToken = [System.IO.Path]::GetFullPath((Join-Path $HOME '.vault-token'))
    $sharedCliTokenReal = Resolve-JaxVaultRealPath -Path $sharedCliToken
    if ($null -eq $sharedCliTokenReal) { $sharedCliTokenReal = $sharedCliToken }
    $primary = $null
    if (-not [string]::IsNullOrWhiteSpace($PrimaryTokenPath)) {
        $primary = [System.IO.Path]::GetFullPath($PrimaryTokenPath)
    }

    foreach ($entry in $entries) {
        if ($entry -isnot [string]) {
            Write-Warning "Skipping extraTokenPaths entry '$entry': expected a path string."
            continue
        }
        if ([string]::IsNullOrWhiteSpace($entry)) { continue }
        $path = $entry.Trim()
        if ($path -eq '~') {
            $path = $HOME
        } elseif ($path.StartsWith('~/') -or $path.StartsWith('~\')) {
            $path = Join-Path $HOME $path.Substring(2)
        }
        if (-not [System.IO.Path]::IsPathRooted($path)) {
            $path = Join-Path $HOME $path
        }
        # A token copy is a file: an entry ending in a separator is not one.
        if ($path.EndsWith('/') -or $path.EndsWith('\')) {
            Write-Warning "Skipping extraTokenPaths entry '$entry': it names a directory, not a token file."
            continue
        }
        try {
            $path = [System.IO.Path]::GetFullPath($path)
        } catch {
            Write-Warning "Skipping extraTokenPaths entry '$entry': not a valid path."
            continue
        }

        # Follow symlinks (in any path segment) so a link to the shared CLI file
        # is refused as well. Fail closed: a link that cannot be resolved is skipped.
        $resolved = Resolve-JaxVaultRealPath -Path $path
        if ($null -eq $resolved) {
            Write-Warning "Skipping extraTokenPaths entry '$entry': its symlink could not be resolved."
            continue
        }
        if ([string]::Equals($path, $sharedCliToken, $comparison) -or [string]::Equals($resolved, $sharedCliTokenReal, $comparison)) {
            Write-Warning "Skipping extraTokenPaths entry '$entry': jax never writes the shared Vault CLI token file."
            continue
        }
        if ($primary -and [string]::Equals($path, $primary, $comparison)) { continue }
        if (-not $seen.Add($path)) { continue }
        $result.Add($path) | Out-Null
    }

    return $result.ToArray()
}

function Resolve-JaxVaultRealPath {
    <#
    .SYNOPSIS
    Returns the absolute path with every symlinked segment replaced by its
    final target, or $null when a link exists but cannot be resolved.
    Segments that do not exist yet are kept as they are.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)] [string] $Path)

    $full = [System.IO.Path]::GetFullPath($Path)
    $root = [System.IO.Path]::GetPathRoot($full)
    $current = $root
    $segments = $full.Substring($root.Length) -split '[\\/]' | Where-Object { $_ }
    foreach ($segment in $segments) {
        $current = Join-Path $current $segment
        $info = [System.IO.FileInfo]::new($current)
        if ($null -eq $info.LinkTarget) { continue }
        try {
            $target = if ([System.IO.Directory]::Exists($current)) {
                [System.IO.Directory]::ResolveLinkTarget($current, $true)
            } else {
                [System.IO.File]::ResolveLinkTarget($current, $true)
            }
            if ($null -eq $target) { return $null }
            $current = [System.IO.Path]::GetFullPath($target.FullName)
        } catch {
            return $null
        }
    }
    return $current
}
