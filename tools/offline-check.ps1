#Requires -Version 7.0

<#
.SYNOPSIS
  Checks the offline settings of the running Qwen4 llama-server. Run it in PowerShell 7 while the
  server is up:
    .\tools\offline-check.ps1                (add -ApiKey <key> if you started it with --api-key)
    .\tools\offline-check.ps1 -ModelPath <file>   (if you started it with -ModelPath)
  Changes nothing on the PC. Prints PASS / FAIL / NOTE lines; exit code 1 if anything failed.

  It checks the server: how it was started, what it listens on, where its sockets go while it
  answers, and which chat page it serves. It does not check what a browser does.
  The only address it names besides this PC is 192.0.2.1, a reserved test address that leads
  nowhere (used to see whether the server would try to go out).
#>
param([ValidateRange(1024, 65535)] [int]$Port = 9931, [string]$ApiKey, [int]$WatchSeconds = 6, [string]$ModelPath)
. "$PSScriptRoot\paths.ps1"
. "$PSScriptRoot\offline-common.ps1"
$exePath = Resolve-QwenServer
# folders the server may load files from: this repository, and wherever your own settings point
# (without the trailing backslash, so that a model kept in a drive root such as D:\ is matched too)
$allowed = @($QwenRoot) + @($ModelPath, $env:QWEN4_MODEL, $env:QWEN4_MMPROJ | Where-Object { $_ } |
    ForEach-Object { Convert-Path -LiteralPath $_ -ErrorAction SilentlyContinue } | ForEach-Object { (Split-Path -Parent $_).TrimEnd('\') })
$fail = 0
function Pass($m) { Write-Host "PASS  $m" -ForegroundColor Green }
function Fail($m) { Write-Host "FAIL  $m" -ForegroundColor Red; $script:fail++ }
function Note($m) { Write-Host "NOTE  $m" -ForegroundColor Yellow }
$base = "http://127.0.0.1:$Port"
$isLocal = '^(127\.\d+\.\d+\.\d+|::1)$'
$auth = if ($ApiKey) { @{ Authorization = "Bearer $ApiKey" } } else { @{} }

Add-Type -Namespace OfflineCheck -Name Native -MemberDefinition @'
[DllImport("shell32.dll", SetLastError = true)] static extern IntPtr CommandLineToArgvW([MarshalAs(UnmanagedType.LPWStr)] string cmd, out int count);
[DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr h);
public static string[] Split(string cmd) {
    int n; IntPtr p = CommandLineToArgvW(cmd, out n); if (p == IntPtr.Zero) return new string[0];
    try { var r = new string[n]; for (int i = 0; i < n; i++) r[i] = Marshal.PtrToStringUni(Marshal.ReadIntPtr(p, i * IntPtr.Size)); return r; } finally { LocalFree(p); }
}
'@

$allServers = @(Get-Process llama-server -ErrorAction SilentlyContinue)
$procs = @($allServers | Where-Object { $_.Path -eq $exePath })
$foreign = @($allServers | Where-Object { $_.Path -and $_.Path -ne $exePath })
$unknownServers = @($allServers | Where-Object { -not $_.Path })
if ($unknownServers) { Fail "a llama-server started as administrator or by another account is running (pid $($unknownServers.Id -join ', ')) and cannot be checked from this window; run this check in an administrator PowerShell, or stop that server" }
if ($foreign) { Note "not checked: $($foreign.Count) llama-server process(es) that are not $exePath ($(($foreign | ForEach-Object { if ($_.Path) { $_.Path } else { "pid $($_.Id)" } } | Sort-Object -Unique) -join ', '))" }
if (-not $procs -and $unknownServers) { exit 1 }
if (-not $procs) { Write-Host "llama-server is not running. Start it with start-qwen4.ps1 and run this again."; exit 2 }
if ($procs.Count -gt 1) { Note "$($procs.Count) llama-server processes are running; each one is checked, the request tests use port $Port" }

# Sockets of the server processes (and anything they started) that are not purely local.
$seen = @{}; $samples = 0
function Watch-Sockets {
    $ids = @($procs.Id) + @(Get-CimInstance Win32_Process | Where-Object { $_.ParentProcessId -in $procs.Id } | ForEach-Object ProcessId)
    foreach ($id in $ids) {
        foreach ($c in @(Get-NetTCPConnection -OwningProcess $id -ErrorAction SilentlyContinue)) {
            if ($c.State -in 'Listen', 'Bound') { continue }
            if ($c.RemoteAddress -notmatch $isLocal) { $script:seen["$($c.State) $($c.RemoteAddress):$($c.RemotePort)"] = 1 }
        }
        foreach ($u in @(Get-NetUDPEndpoint -OwningProcess $id -ErrorAction SilentlyContinue)) { $script:seen["UDP endpoint $($u.LocalAddress):$($u.LocalPort)"] = 1 }
    }
    $script:samples++
}
function Invoke-Watched([scriptblock]$Request, $ArgumentList) {
    $job = Start-Job $Request -ArgumentList $ArgumentList
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (($job.State -eq 'Running' -or $sw.Elapsed.TotalSeconds -lt $WatchSeconds) -and $sw.Elapsed.TotalSeconds -lt 180) { Watch-Sockets }
    $r = Receive-Job $job -Wait; Remove-Job $job -Force; $r
}

# --- how the server was started: every argument must be one the launcher can produce ---------------
$vision = $false; $uiOff = $false; $uiPath = $null
foreach ($p in $procs) {
    $id = "pid $($p.Id)"
    $cmd = (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)").CommandLine
    if (-not $cmd) { Fail "$id command line cannot be read (started elevated or by another account?)"; continue }
    $argv = [OfflineCheck.Native]::Split($cmd)
    $flags = @{}; $unknown = @(); $badValue = @()
    for ($i = 1; $i -lt $argv.Count; $i++) {
        $k = Get-OfflineFlagKind $argv[$i]
        if (-not $k.Kind) { $unknown += $argv[$i]; continue }
        if ($k.Kind -in 'switch', 'launcher-switch') { $flags[$k.Flag] = @($flags[$k.Flag]) + $true; continue }
        if ($i + 1 -ge $argv.Count) { $badValue += "$($k.Flag) (no value)"; continue }
        $v = $argv[++$i]; $flags[$k.Flag] = @($flags[$k.Flag] | Where-Object { $null -ne $_ }) + $v
        $why = Test-OfflineValue $k.Kind $v; if ($why) { $badValue += "$($k.Flag) '$v' ($why)" }
    }
    if ($unknown) { Fail "$id has arguments the offline launcher never produces: $($unknown -join ' ')" } else { Pass "$id every argument is one the offline launcher can produce (no download, tunnel, proxy, tool, router or RPC flags)" }
    if ($badValue) { Fail "$id has unexpected values: $($badValue -join '; ')" }
    if ($flags['--offline']) { Pass "$id started with --offline (no model downloads)" } else { Fail "$id not started with --offline" }
    if ($flags['--host'] -and -not ($flags['--host'] | Where-Object { $_ -cne '127.0.0.1' })) { Pass "$id --host 127.0.0.1" } else { Fail "$id --host is '$($flags['--host'] -join ',')' (must be 127.0.0.1 only)" }
    if ($flags['--cors-origins'] -and -not ($flags['--cors-origins'] | Where-Object { $_ -cne 'localhost' })) { Pass "$id --cors-origins localhost (API calls from other websites are refused)" } else { Fail "$id --cors-origins is '$($flags['--cors-origins'] -join ',')' (must be localhost)" }
    foreach ($f in '-m', '--mmproj', '--path') { foreach ($v in @($flags[$f])) { if ($v -and ($v -match '\.\.' -or -not ($allowed | Where-Object { $v.StartsWith("$_\", [StringComparison]::OrdinalIgnoreCase) }))) { Fail "$id $f points outside this folder and your model folder: $v$(if ($f -ne '--path') { ' (if you chose that file, run this check with -ModelPath <file>)' })" } } }
    if ($flags['--mmproj']) { $vision = $true }
    if ($flags['--no-ui'] -or $flags['--no-webui']) { $uiOff = $true }
    if ($flags['--path']) { $uiPath = @($flags['--path'])[-1] }
    if ($flags['--api-key'] -and -not $ApiKey) { Note "$id uses an API key; run this check with -ApiKey <key> or the request tests below will fail with 401" }
    if (Test-Path (Join-Path (Split-Path $p.Path) 'llama-connect.exe')) { Fail "llama-connect.exe (remote tunnel helper) sits next to llama-server.exe; move it to the _disabled-offline folder" } else { Pass "remote tunnel helper (llama-connect.exe) is not next to the server" }

    $listen = @(Get-NetTCPConnection -OwningProcess $p.Id -State Listen -ErrorAction SilentlyContinue)
    foreach ($l in $listen) { if ($l.LocalAddress -match $isLocal) { Pass "listening on $($l.LocalAddress):$($l.LocalPort) (this PC only)" } else { Fail "listening on $($l.LocalAddress):$($l.LocalPort) - reachable from other machines" } }
    if (-not $listen) { Note "$id has no listening socket yet (still loading?)" }
}
$cfg = $OfflineConfigFiles | Where-Object { Test-Path -LiteralPath $_ }
if ($cfg) { Fail "llama.cpp config file present (settings outside the launcher): $($cfg -join ', ')" } else { Pass "no llama.cpp config.ini in %APPDATA% or %ProgramData%" }

# --- behaviour ------------------------------------------------------------------------------------
$r = Invoke-Watched { param($b, $h) try { $null = Invoke-RestMethod "$b/v1/chat/completions" -NoProxy -MaximumRedirection 0 -Headers $h -Method Post -ContentType 'application/json' -TimeoutSec 150 -Body '{"model":"qwen4-local","max_tokens":48,"messages":[{"role":"user","content":"Say hi."}]}'; 'ok' } catch { "error: $($_.Exception.Message)" } } @($base, $auth)
$answered = ($r -eq 'ok')
if ($answered) { Pass "test request answered by the local model" } else { Fail "test request failed: $r" }

if ($vision) {
    # With the image projector loaded, llama-server downloads http(s) picture links (--offline does not cover this).
    # The launcher points its HTTP client at a dead local proxy; confirm the attempt fails fast and never heads outside.
    foreach ($link in 'http://192.0.2.1/offline-check.png', 'https://192.0.2.1/offline-check.png') {
        $r = Invoke-Watched { param($b, $h, $link) $body = @{ model = 'qwen4-local'; max_tokens = 8; messages = @(@{ role = 'user'; content = @(@{ type = 'text'; text = 'x' }, @{ type = 'image_url'; image_url = @{ url = $link } }) }) } | ConvertTo-Json -Depth 8
            $t = [Diagnostics.Stopwatch]::StartNew(); $x = Invoke-WebRequest "$b/v1/chat/completions" -NoProxy -MaximumRedirection 0 -Headers $h -Method Post -ContentType 'application/json' -TimeoutSec 60 -Body $body -SkipHttpErrorCheck
            [pscustomobject]@{ Code = [int]$x.StatusCode; Seconds = [math]::Round($t.Elapsed.TotalSeconds, 1); Body = "$($x.Content)" } } @($base, $auth, $link)
        if ($r.Code -in 400, 500 -and $r.Body -match 'GET request|download|image|url' -and $r.Seconds -lt 10) { Pass "vision: picture link $link is not fetched (HTTP $($r.Code) after $($r.Seconds) s)" }
        else { Fail "vision: unexpected answer to picture link $link`: HTTP $($r.Code) after $($r.Seconds) s: $("$($r.Body)".Substring(0, [Math]::Min(120, "$($r.Body)".Length)))" }
    }
} else { Note "vision is off (no image projector loaded): picture links are rejected without any fetch. The picture-link test only runs when the server was started with -Vision." }

$out = @($seen.Keys | Where-Object { $_ -notlike 'UDP*' }); $udp = @($seen.Keys | Where-Object { $_ -like 'UDP*' })
if ($out) { Fail "server opened sockets to non-local addresses: $($out -join ', ')" }
elseif ($answered) { Pass "every server socket during the tests was local ($samples samples, a few per second)" }
else { Note "no non-local server sockets seen, but the test request did not run, so this proves little" }
if ($udp) { Fail "server holds UDP endpoints: $($udp -join ', ')" }

foreach ($probe in @(@{ u = '/v1/models'; n = 'API call from a foreign website (Origin: https://example.com)'; h = @{ Origin = 'https://example.com' } },
        @{ u = '/tools'; n = 'built-in tools endpoint'; h = @{} }, @{ u = '/cors-proxy?url=http://192.0.2.1/'; n = 'CORS/MCP proxy endpoint'; h = @{} })) {
    try { $x = Invoke-WebRequest "$base$($probe.u)" -NoProxy -MaximumRedirection 0 -Headers ($probe.h + $auth) -SkipHttpErrorCheck -TimeoutSec 10
        if ($x.StatusCode -in 403, 404) { Pass "$($probe.n) is refused (HTTP $($x.StatusCode))" } else { Fail "$($probe.n) returned HTTP $($x.StatusCode)" }
    } catch { Fail "$($probe.n): probe failed: $($_.Exception.Message)" }
}

# --- chat page: must be exactly the protected copy ----------------------------------------------------
if ($uiOff) { Pass "chat page is switched off (--no-ui)" }
else {
    try {
        $page = (Invoke-WebRequest "$base/" -NoProxy -MaximumRedirection 0 -TimeoutSec 10).Content
        $metas = [regex]::Matches($page, '<meta\s+http-equiv="Content-Security-Policy"\s+content="([^"]*)"\s*/?>')
        $noComments = [regex]::Replace($page, '(?s)<!--.*?-->', { param($m) ' ' * $m.Length })
        $firstActive = [regex]::Match($noComments, '<(script|link|style|img|iframe|body)\b', 'IgnoreCase')
        $headAt = [regex]::Match($noComments, '<head(\s[^>]*)?>', 'IgnoreCase')
        if ($metas.Count -eq 0) { Fail "chat page has no Content-Security-Policy: a picture link in a reply would be fetched from the internet. Do not chat in it; stop the server and start it with start-qwen4.ps1 (without -BuiltInUi)" }
        elseif ($metas.Count -ne 1 -or $metas[0].Groups[1].Value -cne $OfflineCsp) { Fail "chat page policy is not the expected one (rebuild with tools\build-offline-webui.ps1)" }
        elseif (-not $headAt.Success -or $noComments.Substring($metas[0].Index, 5) -ne '<meta' -or $metas[0].Index -lt $headAt.Index -or ($firstActive.Success -and $firstActive.Index -lt $metas[0].Index)) { Fail "chat page policy is commented out or not at the start of <head>" }
        else { Pass "chat page carries the expected policy, first thing in <head>" }
        if ($uiPath) { $want = if (Test-Path -LiteralPath "$uiPath.sha256") { (Get-Content -Raw -LiteralPath "$uiPath.sha256").Trim() }
            if ($want -and $want -eq (Get-OfflineFileHash $uiPath)) { Pass "chat page files in $uiPath match the recorded hash" } else { Fail "chat page files in $uiPath do not match $uiPath.sha256" } }
        else { Fail "chat page is not served from the protected copy (no --path)" }
        $swjs = "$((Invoke-WebRequest "$base/service-worker.js" -NoProxy -MaximumRedirection 0 -TimeoutSec 10 -SkipHttpErrorCheck).Content)"
        if ($swjs -match 'addAll|caches\.open') { Fail "chat page still ships a caching service worker; a browser could keep an old unprotected copy" }
    } catch { Fail "could not read the chat page: $($_.Exception.Message)" }
}
$ui = "$env:APPDATA\llama\ui.json"
if (Test-Path -LiteralPath $ui) { try { $s = Get-Content -Raw -LiteralPath $ui | ConvertFrom-Json; $set = @('customCss', 'systemMessage', 'customJson') | Where-Object { $s.$_ }; if ($set) { Note "saved chat page settings in $ui include: $($set -join ', ') (they apply in every browser that opens the page)" } } catch { Note "could not read $ui" } }

# --- optional OS-level block --------------------------------------------------------------------------
try {
    $exe = $procs[0].Path
    $blocked = @(Get-NetFirewallApplicationFilter -Program $exe -ErrorAction SilentlyContinue | Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.Enabled -eq 'True' -and $_.Direction -eq 'Outbound' -and $_.Action -eq 'Block' })
    $fwOff = @(Get-NetFirewallProfile -ErrorAction SilentlyContinue | Where-Object { -not $_.Enabled })
    if ($blocked -and -not $fwOff) { Pass "Windows Firewall blocks outbound traffic for $exe" }
    elseif ($blocked) { Note "a firewall block rule exists for llama-server.exe but a Windows Firewall profile is switched off" }
    else { Note "no Windows Firewall block rule for llama-server.exe. The checks above rely on llama.cpp's own settings; for an OS-level block run tools\firewall-block.ps1 in an administrator PowerShell." }
} catch { Note "could not read firewall rules: $($_.Exception.Message)" }

if ($fail) { Write-Host "`n$fail check(s) failed." -ForegroundColor Red; exit 1 } else { Write-Host "`nAll server-side offline checks passed." -ForegroundColor Green }
