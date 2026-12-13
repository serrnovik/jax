function Set-JaxVaultToken {
    [CmdletBinding()]
    [Alias('Connect-JaxVault', 'Set-VaultToken')]
    param (
        [Parameter(Mandatory = $false, Position = 0)]
        [string] $VaultToken,

        [Parameter(Mandatory = $false)]
        [string] $VaultAddress,

        [Parameter(Mandatory = $false)]
        [ValidateSet('token', 'github', 'ldap', 'userpass')]
        [string] $Method
    )

    $commonParams = Get-JaxCommonParameters -BoundParameters $PSBoundParameters

    $repoRoot = Get-JaxRepoRoot @commonParams
    $config = Get-JaxConfig -RepoRoot $repoRoot @commonParams

    $vaultCfg = $null
    try { $vaultCfg = Get-JaxVaultPluginConfig -RepoRoot $repoRoot -Config $config } catch {}

    $configHasAddress = $vaultCfg -and $vaultCfg.Contains('address') -and $vaultCfg['address'] -is [string] -and -not [string]::IsNullOrWhiteSpace($vaultCfg['address'])
    $configHasTokenDir = $vaultCfg -and $vaultCfg.Contains('tokenDir') -and $vaultCfg['tokenDir'] -is [string] -and -not [string]::IsNullOrWhiteSpace($vaultCfg['tokenDir'])
    $configHasPolicy = $vaultCfg -and $vaultCfg.Contains('policy') -and $vaultCfg['policy'] -is [string] -and -not [string]::IsNullOrWhiteSpace($vaultCfg['policy'])
    $configHasTokenTtl = $vaultCfg -and $vaultCfg.Contains('tokenTtl') -and $vaultCfg['tokenTtl'] -is [string] -and -not [string]::IsNullOrWhiteSpace($vaultCfg['tokenTtl'])
    $authMount = 'github'
    if ($vaultCfg -and $vaultCfg.Contains('authMount') -and $vaultCfg['authMount'] -is [string] -and -not [string]::IsNullOrWhiteSpace($vaultCfg['authMount'])) {
        $authMount = ([string]$vaultCfg['authMount']).Trim().Trim('/')
    }
    if ($authMount -notmatch '^[A-Za-z0-9][A-Za-z0-9_.\-/]*$' -or $authMount -match '(^|/)\.\.($|/)') {
        throw "Invalid Vault GitHub auth mount '$authMount'."
    }

    function ConvertTo-JaxVaultTokenTtlValue {
        param([string] $value)
        if ([string]::IsNullOrWhiteSpace($value)) { return '8h' }
        $v = $value.Trim()
        if ($v -match '^\d+$') { return "${v}h" }
        return $v
    }

    # Resolve address:
    # - explicit argument wins
    # - then repo config (.jax/jax.config.yml / legacy jax.config.yml)
    # - then env var (fallback only)
    if ([string]::IsNullOrWhiteSpace($VaultAddress)) {
        try {
            if ($configHasAddress) {
                $VaultAddress = $vaultCfg['address']
            }
        } catch {
            # best-effort
        }
    }
    if ([string]::IsNullOrWhiteSpace($VaultAddress)) {
        if (Test-Path Env:\VAULT_ADDR) {
            $VaultAddress = (Get-Item Env:\VAULT_ADDR).Value
        }
    }

    # Config is source of truth: if config doesn't have address yet, ask once (defaulting to env) and save it.
    if (-not $configHasAddress) {
        $addrDefault = $VaultAddress
        if ([string]::IsNullOrWhiteSpace($addrDefault)) { $addrDefault = 'http://127.0.0.1:8200' }
        $VaultAddress = Read-JaxPromptString -Prompt 'Vault address' -Default $addrDefault
    }

    if (-not [string]::IsNullOrWhiteSpace($VaultAddress)) {
        $env:VAULT_ADDR = $VaultAddress
        Write-Host "Vault address set to: $VaultAddress" -ForegroundColor Cyan
    }

    # Config is source of truth: ask tokenDir once (when missing) and save it.
    $tokenDir = $null
    if ($configHasTokenDir) {
        $tokenDir = $vaultCfg['tokenDir']
    }
    if (-not $configHasTokenDir) {
        # Default to a repository-keyed directory (.jax/<repo-key>/vault) so a
        # login in one repository never replaces another repository's token.
        $tokenDirDefault = Get-JaxVaultRepoKey -RepoRoot $repoRoot
        $tokenDir = Read-JaxPromptString -Prompt "Token directory (relative to HOME or absolute; shortcut: enter a project key)" -Default $tokenDirDefault
        if ([string]::IsNullOrWhiteSpace($tokenDir)) {
            $tokenDir = $tokenDirDefault
        }
    }

    # Child-token minting is opt-in through repository configuration. A normal
    # GitHub login token already carries the policies assigned by Vault.
    $policy = $null
    if ($configHasPolicy) {
        $policy = $vaultCfg['policy']
    }

    # Config is source of truth: token TTL for optional child-token creation.
    $tokenTtl = $null
    if ($configHasPolicy -and $configHasTokenTtl) {
        $tokenTtl = [string]$vaultCfg['tokenTtl']
    }

    $shouldUpdateTokenTtl = $false
    if ($configHasPolicy -and $configHasTokenTtl) {
        $ttlDisplay = Format-JaxVaultDuration -Duration $tokenTtl
        $ttlPrompt = if ($ttlDisplay -eq $tokenTtl) {
            "Change Vault token TTL? (current: $tokenTtl)"
        } else {
            "Change Vault token TTL? (current: $ttlDisplay / $tokenTtl)"
        }
        $shouldUpdateTokenTtl = Read-JaxPromptBool -Prompt $ttlPrompt -Default $false
    }
    if ($configHasPolicy -and ((-not $configHasTokenTtl) -or $shouldUpdateTokenTtl)) {
        $ttlDefault = if ($configHasTokenTtl) { $tokenTtl } else { '8h' }
        $tokenTtl = Read-JaxPromptString -Prompt 'Vault token TTL (hours number or duration like 6h, 30m)' -Default $ttlDefault
        if ([string]::IsNullOrWhiteSpace($tokenTtl)) {
            $tokenTtl = $ttlDefault
        }
    }
    if ($configHasPolicy) {
        $tokenTtl = ConvertTo-JaxVaultTokenTtlValue $tokenTtl
    }

    if ((-not $configHasAddress) -or (-not $configHasTokenDir) -or
        ($configHasPolicy -and ((-not $configHasTokenTtl) -or $shouldUpdateTokenTtl))) {
        Update-JaxVaultRepoConfig -RepoRoot $repoRoot -VaultAddress $VaultAddress -TokenDir $tokenDir -Policy $policy -TokenTtl $tokenTtl @commonParams | Out-Null
        # Reload config so downstream path resolution uses the updated config.
        $config = Get-JaxConfig -RepoRoot $repoRoot @commonParams
        try { $vaultCfg = Get-JaxVaultPluginConfig -RepoRoot $repoRoot -Config $config } catch {}
    }

    $tokenPath = Get-JaxVaultTokenPath -RepoRoot $repoRoot -Config $config @commonParams

    $vaultTokenIsNonEmpty = -not [string]::IsNullOrWhiteSpace($VaultToken)
    $methodWasExplicit = $PSBoundParameters.ContainsKey('Method') -and -not [string]::IsNullOrWhiteSpace($Method)
    $tokenWasExplicitAndNonEmpty = $PSBoundParameters.ContainsKey('VaultToken') -and $vaultTokenIsNonEmpty

    # UX: env vars should NOT suppress the auth method prompt (token can be stale/expired).
    # Only skip prompting when user explicitly provided a non-empty token or explicitly specified method.
    if (-not $tokenWasExplicitAndNonEmpty -and -not $methodWasExplicit) {
        $allowedMethods = @('github', 'token')
        $Method = Read-JaxPromptString -Prompt "Select authentication method (github/token)" -Default 'github'
        if (-not ($allowedMethods -contains $Method.ToLowerInvariant())) {
            Write-Warning "Unknown auth method '$Method'. Falling back to 'token'."
            $Method = 'token'
        }
    }
    if ([string]::IsNullOrWhiteSpace($Method)) {
        $Method = 'token'
    }

    $Method = $Method.ToLowerInvariant()
    Write-Verbose "Selected method: $Method"
    if ($Method -eq 'github') {
        Write-Host "Authenticating via GitHub at auth/$authMount..." -ForegroundColor Cyan
        try {
            # Check if we have a GH token in env, else prompt
            $ghToken = if (Test-Path Env:\GITHUB_TOKEN) { $env:GITHUB_TOKEN } else { $null }

            if ([string]::IsNullOrWhiteSpace($ghToken)) {
                $ghToken = Read-JaxVaultSecret -Prompt "Enter GitHub Personal Access Token (hidden)"
            }

            if ([string]::IsNullOrWhiteSpace($ghToken)) {
                Write-Error "GitHub token is required."
                return
            }

            # Multiple PATH locations can resolve to native applications (for
            # example /usr/bin and /bin). Match normal command PATH precedence.
            $vaultCommand = Get-Command vault -CommandType Application -ErrorAction Stop | Select-Object -First 1
            $loginResult = Invoke-JaxNativeCommandWithStandardInput `
                -FilePath $vaultCommand.Source `
                -Arguments @('write', '-format=json', "auth/$authMount/login", 'token=-') `
                -StandardInput $ghToken.Trim()

            if ($loginResult.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($loginResult.StdOut)) {
                $details = ([string]$loginResult.StdErr).Replace($ghToken, '[REDACTED]').Trim()
                if ([string]::IsNullOrWhiteSpace($details)) {
                    Write-Error "Vault login with GitHub failed at auth/$authMount (exit: $($loginResult.ExitCode))."
                } else {
                    Write-Error "Vault login with GitHub failed at auth/$authMount (exit: $($loginResult.ExitCode)). Vault said: $details"
                }
                return
            }

            $loginData = $loginResult.StdOut | ConvertFrom-Json
            $VaultToken = $loginData.auth.client_token
            Write-Host "Successfully authenticated with Vault via GitHub." -ForegroundColor Green

        } catch {
            Write-Error "Error during GitHub authentication: $_"
            return
        }
    } elseif ($Method -eq 'token') {
        if ([string]::IsNullOrWhiteSpace($VaultToken)) {
            $VaultToken = Read-JaxVaultSecret -Prompt "Enter Vault Token (hidden)"
        }
    } else {
        Write-Warning "Method '$Method' is not yet fully implemented. Falling back to token prompt."
        if ([string]::IsNullOrWhiteSpace($VaultToken)) {
            $VaultToken = Read-JaxVaultSecret -Prompt "Enter Vault Token (hidden)"
        }
    }

    if ([string]::IsNullOrWhiteSpace($VaultToken)) {
        Write-Error "Token cannot be empty."
        return
    }

    if (-not [string]::IsNullOrWhiteSpace($policy)) {
        # Keep a reference to the current token (typically the GitHub login token) so warnings are not misleading.
        $loginToken = $VaultToken

        $env:VAULT_TOKEN = $VaultToken

        # Create an orphan so the saved repository token remains valid after
        # the short-lived interactive login token expires.
        $formatArg = '-format=json'
        $vaultCommand = Get-Command vault -CommandType Application -ErrorAction Stop | Select-Object -First 1
        $tokenCreateResult = Invoke-JaxNativeCommandWithStandardInput `
            -FilePath $vaultCommand.Source `
            -Arguments @('write', $formatArg, 'auth/token/create-orphan', "ttl=$tokenTtl", "policies=$policy") `
            -StandardInput ''
        $tokenCreateOutput = $tokenCreateResult.StdOut
        $tokenCreateExitCode = $tokenCreateResult.ExitCode

        if ($tokenCreateExitCode -eq 0 -and $tokenCreateOutput) {
            try {
                $tokenData = $tokenCreateOutput | ConvertFrom-Json -ErrorAction Stop
                if ($tokenData -and $tokenData.auth -and $tokenData.auth.client_token) {
                    $VaultToken = [string]$tokenData.auth.client_token
                    $tokenTtlDisplay = if ($tokenData.auth.lease_duration) {
                        Format-JaxVaultDuration -Seconds ([double]$tokenData.auth.lease_duration)
                    } else {
                        Format-JaxVaultDuration -Duration $tokenTtl
                    }
                    Write-Host "Created token with TTL '$tokenTtlDisplay' and policy '$policy'." -ForegroundColor Green
                } else {
                    Write-Warning "Vault token create succeeded but returned no token; keeping current login token."
                }
            } catch {
                Write-Warning "Failed to parse token create response; keeping current login token."
            }
        } else {
            $details = $null
            if (-not [string]::IsNullOrWhiteSpace($tokenCreateResult.StdErr)) {
                $details = ([string]$tokenCreateResult.StdErr).Trim()
            } elseif ($tokenCreateOutput) {
                $details = ([string]$tokenCreateOutput).Trim()
            }
            if ([string]::IsNullOrWhiteSpace($details)) {
                $tokenTtlDisplay = Format-JaxVaultDuration -Duration $tokenTtl
                Write-Warning "Vault token create failed for policy '$policy' (ttl: '$tokenTtlDisplay', exit: $tokenCreateExitCode); keeping current login token."
            } else {
                $tokenTtlDisplay = Format-JaxVaultDuration -Duration $tokenTtl
                Write-Warning "Vault token create failed for policy '$policy' (ttl: '$tokenTtlDisplay', exit: $tokenCreateExitCode). Vault said: $details"
            }

            # Restore the login token explicitly (defensive) and continue.
            $VaultToken = $loginToken
        }
    }

    # Verify/Validate by making a simple call?
    # For now, just save it.

    $tokenDir = Split-Path -Parent $tokenPath
    if (-not (Test-Path $tokenDir)) {
        New-Item -ItemType Directory -Path $tokenDir -Force | Out-Null
    }
    Set-Content -Path $tokenPath -Value $VaultToken -Force
    Set-JaxVaultTokenPermissions -TokenDirectory $tokenDir -TokenPath $tokenPath
    # Record which Vault issued the token so a later address mismatch is reported.
    $addressPath = Get-JaxVaultTokenAddressPath -TokenPath $tokenPath
    if (-not [string]::IsNullOrWhiteSpace($VaultAddress)) {
        Set-Content -Path $addressPath -Value $VaultAddress.Trim() -Force
    } else {
        Remove-Item -LiteralPath $addressPath -Force -ErrorAction SilentlyContinue
    }

    # Keep tools that read their own token file (plugins.config.vault.extraTokenPaths)
    # in step with this login, so they never hold a stale token next to this one.
    foreach ($extraPath in @(Get-JaxVaultExtraTokenPaths -VaultConfig $vaultCfg -PrimaryTokenPath $tokenPath)) {
        try {
            $extraDir = Split-Path -Parent $extraPath
            $createdDir = $false
            if (-not (Test-Path -LiteralPath $extraDir)) {
                [System.IO.Directory]::CreateDirectory($extraDir) | Out-Null
                $createdDir = $true
            }
            Set-Content -LiteralPath $extraPath -Value $VaultToken -Force
            try {
                Set-JaxVaultTokenPermissions -TokenDirectory $extraDir -TokenPath $extraPath -FileOnly:(-not $createdDir)
            } catch {
                # Never leave a token copy readable by others.
                Remove-Item -LiteralPath $extraPath -Force -ErrorAction SilentlyContinue
                throw
            }
            Write-Host "Vault token also saved to: $extraPath" -ForegroundColor Cyan
        } catch {
            Write-Warning "Could not write the extra token copy '$extraPath': $($_.Exception.Message)"
        }
    }

    # Also set in current session
    $env:VAULT_TOKEN = $VaultToken

    Write-Host "Vault token saved successfully." -ForegroundColor Green
}
