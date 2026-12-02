# Test report — 1.0.0

Environment: isolated Debian 13 container; Python 3.13, GNU tar and installed compression utilities. Shell syntax and embedded Python compilation passed. Both CLI `--help` and `--version` ran successfully. No live OpenSSH server or running systemd/cron was available.

## Executed local tests

| Test | Result |
|---|---|
| Input validation / cron injection / ED25519 fingerprint | PASS |
| Archive zstd + excludes + verification + safe restore | PASS |
| Archive gzip + excludes + verification | PASS |
| Archive bzip2 + excludes + verification | PASS |
| Archive xz + excludes + verification | PASS |
| Archive none + excludes + verification | PASS |
| SQLite consistent snapshot and archived dump | PASS |
| Pending backup retained after simulated outage; success moves to local retention | PASS |
| Receiver ping with actual unprivileged SO_PEERCRED identity | PASS |
| Receiver commit: SHA256, root ownership, private file | PASS |
| Idempotent retry: same job does not duplicate or overwrite | PASS |
| Same job with modified hash rejected | PASS |
| Upload rate limit | PASS |
| Corrupt upload rejected, partial removed, previous backup retained | PASS |
| Interrupted upload rejected; no valid backup published | PASS |
| Delete request, path traversal and oversized upload rejected | PASS |
| Unregistered OS user rejected | PASS |
| Upload UID cannot read or delete protected backup | PASS |
| Quota rejection leaves old backup intact | PASS |
| Retention count+age, protected window, latest backup preserved | PASS |
| Restricted login-shell rejects arbitrary commands | PASS |

**21/21 local functional tests passed.**

The receiver tests used a real Unix-domain socket with a separate unprivileged process and kernel `SO_PEERCRED` identity. The pending-upload test used a simulated network outage; the login-shell test invoked the generated script as an unprivileged user. These are not end-to-end SSH tests.

## Not yet verified

- SSH daemon configuration syntax/effective Match block and reload/rollback on an actual target, host-key pinning and authentication, SFTP/SCP/forwarding denial over a network.
- Real systemd receiver and cron lifecycle, reboot recovery, package installation and all intended distribution variants (including SELinux/PAM behavior).
- age encryption/decryption, MySQL/MariaDB and PostgreSQL integrations, Telegram delivery, real network retry and bandwidth throttling, very large/concurrent transfers, long-running operational and adversarial security tests.
- Noninteractive installation, interactive TAB completion on supported distros, release update rollback in a real installation.

No claim of a completed independent security audit or production readiness is made. Follow the live tests and recovery instructions in README before using this for production.
