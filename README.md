<p align="center"><img src="assets/icon.png" width="96" alt=""></p>

<h1 align="center">qwen4-offline</h1>

<p align="center">Run Qwen4-35B-A3B on your own PC, with nothing leaving it.</p>

<p align="center">
  <a href="https://github.com/Symbo-gif/qwen4-offline/actions/workflows/ci.yml"><img src="https://github.com/Symbo-gif/qwen4-offline/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/platform-Windows-0078D4.svg" alt="Windows">
  <img src="https://img.shields.io/badge/PowerShell-7.3%2B-5391FE.svg" alt="PowerShell 7.3+">
</p>

## What you get

- A launcher that splits a 35B mixture-of-experts model across an 8 GB GPU and system RAM
- A server that listens on `127.0.0.1` only and cannot download anything
- A protected copy of llama.cpp's chat page that cannot load pictures or scripts from the internet
- A chat window with its own browser profile whose pages cannot reach the internet (use Chrome: with Edge,
  the browser itself was seen connecting to Microsoft)
- A script that checks the running server's offline settings and prints PASS, FAIL or NOTE lines (it does not
  check the browser window)
- An optional Windows Firewall rule

> [!NOTE]
> The model tested here is a community **uncensored** build: it has no refusals trained into it. Treat
> what it writes, and what it is allowed to do, accordingly. Other Qwen4-35B-A3B GGUF files should work
> but have not been tried.

## Requirements

- Windows 10 or 11 with [PowerShell 7.3+](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows)
- NVIDIA GPU with 8 GB of VRAM and 32 GB of RAM (tested: RTX 4060 8 GB)
- About 45 GB of free disk space on an SSD for the IQ4_XS model (50 GB for Q4_K_P)
- [llama.cpp](https://github.com/ggml-org/llama.cpp/releases/tag/b13728), Windows x64 CUDA build (tested: **b13728**; the launcher uses `--moe-cache-mib`, a build without that flag will not work)
- A Qwen4-35B-A3B GGUF (tested: [this build](https://huggingface.co/HauhauCS/Qwen4-35B-A3B-Uncensored-HauhauCS-Aggressive), IQ4_XS and Q4_K_P)
- Chrome (preferred) or Edge for the chat window
- Python 3.12+ (only for `tools\smoke.ps1`)
- [Git](https://git-scm.com/download/win), or download the repository as a ZIP from its **Code** button on GitHub

## Setup

```powershell
git clone https://github.com/Symbo-gif/qwen4-offline
cd qwen4-offline
```

1. **llama.cpp:** from [release b13728](https://github.com/ggml-org/llama.cpp/releases/tag/b13728) download
   `llama-b13728-bin-win-cuda-12.4-x64.zip` and `cudart-llama-bin-win-cuda-12.4-x64.zip` (the tested pair),
   and unpack both into `llama.cpp\b13728\` (name the folder after the build).
2. **Model:** put the `.gguf` file anywhere under `models\`. To use `-Vision`, also download
   `mmproj-Qwen4-35B-A3B-Uncensored-HauhauCS-Aggressive-f16.gguf` (about 0.9 GB) from the
   [model page](https://huggingface.co/HauhauCS/Qwen4-35B-A3B-Uncensored-HauhauCS-Aggressive) and put it in the same folder as the model.

Keep them elsewhere instead by setting `QWEN4_LLAMA_SERVER` and `QWEN4_MODEL` to their full paths.
The folder that holds `llama-server.exe` (also one found on PATH) must still be named after the build,
for example `b13728`, or the chat page stays off.
If you downloaded this repository as a ZIP, run `Get-ChildItem -Recurse *.ps1 | Unblock-File` once.

3. **Set the remote tunnel helper aside:** move `llama-connect.exe`, if your build has it, out of the
   llama.cpp folder into a subfolder such as `_disabled-offline`.
4. **Check, then build the protected chat page** (once per llama.cpp build):

```powershell
.\start-qwen4.ps1 -DryRun
```

```powershell
.\start-qwen4.ps1 -BuiltInUi
```

In a second window, while that server runs (do not chat in the unprotected page):

```powershell
.\tools\build-offline-webui.ps1
```

Stop the first server with Ctrl+C. Without this step everything works except the chat page.
If you built the page with an earlier version of these scripts, build it once more.

5. Optional desktop shortcut:

```powershell
.\install-shortcut.ps1
```

## Use

| What | Command |
|---|---|
| Start the model and open the chat | the **Qwen4 Offline** shortcut, or `.\qwen4-shortcut.ps1` |
| Start the model only | `.\start-qwen4.ps1` (`-Vision` to accept pictures) |
| Open the chat window | `.\chat-qwen4.ps1` |
| Verify the running server | `.\tools\offline-check.ps1` (add `-ModelPath <file>` if you started it with that) |
| Block llama.cpp in the firewall (administrator) | `.\tools\firewall-block.ps1` |
| Benchmark / smoke test | `.\tools\bench.ps1`, `.\tools\smoke.ps1` |

API for other programs on this PC: `http://127.0.0.1:9931/v1` (OpenAI style) and
`http://127.0.0.1:9931/v1/messages` (Anthropic style), model name `qwen4-local`.

## What keeps it offline

1. **Listens on this PC only.** Other machines cannot connect.
2. **Other websites cannot call the API.** A request carrying another site's origin gets HTTP 403.
3. **No downloads.** `--offline` stops model downloads. It does not cover picture links, so the server's
   HTTP client is also pointed at `127.0.0.1:9`, where nothing listens.
4. **Only tuning flags.** `-Extra` accepts a fixed list and checks each value.
5. **No outside settings.** llama.cpp's environment variables are cleared, and the launcher refuses to
   start if a llama.cpp `config.ini` exists.
6. **Protected chat page** with a Content-Security-Policy; if the copy is missing or altered, the page is
   switched off.
7. **Locked-down chat window:** its own browser profile, a dead proxy for everything but `127.0.0.1`,
   no host name lookups, no direct WebRTC.

## Limits

- Built to work with the network unplugged, but that has **not** been tried. To try it: disable the
  network adapter, start the model, run `offline-check.ps1`, chat.
- The chat window settings were checked with Chrome 159. Browser switches change between versions.
- The firewall script has not been run by the author.
- This is about the model, not your whole PC: Windows and other apps still use the internet.

## Performance

Measured on an RTX 4060 8 GB with 32 GB of RAM, build b13728, IQ4_XS, 64K context:

| | |
|---|---|
| Generation | about 31 tokens/s with a 1 GB GPU expert cache, 37 with 2 GB |
| Prompt reading | about 950 tokens/s |

The attention layers run on the GPU and the MoE experts stay in system RAM. Your numbers will differ.

## Help and contributing

[Wiki](https://github.com/Symbo-gif/qwen4-offline/wiki) · [Discussions](https://github.com/Symbo-gif/qwen4-offline/discussions) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Changelog](CHANGELOG.md)

## Related projects

- [qwen4-tools-web](https://github.com/Symbo-gif/qwen4-tools-web): The model with coding tools and web access
- [claude-qwen4](https://github.com/Symbo-gif/claude-qwen4): Claude Code plans and reviews, the local model writes the code

## License and trademarks

[MIT](LICENSE). The model, llama.cpp and other software you download have their own licenses.

This is an independent community project. It is not affiliated with or endorsed by Alibaba (Qwen), ggml-org (llama.cpp) or the model publisher. Product names
are used only to say what works together.
