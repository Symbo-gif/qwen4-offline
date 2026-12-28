#Requires -Version 7.0
# Benchmark a running llama-server: memory snapshot + generation and prompt-processing speed.
param(
    [string]$Url = 'http://127.0.0.1:9931',
    [string]$Label = 'run',
    [int]$GenTokens = 300,
    [int]$Runs = 2
)
$ErrorActionPreference = 'Stop'
if ($Url -notmatch '^http://(127\.0\.0\.1|localhost)(:\d+)?/?$') { throw 'This helper only talks to the local server (http://127.0.0.1:<port>).' }
$Url = $Url.TrimEnd('/')
function Get-Mem {
    $p = Get-Process llama-server -ErrorAction SilentlyContinue | Select-Object -First 1
    $os = Get-CimInstance Win32_OperatingSystem
    $gpu = (nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader,nounits) -split ','
    [pscustomobject]@{
        ProcWS_GB   = if ($p) { [math]::Round($p.WorkingSet64 / 1GB, 2) } else { 0 }
        ProcPriv_GB = if ($p) { [math]::Round($p.PrivateMemorySize64 / 1GB, 2) } else { 0 }
        FreeRAM_GB  = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
        VRAM_used   = [int]$gpu[0]
        VRAM_total  = [int]$gpu[1]
    }
}

function Invoke-Chat([string]$Prompt, [int]$MaxTokens, [bool]$Think = $false) {
    $body = @{
        messages             = @(@{ role = 'user'; content = $Prompt })
        max_tokens           = $MaxTokens
        temperature          = 1.0
        top_p                = 0.95
        top_k                = 20
        cache_prompt         = $false
        chat_template_kwargs = @{ enable_thinking = $Think }
    } | ConvertTo-Json -Depth 6
    Invoke-RestMethod -NoProxy -MaximumRedirection 0 "$Url/v1/chat/completions" -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 1200
}

"=== $Label ==="
"before: " + (Get-Mem | ConvertTo-Json -Compress)

$gen = 'Write a detailed technical explanation of how a B-tree index works in a database, covering node splits, search, and range scans. Be thorough.'
for ($i = 1; $i -le $Runs; $i++) {
    $r = Invoke-Chat $gen $GenTokens
    $t = $r.timings
    "gen #{0}: {1,6:N1} tok/s generation ({2} tok) | prompt {3,7:N1} tok/s ({4} tok)" -f $i, $t.predicted_per_second, $t.predicted_n, $t.prompt_per_second, $t.prompt_n
}

# Prompt-processing test: a long, varied prompt (~3K tokens) so the n-gram table and prefill path are exercised.
$sb = [System.Text.StringBuilder]::new()
1..220 | ForEach-Object { [void]$sb.AppendLine("def handler_$_(request, ctx): return ctx.db.query('SELECT * FROM table_$_ WHERE id = ?', request.id + $($_ * 7919 % 1000))  # route $_ handles resource_$($_ * 31 % 977)") }
$long = "Here is a Python module:`n`n$($sb.ToString())`nIn one sentence, what does this module do?"
$r = Invoke-Chat $long 60
$t = $r.timings
"prefill: {0,7:N1} tok/s prompt processing ({1} tok) | {2,6:N1} tok/s generation ({3} tok)" -f $t.prompt_per_second, $t.prompt_n, $t.predicted_per_second, $t.predicted_n
"after:  " + (Get-Mem | ConvertTo-Json -Compress)
