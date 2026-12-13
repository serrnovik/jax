function Reset-JaxVault {
    [CmdletBinding()]
    param()

    # Use the configured token path (supports plugins.config.vault.tokenDir / tokenStoreKey).
    $repoRoot = Get-JaxRepoRoot
    $config = Get-JaxConfig -RepoRoot $repoRoot
    $tokenPath = Get-JaxVaultTokenPath -RepoRoot $repoRoot -Config $config
    if (Test-Path $tokenPath) {
        Remove-Item -Path $tokenPath -Force -ErrorAction SilentlyContinue
        Write-Host "Cleared stored Vault token." -ForegroundColor Yellow
    }
    Remove-Item -LiteralPath (Get-JaxVaultTokenAddressPath -TokenPath $tokenPath) -Force -ErrorAction SilentlyContinue

    # extraTokenPaths copies belong to other tools, so reset leaves them in place.
    # jax still reads them, so say so instead of reporting a full logout.
    $vaultCfg = $null
    try { $vaultCfg = Get-JaxVaultPluginConfig -RepoRoot $repoRoot -Config $config } catch {}
    $remaining = @(Get-JaxVaultExtraTokenPaths -VaultConfig $vaultCfg -PrimaryTokenPath $tokenPath |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
    if ($remaining.Count -gt 0) {
        Write-Warning ("Kept {0} extraTokenPaths token file(s), which other tools use; jax still reads them until they are removed: {1}" -f $remaining.Count, ($remaining -join ', '))
    }

    $env:VAULT_TOKEN = $null
    Write-Host "Cleared session VAULT_TOKEN." -ForegroundColor Yellow
}
