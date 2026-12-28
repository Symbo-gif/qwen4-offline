#Requires -Version 5.1
#Requires -RunAsAdministrator

<#
.SYNOPSIS
  Optional OS-level block: Windows Firewall rules that stop every llama.cpp program in the folder of
  your llama-server.exe (and its subfolders) from making or accepting network connections. A llama.cpp
  program is an .exe whose name starts with llama, ggml or rpc-server. Needs an administrator
  PowerShell (right-click PowerShell > Run as administrator):

    .\tools\firewall-block.ps1            # add the rules
    .\tools\firewall-block.ps1 -Remove    # take them out again

  Windows Firewall does not filter traffic that stays on this PC (127.0.0.1), so the local API
  and chat window keep working. The rules are tied to the file paths and cover only those
  programs: not your browser, not Windows' own DNS service, not other tools.

  This runs with administrator rights from a folder that other accounts may be able to change, so
  read it before running it.
#>
param(
    # folder whose programs get the rules (default: the folder of your llama-server.exe)
    [string]$BuildDir,
    # take the rules out again
    [switch]$Remove
)
$ErrorActionPreference = 'Stop'
if (-not $BuildDir) { . "$PSScriptRoot\paths.ps1"; $BuildDir = Split-Path -Parent (Resolve-QwenServer) }
$BuildDir = [IO.Path]::GetFullPath($BuildDir).TrimEnd('\')
$group = "Offline AI ($BuildDir)"
if ($Remove) {
    Get-NetFirewallRule -Group $group -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Write-Host "Removed the '$group' firewall rules."; return
}
if (-not (Test-Path -LiteralPath $BuildDir -PathType Container)) { throw "Folder not found: $BuildDir (nothing changed)." }
# llama.cpp's programs only: the folder of a server found on PATH can hold other tools too
$exes = @(Get-ChildItem -LiteralPath $BuildDir -Filter *.exe -Recurse | Where-Object Name -match '^(llama|ggml|rpc-server)')
if (-not $exes) { throw "No llama.cpp programs found under $BuildDir (nothing changed)." }
$old = @(Get-NetFirewallRule -Group $group -ErrorAction SilentlyContinue)
foreach ($e in $exes) {
    foreach ($dir in 'Outbound', 'Inbound') {
        $null = New-NetFirewallRule -DisplayName "Offline AI - block $($dir.ToLower()) - $($e.Name)" -Group $group -Direction $dir -Program $e.FullName -Action Block -Profile Any
    }
}
if ($old) { $old | Remove-NetFirewallRule }      # replace an earlier set only after the new one is in place
Write-Host "Added block rules (inbound + outbound) for $($exes.Count) programs under $BuildDir."
if (Get-NetFirewallProfile | Where-Object { -not $_.Enabled }) { Write-Warning "A Windows Firewall profile is switched off; the rules only work while the firewall is on." }
Write-Host "Check with: tools\offline-check.ps1 (while the server is running)."
