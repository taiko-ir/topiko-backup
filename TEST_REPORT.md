# TopikoBackup v1.0.2 — local regression report

**Result: 30 local checks passed.** The list below records each check actually executed. These are not an independent security audit or an end-to-end production acceptance test.

Environment: isolated Linux container, Python 3, GNU tar and the five compression tools. OpenSSH server/client signing tools, running systemd and outbound GitHub/Telegram access were unavailable. Filesystem tests used temporary root-owned directories. No user server was accessed.

## Executed checks

- PASS — POSIX shell syntax
- PASS — Unified CLI version
- PASS — General CLI help
- PASS — Source role help
- PASS — Destination role help
- PASS — Role selection cancellation
- PASS — No role setup required
- PASS — client unified parser/embedded runtime
- PASS — client v1.0.1 local updater accepts new unified artifact
- PASS — client default N and zero
- PASS — client Telegram getMe, Start prompt, send and cancel (mock)
- PASS — client key bootstrap rejects mismatches and caches verified key (mock)
- PASS — client verified local update/previous executable preservation
- PASS — server unified parser/embedded runtime
- PASS — server v1.0.1 local updater accepts new unified artifact
- PASS — server default N and zero
- PASS — server Telegram getMe, Start prompt, send and cancel (mock)
- PASS — server key bootstrap rejects mismatches and caches verified key (mock)
- PASS — server verified local update/previous executable preservation
- PASS — Archive and extract round-trip zstd
- PASS — Archive and extract round-trip gzip
- PASS — Archive and extract round-trip bzip2
- PASS — Archive and extract round-trip xz
- PASS — Archive and extract round-trip none
- PASS — Source full uninstall preserves local/pending archives and removes config
- PASS — Destination uninstall preserves vault archive and metadata; OS services/accounts mocked
- PASS — Non-root administrative role dispatch rejected
- PASS — Existing destination role migration, persisted role and common command alias (isolated paths)
- PASS — TTY success/failure/warning colors and NO_COLOR, public-key stdout uncolored
- PASS — Local Unix-socket receiver: commit SHA256, duplicate receipt, reject corruption/delete (identity mocked)

## Remaining deployment tests

- On two disposable Linux servers: clean installation in both roles, exact key exchange, restricted SSH handshake, real archive transfer and restore, negative shell/SFTP/forwarding/deletion tests.
- Cron after reboot and interval/custom cron behavior; per-source/profiles enable and disable with multiple registrations.
- Destination service setup/restart, legacy local update on a running receiver and rollback, SSH config validation/reload, managed account/group deletion and actual full uninstall/reinstall on a disposable host.
- Telegram getMe and real test delivery in private chat/group/channel; network/API errors.
- Release signature generation and verification using actual OpenSSH, pinned maintainer key bootstrap from the published GitHub asset, a later signed update and rejection of a real tampered signature. The package does not include the maintainer private key or a signature.
- Quota/retention under load, concurrent operations, package support across distributions, SELinux, live databases and age encryption.

The local updater syntax and checksum validation was executed against both actual v1.0.1 runtime implementations; actual systemd restart was not executed. Telegram and key-fetch tests used mocks, and the Unix socket test bypassed the production SSH peer identity lookup to exercise the receiver protocol. Destination uninstall simulated systemd/account cleanup and used real temporary archive/config files. Do not treat this report as evidence of real SSH security, real Telegram delivery, or production-ready uninstall.
