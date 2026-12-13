function Resolve-JaxVaultSavedTokenPath {
    <#
    .SYNOPSIS
    Returns the saved token file to read: the newest of the repository token
    and its extraTokenPaths copies.

    .DESCRIPTION
    Another tool can log in and write one of the extraTokenPaths files without
    touching the jax token. Reading the most recently written non-empty file
    lets jax pick up that login too. Without extraTokenPaths this is the
    repository token path.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $TokenPath,

        [System.Collections.IDictionary] $VaultConfig
    )

    $best = $TokenPath
    $bestTime = [DateTime]::MinValue
    $candidates = @($TokenPath) + @(Get-JaxVaultExtraTokenPaths -VaultConfig $VaultConfig -PrimaryTokenPath $TokenPath)
    foreach ($candidate in $candidates) {
        try {
            $item = Get-Item -LiteralPath $candidate -Force -ErrorAction Stop
            if ($item.PSIsContainer -or $item.Length -eq 0) { continue }
            $content = Get-Content -LiteralPath $candidate -Raw -ErrorAction Stop
            if ([string]::IsNullOrWhiteSpace($content)) { continue }
            if ($item.LastWriteTimeUtc -gt $bestTime) {
                $best = $candidate
                $bestTime = $item.LastWriteTimeUtc
            }
        } catch {}
    }
    return $best
}
