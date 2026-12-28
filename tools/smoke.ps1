#Requires -Version 7.0
# Functional smoke test for a running llama-server: thinking, tool calling (incl. round trip), Anthropic endpoint.
param([string]$Url = 'http://127.0.0.1:9931')
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\paths.ps1"
if ($Url -notmatch '^http://(127\.0\.0\.1|localhost)(:\d+)?/?$') { throw 'This helper only talks to the local server (http://127.0.0.1:<port>).' }
$Url = $Url.TrimEnd('/')
function Post($path, $obj, $headers = @{}) {
    Invoke-RestMethod -NoProxy -MaximumRedirection 0 "$Url$path" -Method Post -ContentType 'application/json; charset=utf-8' -Headers $headers `
        -Body ([Text.Encoding]::UTF8.GetBytes(($obj | ConvertTo-Json -Depth 12))) -TimeoutSec 900
}
function Show($name, $ok, $detail) { "{0} {1} -- {2}" -f $(if ($ok) { '[PASS]' } else { '[FAIL]' }), $name, $detail }

# 0. server props
try {
    $props = Invoke-RestMethod -NoProxy -MaximumRedirection 0 "$Url/props" -TimeoutSec 20
    "props: n_ctx=$($props.default_generation_settings.n_ctx) model=$($props.model_alias) caps=$($props.chat_template_caps | ConvertTo-Json -Compress)"
} catch { "props failed: $($_.Exception.Message)" }

# 1. thinking on (default)
try {
    $r = Post '/v1/chat/completions' @{ messages = @(@{ role = 'user'; content = 'A farmer has 17 sheep. All but 9 run away. How many are left? Answer with just the number.' }); max_tokens = 2000 }
    $m = $r.choices[0].message
    Show 'thinking on' ($m.reasoning_content.Length -gt 0 -and $m.content -match '9') "reasoning=$($m.reasoning_content.Length) chars, answer='$($m.content.Trim())', $([math]::Round($r.timings.predicted_per_second,1)) tok/s"
} catch { Show 'thinking on' $false $_.Exception.Message }

# 2. thinking off via chat_template_kwargs
try {
    $r = Post '/v1/chat/completions' @{ messages = @(@{ role = 'user'; content = 'Reply with exactly: pong' }); max_tokens = 50; chat_template_kwargs = @{ enable_thinking = $false } }
    $m = $r.choices[0].message
    Show 'thinking off' (-not $m.reasoning_content -and $m.content -match 'pong') "reasoning=$("$($m.reasoning_content)".Length) chars, content='$($m.content.Trim())'"
} catch { Show 'thinking off' $false $_.Exception.Message }

# 3. tool call with arguments + zero-argument tool, then round trip with tool results
$tools = @(
    @{ type = 'function'; function = @{ name = 'read_file'; description = 'Read a text file from the workspace'; parameters = @{ type = 'object'; properties = @{ path = @{ type = 'string'; description = 'Relative file path' }; max_lines = @{ type = 'integer' } }; required = @('path') } } },
    @{ type = 'function'; function = @{ name = 'list_open_files'; description = 'List the files currently open in the editor'; parameters = @{ type = 'object'; properties = @{} } } }
)
try {
    $msgs = @(@{ role = 'system'; content = 'You are a coding agent. Use tools to inspect the workspace before answering.' },
        @{ role = 'user'; content = 'First list the open files, then read src/app.py (first 40 lines). Call both tools now.' })
    $r = Post '/v1/chat/completions' @{ messages = $msgs; tools = $tools; max_tokens = 3000 }
    $m = $r.choices[0].message
    $calls = @($m.tool_calls)
    $names = ($calls | ForEach-Object { "$($_.function.name)($($_.function.arguments))" }) -join ' ; '
    $argsOk = $true; foreach ($c in $calls) { try { $null = $c.function.arguments | ConvertFrom-Json } catch { $argsOk = $false } }
    Show 'tool calls parsed' ($calls.Count -ge 1 -and $argsOk) "finish=$($r.choices[0].finish_reason) calls: $names"

    # round trip: send the assistant turn back verbatim (incl. reasoning_content) plus tool results
    $assistant = @{ role = 'assistant'; content = "$($m.content)"; tool_calls = $calls }
    if ($m.reasoning_content) { $assistant.reasoning_content = $m.reasoning_content }
    $msgs2 = $msgs + @($assistant)
    foreach ($c in $calls) {
        $res = if ($c.function.name -eq 'list_open_files') { '["src/app.py","README.md"]' } else { "import flask`napp = flask.Flask(__name__)`n`n@app.route('/health')`ndef health():`n    return 'ok'" }
        $msgs2 += @{ role = 'tool'; tool_call_id = $c.id; content = $res }
    }
    $r2 = Post '/v1/chat/completions' @{ messages = $msgs2; tools = $tools; max_tokens = 3000 }
    $m2 = $r2.choices[0].message
    $c2 = @($m2.tool_calls | Where-Object { $_ })
    Show 'tool round trip' ($r2.choices[0].finish_reason -in 'stop', 'tool_calls') "finish=$($r2.choices[0].finish_reason), cached prompt tokens=$($r2.timings.cache_n)/$($r2.timings.cache_n + $r2.timings.prompt_n), next: $(if ($c2.Count) { ($c2 | ForEach-Object { "$($_.function.name)($($_.function.arguments))" }) -join ' ; ' } else { $m2.content.Trim().Substring(0, [Math]::Min(160, $m2.content.Trim().Length)) })"
} catch { Show 'tool calling' $false "$($_.Exception.Message) $($_.ErrorDetails.Message)" }

# 4. Anthropic-compatible endpoint
try {
    $r = Post '/v1/messages' @{ model = 'qwen4-local'; max_tokens = 1500; messages = @(@{ role = 'user'; content = 'Say hello in five words or fewer.' }) } @{ 'anthropic-version' = '2023-06-01'; 'x-api-key' = 'none' }
    $text = ($r.content | Where-Object type -eq 'text' | ForEach-Object text) -join ''
    Show '/v1/messages' ($text.Length -gt 0) "stop_reason=$($r.stop_reason) text='$($text.Trim())' blocks=$(($r.content | ForEach-Object type) -join ',')"
} catch { Show '/v1/messages' $false "$($_.Exception.Message) $($_.ErrorDetails.Message)" }

# 5. a small coding task, checked by actually running the result
try {
    $r = Post '/v1/chat/completions' @{ messages = @(@{ role = 'user'; content = 'Write a Python function `merge_intervals(intervals)` that merges overlapping closed intervals given as a list of [start, end] lists and returns them sorted. Output only one python code block, no explanation.' }); max_tokens = 6000 }
    $code = $r.choices[0].message.content
    if ($code -match '(?s)```(?:python)?\s*(.*?)```') { $code = $Matches[1] }
    # only run generated code that is a plain pure function (no imports, I/O, eval or dunder access)
    if (($code -replace '__name__|__main__', '') -match '(?m)\b(import|open|exec|eval|compile|input|globals|getattr|subprocess|os\.|sys\.)\b|__') { throw "generated code uses disallowed constructs; not executed:`n$code" }
    $test = $code + "`nassert merge_intervals([[1,3],[2,6],[8,10],[15,18]]) == [[1,6],[8,10],[15,18]]`nassert merge_intervals([[1,4],[4,5]]) == [[1,5]]`nassert merge_intervals([]) == []`nassert merge_intervals([[5,7],[1,2]]) == [[1,2],[5,7]]`nprint('tests ok')"
    $python = Resolve-QwenPython
    $tmp = Join-Path $env:TEMP "qwen4_smoke_$PID.py"; Set-Content -Path $tmp -Value $test -Encoding utf8
    $out = & $python -I $tmp 2>&1 | Out-String; Remove-Item $tmp -Force
    Show 'coding task' ($out -match 'tests ok') "$($r.usage.completion_tokens) tokens at $([math]::Round($r.timings.predicted_per_second,1)) tok/s; run: $($out.Trim().Split("`n")[-1])"
} catch { Show 'coding task' $false $_.Exception.Message }
