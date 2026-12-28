# Security policy

## Supported versions

Only the latest release and `main` receive fixes.

## Reporting a vulnerability

Please report privately through
[GitHub private vulnerability reporting](https://github.com/Symbo-gif/qwen4-offline/security/advisories/new).
Do not open a public issue or discussion.

Include what you did, what happened, what you expected, and your llama.cpp build and model. This is a
spare-time project: expect a first answer within about a week.

## In scope

- Any way data leaves the PC in offline mode: from the server, the protected chat page or the chat window
- Getting a flag past the `-Extra` allowlist
- Another website or machine reaching the local API or chat page

## Known limits (documented, not vulnerabilities by themselves)

- Other programs running under your account can call the local API.
- A normal browser (not the one `chat-qwen4.ps1` opens) can still open links you click.
- Running `llama-server.exe` by hand bypasses every protection.
- The optional firewall script covers only the llama.cpp programs in the folder of `llama-server.exe` and its subfolders.
