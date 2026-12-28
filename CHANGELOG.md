# Changelog

All notable changes are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/),
and versions follow [Semantic Versioning](https://semver.org/).

## [0.1.1] - 2026-12-28

### Upgrading

- **Rebuild the protected chat page once** (`tools\build-offline-webui.ps1`): its integrity check now covers every file, so a copy built by 0.1.0 stays switched off.

### Fixed

- `offline-check` accepts a model given with `-ModelPath` or kept in a drive root.
- `firewall-block` only blocks llama.cpp programs, not every program in the server's folder.
- The smoke test uses the same Python lookup as the other scripts, including `QWEN4_PYTHON`.
- The shortcut no longer treats end of input as "yes", and asks before loading a second model.
- The launchers refuse to start when another program is already listening on their port.
- `Get-Help` now shows each script's help, with each description on the right parameter.
- The newest llama.cpp build is chosen by build number.
- Python installed with the Python install manager or from the Store is found.
- Running the tests no longer clears your `QWEN4_*` variables.

### Documentation

- Setup steps: disk space, requirements, the exact llama.cpp download and the image projector file.
- What the chat window blocks with Edge, and what `offline-check` does not check.

## [0.1.0] - 2026-12-27

First public release.

[0.1.1]: https://github.com/Symbo-gif/qwen4-offline/releases/tag/v0.1.1
[0.1.0]: https://github.com/Symbo-gif/qwen4-offline/releases/tag/v0.1.0
