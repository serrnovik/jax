<#
.SYNOPSIS
    Set the jax commands in a one-shot PowerShell without loading the module.
.DESCRIPTION
    Called by the block that Install-JaxShellIntegration writes to the PowerShell
    profile. Agents and scripts start `pwsh -Command ...` or `pwsh -File ...` once
    per call. Such a shell has no prompt and no Tab key, and importing the module
    takes seconds. It gets the same three aliases as the module, and nothing else.

    Returns $true when it did that, $false when the profile must import the module.
.PARAMETER CommandLine
    The arguments of the pwsh process, without the program itself.
#>
[CmdletBinding()]
param(
    [AllowEmptyCollection()]
    [string[]] $CommandLine = @([Environment]::GetCommandLineArgs() | Select-Object -Skip 1)
)

# Editors host an interactive console in a process that was started with -Command.
if ($Host.Name -ne 'ConsoleHost') { return $false }

# Read the options of pwsh itself, up to the command: what follows belongs to the
# command. -NoExit keeps the prompt open, so it always means interactive.
$oneShot = $false
for ($index = 0; $index -lt $CommandLine.Count; $index++) {
    $option = $CommandLine[$index] -replace '^--', '-' # pwsh accepts both
    if ($option -match '^[-/]noe(x|xi|xit)?$') { $oneShot = $false; break }
    if ($option -match '^[-/]noni\w*$') { $oneShot = $true; continue }
    # These take a value: skip it.
    if ($option -match '^[-/](wd|wo\w*|ep|ex\w*|settings\w*|config\w*|custom\w*|if|inp\w*|of|o|ou\w*|w|wi\w*)$') { $index++; continue }
    if ($option -match '^-' -and $option -notmatch '^-(c|command|cwa|commandwithargs|f|file|e|ec|enc|encodedcommand)$') { continue }
    $oneShot = $true
    break
}
if (-not $oneShot) { return $false }

$jaxRoot = Split-Path -Parent $PSScriptRoot
foreach ($script in 'jax.ps1', 'jxs.ps1') {
    if (-not (Test-Path -LiteralPath (Join-Path $jaxRoot $script) -PathType Leaf)) { return $false }
}
Set-Alias -Name jax -Value (Join-Path $jaxRoot 'jax.ps1') -Scope Global -Force
Set-Alias -Name jx -Value jax -Scope Global -Force
Set-Alias -Name jxs -Value (Join-Path $jaxRoot 'jxs.ps1') -Scope Global -Force
return $true
