#Requires -Version 7.3
# Checks that need no model and no GPU:  pwsh -NoProfile -File tests\Test-Launchers.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$script:bad = 0
function Check($name, $ok, $detail) { if ($ok) { Write-Host "PASS  $name" } else { Write-Host "FAIL  $name  $detail" -ForegroundColor Red; $script:bad++ } }

foreach ($f in Get-ChildItem $root -Recurse -Filter *.ps1) {
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errors)
    Check "parses: $($f.Name)" (-not $errors) ($errors | Select-Object -First 1)
}

. "$root\tools\offline-common.ps1"
Check 'tuning flag accepted' ((Get-OfflineFlagKind '--temp').Kind -eq 'number')
Check 'underscore spelling is the same flag' ((Get-OfflineFlagKind '--top_k').Kind -eq 'number')
foreach ($flag in '--tools', '--mcp-servers-config', '-hf', '--model-url', '--rpc') { Check "not allowed through -Extra: $flag" (-not (Get-OfflineFlagKind $flag).Kind) }
Check '--host is for the launcher only' ((Get-OfflineFlagKind '--host').Kind -eq 'launcher-value')
Check 'number check' ($null -eq (Test-OfflineValue 'number' '0.7') -and (Test-OfflineValue 'number' '1; calc'))
Check 'word check refuses paths' ([bool](Test-OfflineValue 'word' 'C:\x'))
Check 'json check refuses links' ([bool](Test-OfflineValue 'json' '{"a":"http://x"}'))

# A stand-in server and model, so the launcher checks can run without the real ones.
$tmp = Join-Path ([IO.Path]::GetTempPath()) "qwen4-test-$PID"
$null = New-Item -ItemType Directory -Force "$tmp\b1"
Set-Content "$tmp\b1\llama-server.exe" 'stand-in'; Set-Content "$tmp\test-IQ4_XS.gguf" 'stand-in'
$oldServer, $oldModel = $env:QWEN4_LLAMA_SERVER, $env:QWEN4_MODEL      # put back afterwards
$env:QWEN4_LLAMA_SERVER = "$tmp\b1\llama-server.exe"; $env:QWEN4_MODEL = "$tmp\test-IQ4_XS.gguf"
try {
    $out = & "$root\start-qwen4.ps1" -DryRun *>&1 | Out-String
    Check 'offline dry run passes' ($out -match 'Dry run: launcher checks passed') $out
    Check 'server is bound to this PC only' ($out -match '--host 127\.0\.0\.1' -and $out -match '--offline') $out
    $why = try { & "$root\start-qwen4.ps1" -DryRun -Extra '--tools', 'all' *>&1 | Out-Null; 'accepted' } catch { $_.Exception.Message }
    Check '-Extra cannot switch tools on' ($why -match 'allowlist') $why

    # A temporary listener stands in for another server that already has the port.
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0); $listener.Start()
    try {
        $why = try { & "$root\start-qwen4.ps1" -Port $listener.LocalEndpoint.Port *>&1 | Out-Null; 'started' } catch { $_.Exception.Message }
        Check 'no start on a port that is taken' ($why -match 'already in use') $why
    }
    finally { $listener.Stop() }

    # firewall-block.ps1 with stand-ins for the firewall commands: no rule is made and no administrator is needed.
    $null = New-Item -ItemType Directory -Force "$tmp\shared\sub"
    foreach ($n in 'llama-server.exe', 'rpc-server.exe', 'other-tool.exe', 'sub\llama-cli.exe', 'sub\git-helper.exe') { Set-Content "$tmp\shared\$n" 'stand-in' }
    $ruled = & {
        $programs = [Collections.Generic.List[string]]::new()
        function New-NetFirewallRule { param($Program) $programs.Add((Split-Path $Program -Leaf)) }
        function Get-NetFirewallRule { }
        function Remove-NetFirewallRule { }
        function Get-NetFirewallProfile { }
        $code = (Get-Content -Raw -LiteralPath "$root\tools\firewall-block.ps1") -replace '(?m)^#Requires -RunAsAdministrator', ''
        & ([scriptblock]::Create($code)) -BuildDir "$tmp\shared" 6>$null
        $programs | Sort-Object -Unique
    }
    Check 'firewall rules cover llama.cpp programs only' (($ruled -join ' ') -eq 'llama-cli.exe llama-server.exe rpc-server.exe') ($ruled -join ' ')
}
finally {
    $env:QWEN4_LLAMA_SERVER = $oldServer; $env:QWEN4_MODEL = $oldModel
    Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
}
if ($script:bad) { Write-Host "`n$($script:bad) check(s) failed." -ForegroundColor Red; exit 1 }
Write-Host "`nAll checks passed."
