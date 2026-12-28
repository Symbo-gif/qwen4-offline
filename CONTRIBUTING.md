# Contributing

Thanks for helping. Bug reports, fixes, documentation and reports from other hardware are all welcome.

## Where to start

- **Question or idea:** open a [discussion](https://github.com/Symbo-gif/qwen4-offline/discussions).
- **Bug:** open an [issue](https://github.com/Symbo-gif/qwen4-offline/issues/new/choose).
- **Security problem:** do **not** open an issue; see [SECURITY.md](SECURITY.md).

## Working on the code

You need Windows and [PowerShell 7.3](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) or newer.
The tests need no model and no GPU:

```powershell
.\tests\Test-Launchers.ps1
```

`.\start-qwen4.ps1 -DryRun` checks the files and settings and prints the command line without starting anything
(it does not check that the port is free).

## Pull requests

1. Fork, branch from `main`, keep the change focused.
2. Add or update a test when behaviour changes.
3. Run the tests above; CI runs them again on Windows.
4. Say in the description what you tried it on (GPU, RAM, llama.cpp build, model and quantisation).

## Ground rules

- Nothing may make the offline mode contact anything but this PC.
- `-Extra` stays an allowlist.
- Never commit models, llama.cpp binaries, logs, chat profiles, API keys or other secrets.
- Standard library only for Python; no new dependencies without discussing it first.
- Keep claims in the docs honest: say what was measured or tested, and what was not.

By contributing you agree that your work is released under the [MIT License](LICENSE).
