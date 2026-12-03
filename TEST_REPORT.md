# Test report — TopikoBackup 1.1.0

**Result: 57/57 local assertions passed. Pre-release, not independently audited.**

The actual 1.0.2 ZIP installer was used as the development baseline. The new installer and both embedded Python runtimes were compiled; isolated test harnesses invoked the real functions without deploying accounts or services on the host. The five compression and safe staging restore tests used real GNU tar/compression utilities and real temporary files. The receiver tests exercised the actual socket protocol and archive commit in a temporary vault, substituting only the SSH account lookup/identity check (no real SSH session). Time, systemctl, Telegram delivery and selected configuration functions were mocked where necessary. The previous 1.0.2 updater's real local update function was exercised with both roles against temporary executable copies. This does not establish that the GitHub updater or service restart will work on every real machine.

## Executed assertions

| # | Check | Result |
|---:|---|---|
| 1 | Shell syntax | PASS |
| 2 | Both embedded runtimes compile | PASS |
| 3 | Version 1.1.0 | PASS |
| 4 | source help includes new command | PASS |
| 5 | destination help includes new command | PASS |
| 6 | Release executable validation | PASS |
| 7 | Hourly cron next occurrence | PASS |
| 8 | Every five calendar days cron | PASS |
| 9 | Day-of-month / weekday OR semantics | PASS |
| 10 | Impossible calendar schedule returns unknown | PASS |
| 11 | Legacy ping accepted | PASS |
| 12 | Extended ping accepted | PASS |
| 13 | Reject invalid monitoring interval | PASS |
| 14 | Reject invalid monitoring next_in | PASS |
| 15 | Reject invalid monitoring cron | PASS |
| 16 | Reject invalid monitoring state | PASS |
| 17 | Reject invalid monitoring release | PASS |
| 18 | Reject exec request | PASS |
| 19 | Reject delete request | PASS |
| 20 | Reject read request | PASS |
| 21 | Reject download request | PASS |
| 22 | Reject arbitrary field/path | PASS |
| 23 | First status stored | PASS |
| 24 | Five-day deadline from destination receipt clock | PASS |
| 25 | No repeated rapid writes | PASS |
| 26 | Failed run does not slide deadline | PASS |
| 27 | No missing-backup alert before grace | PASS |
| 28 | Missing backup after grace | PASS |
| 29 | Stale heartbeat detected, cause unknown | PASS |
| 30 | Schedule change resets expected deadline | PASS |
| 31 | Fresh inactive cron report triggers distinct alert | PASS |
| 32 | Intentional pause suppresses missing-backup and cron alerts | PASS |
| 33 | Pause does not suppress stale heartbeat | PASS |
| 34 | Legacy source fallback after configured interval plus grace | PASS |
| 35 | Local receiver legacy ping works | PASS |
| 36 | Local receiver acknowledges extended ping | PASS |
| 37 | Local receiver rejects unsupported command | PASS |
| 38 | Actual local upload receipt | PASS |
| 39 | Archive bytes and metadata preserved | PASS |
| 40 | Idempotent upload receipt | PASS |
| 41 | Reject corrupt payload without committing archive | PASS |
| 42 | New accepted archive advances anchor | PASS |
| 43 | Monitoring alerts deduplicated | PASS |
| 44 | Recovery message emitted on cleared issue | PASS |
| 45 | Telegram reuse skips reentering credentials after consent | PASS |
| 46 | Telegram reuse refusal permits new credentials | PASS |
| 47 | Independent systemd timer + service generated | PASS |
| 48 | Enable timer and kick on changes | PASS |
| 49 | Heartbeat units removed by stop helper | PASS |
| 50 | zstd archive and actual restore | PASS |
| 51 | gzip archive and actual restore | PASS |
| 52 | bzip2 archive and actual restore | PASS |
| 53 | xz archive and actual restore | PASS |
| 54 | none archive and actual restore | PASS |
| 55 | 1.0.2 source updater accepts 1.1.0, preserves previous bytes | PASS |
| 56 | 1.0.2 destination updater accepts 1.1.0, preserves previous bytes | PASS |
| 57 | 1.0.2 receiver accepts extended ping as legacy ping | PASS |

## Limits and required real-server validation

- This container has no running systemd, OpenSSH daemon, or ssh-keygen. Real SSH login-shell restrictions, peer identity, network timeout behavior, systemd timer activation/reboot, Cron execution, account creation/deletion, and live rollback/service restart were not validated here.
- Telegram API traffic was mocked. A real bot test must be performed on each server/profile that sends notifications.
- The maintainer must sign SHA256SUMS with the existing private key and publish the required assets. Signed GitHub download/installation was not tested against a published 1.1.0 release; no private key is in this package.
- Heartbeats are authenticated but source-reported; a compromised source can lie, deliberately pause, change the reported schedule or stop sending. They do not prove machine health. Destination monitoring is itself dependent on its own Cron, clock and availability. Calendar Cron estimates around DST or daemon-specific behavior may differ. Legacy sources use a configurable fallback; enabling alerts before first synchronization may produce fallback alerts. Set grace longer than a typical full backup and upload. A rapid configuration change inside the 15-second receiver limit is picked up by the next timer.
- The old archive and SSH upload protocol were retained. Broader distribution/SELinux, database dump and age-encryption integration, concurrent high-load stress, and independent security audit remain outstanding; the 57 checks are not a full security review.

## Recommended acceptance test on disposable machines

1. Independently back up current configuration, SSH keys and at least one tested archive. Update destination first, then each source using the signed release; verify version and receiver status. No uninstall.
2. Run `topiko-backup heartbeat --profile b1` and `systemctl status topiko-backup-heartbeat.timer --no-pager` on the source; on destination run `topiko-backup monitor-status b1`.
3. Set a test schedule on the source; confirm its change reaches the destination and an actual upload resets the deadline. Enable monitoring + Telegram in the destination configuration, and test the bot. Use a disposable profile for missed-deadline, independent Cron-stop, heartbeat-stop and recovery alerts; restore services promptly.
4. Verify backup SHA256, perform a real restore, and test that the restricted backup SSH key cannot open shell, forward ports, read or delete archives. Test mixed 1.0.2 / 1.1.0 upload, reboot, rollback and uninstall only on a test environment first.
