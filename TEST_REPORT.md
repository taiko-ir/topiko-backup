# Test report — TopikoBackup 1.2.0

**Result: 82/82 local assertions passed. Pre-release, not independently audited.**

Baseline: the supplied v1.1.0 ZIP. The installer SHA256 was `ba588a0d85dd7ad3043e20f8aaa526385a2cf5ca06aa5aa70a8d106e7b81dbeb`, matching the previously published digest. The new installer and both embedded runtimes were compiled. Tests ran real functions in isolated temporary directories. The local receiver used Unix socket pairs with authenticated identity lookup/checks substituted; actual OpenSSH login-shell/account enforcement was not exercised. Five real archives were created and restored using GNU tar/compression utilities. Setup prompts, network responses, system service status and Telegram delivery were mocked where indicated. Both old local updater implementations accepted the new executable in isolated copies.

## Executed assertions

| # | Check | Result |
|---:|---|---|
| 1 | POSIX shell syntax | PASS |
| 2 | Both embedded runtimes compile and load | PASS |
| 3 | CLI version 1.2.0 | PASS |
| 4 | source CLI help retains status and update commands | PASS |
| 5 | destination CLI help retains status and update commands | PASS |
| 6 | source release validation | PASS |
| 7 | source size 0 | PASS |
| 8 | source size 512 | PASS |
| 9 | source size 179200 | PASS |
| 10 | source size 478748 | PASS |
| 11 | source size 1048576 | PASS |
| 12 | source size 3221225472 | PASS |
| 13 | source size 2199023255552 | PASS |
| 14 | source size None | PASS |
| 15 | source Tehran time conversion | PASS |
| 16 | source UTC internal state | PASS |
| 17 | source Telegram format | PASS |
| 18 | source key stays one unmodified line | PASS |
| 19 | destination release validation | PASS |
| 20 | destination size 0 | PASS |
| 21 | destination size 512 | PASS |
| 22 | destination size 179200 | PASS |
| 23 | destination size 478748 | PASS |
| 24 | destination size 1048576 | PASS |
| 25 | destination size 3221225472 | PASS |
| 26 | destination size 2199023255552 | PASS |
| 27 | destination size None | PASS |
| 28 | destination Tehran time conversion | PASS |
| 29 | destination UTC internal state | PASS |
| 30 | destination Telegram format | PASS |
| 31 | destination key stays one unmodified line | PASS |
| 32 | Legacy ping accepted | PASS |
| 33 | Stats ping accepted | PASS |
| 34 | Reject request {'op': 'ping', 'version': 1, 'stats': True, 'source': 'b2'} | PASS |
| 35 | Reject request {'op': 'ping', 'version': 1, 'stats': True, 'path': '/backups'} | PASS |
| 36 | Reject request {'op': 'ping', 'version': 1, 'stats': False} | PASS |
| 37 | Reject request {'op': 'ping', 'version': 1, 'stats': 1} | PASS |
| 38 | Reject request {'op': 'read', 'version': 1, 'stats': True} | PASS |
| 39 | Reject request {'op': 'delete', 'version': 1, 'stats': True} | PASS |
| 40 | Reject request {'op': 'exec', 'version': 1, 'stats': True} | PASS |
| 41 | Reject request {'op': 'download', 'version': 1, 'stats': True} | PASS |
| 42 | Heartbeat accepted by v1.1.0 receiver | PASS |
| 43 | Rate limit default unchanged | PASS |
| 44 | Grace default remains 60 minutes | PASS |
| 45 | Empty stats return zero, not unknown | PASS |
| 46 | Actual local receiver commit | PASS |
| 47 | Idempotent receipt retained | PASS |
| 48 | Stats report archive count and exact bytes | PASS |
| 49 | Second identity upload | PASS |
| 50 | Second identity stats only its archive | PASS |
| 51 | First identity cannot see second archive | PASS |
| 52 | Cross-source stats field rejected | PASS |
| 53 | Rate limit still rejects immediate new archive | PASS |
| 54 | Receiver failure retained independently of last success | PASS |
| 55 | Destination one row per source | PASS |
| 56 | Destination detailed status includes sizes and failed result | PASS |
| 57 | Corrupt archive rejected | PASS |
| 58 | Corrupt upload does not increase count | PASS |
| 59 | No missing alert before one hour grace | PASS |
| 60 | First alert after one hour grace | PASS |
| 61 | No duplicate before 24 hours | PASS |
| 62 | Second alert at 24 hours | PASS |
| 63 | Setup no key confirmation cancels without schedule or backup | PASS |
| 64 | Failed SSH test cannot offer first backup | PASS |
| 65 | Wrong registered identity blocks setup | PASS |
| 66 | Retry then confirm schedule then first backup | PASS |
| 67 | Source accepts matching bounded stats | PASS |
| 68 | Source rejects stats from mismatched identity | PASS |
| 69 | Old destination unsupported stats fallback | PASS |
| 70 | Source compact summary one row each, unknown not zero | PASS |
| 71 | Source detailed status separates latest archive and result | PASS |
| 72 | source v1.1.0 local updater accepts new script | PASS |
| 73 | destination v1.1.0 local updater accepts new script | PASS |
| 74 | zstd real archive and safe staged restore | PASS |
| 75 | gzip real archive and safe staged restore | PASS |
| 76 | bzip2 real archive and safe staged restore | PASS |
| 77 | xz real archive and safe staged restore | PASS |
| 78 | none real archive and safe staged restore | PASS |
| 79 | source actual log uses local UTC offset | PASS |
| 80 | source historical log display converts UTC | PASS |
| 81 | destination actual log uses local UTC offset | PASS |
| 82 | destination historical log display converts UTC | PASS |

## Limits and acceptance tests

- No live SSH connection, systemd receiver restart, Cron/reboot, or actual Telegram delivery was validated in this environment. No GitHub signing key or credentials were used. A live signed GitHub upgrade is required.
- Source-side statistics require a v1.2.0 destination. Older, busy or unreachable destinations may display unknown/partial; the legacy upload and heartbeat request forms remain unchanged. The new ping extension exposes only aggregate count, bytes and last archive timestamp of the authenticated source; isolation was tested with substituted peer identities, not actual SSH accounts.
- Receiver result covers authenticated upload attempts only; failures before reaching the receiver cannot be independently observed there. Source-reported heartbeat information may be stale or untrustworthy.
- Existing rate limits, retries, retention and monitoring thresholds are preserved. The 60-minute grace and 24-hour reminder were tested with a mocked clock and notification delivery. Existing custom settings are not reset. No security audit, high-load, cross-distribution or live database/age integration is claimed.
- Before production deployment: independently preserve config/keys and a tested archive; update destination then sources; test restricted SSH authentication, registration retry, source and destination status (including multiple profiles), actual upload/restore, Telegram delivery, monitoring and rollback on test servers.
- The release is unsigned until the maintainer signs the manifest using the existing Topiko release-signing key.
