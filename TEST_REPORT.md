# Test report — 1.0.1

Status: release candidate, not independently audited. The maintainer reported a successful backup on real source/destination servers using version 1.0.0. That report does not verify 1.0.1.

## Local regression checks

Environment: isolated Debian 13 container, Python 3.13, GNU tar and compression utilities. Both shell scripts passed `sh -n`, embedded Python compilation, `--version` and `--help`. A separate regression harness ran the following 30 checks. All passed in the final run.

| Test | Result |
|---|---|
| Source Enter defaults (N, Y, 0, 22) and required input | PASS |
| Destination Enter defaults (N, Y, 0, 22) and required input | PASS |
| Numeric cron validation and invalid expression rejection | PASS |
| ED25519 public key parsing, fingerprint, type rejection and private-file mode (test keygen stand-in) | PASS |
| Actual ZSTD archive, exclusion and verification | PASS |
| Actual GZIP archive, exclusion and verification | PASS |
| Actual BZIP2 archive, exclusion and verification | PASS |
| Actual XZ archive, exclusion and verification | PASS |
| Actual uncompressed TAR archive, exclusion and verification | PASS |
| Local receiver socket transfer, short filename, metadata, root-only modes and SHA256 receipt (mocked peer authorization) | PASS |
| Same-job idempotent retry | PASS |
| Same-job modified data rejected | PASS |
| Corrupt upload rejected without publication | PASS |
| Unsupported deletion request rejected | PASS |
| Quota rejection preserves existing backup | PASS |
| Mixed legacy/new archive listing and verification | PASS |
| New-name export and actual safe staging restore | PASS |
| Missing metadata fails closed | PASS |
| Mixed-format retention preserves newest | PASS |
| Retention removes old short archive and sidecar | PASS |
| Source signed-manifest flow, missing trust and tamper rejection (test keygen stand-in) | PASS |
| Destination signed-manifest flow, missing trust and tamper rejection (test keygen stand-in) | PASS |
| Wrong signing key rejected (test keygen stand-in) | PASS |
| Release selection, preview flag, daily cache (mocked GitHub API) | PASS |
| Source upgrade using original 1.0.0 updater | PASS |
| Source rejects bad hash, wrong role, same version | PASS |
| Destination upgrade using original 1.0.0 updater | PASS |
| Destination rejects bad hash, wrong role, same version | PASS |
| GitHub signed update flow, explicit approval, local executable installation and rollback (mock downloads and test keygen stand-in) | PASS |
| Destination rollback to 1.0.0 converts short name to legacy name (mocked systemctl) | PASS |

**30/30 checks passed within the stated test boundaries.** The receiver used real local socket transfers but mocked peer/account authorization; this does not retest SSH access control or the real account identity checks. Because OpenSSH was unavailable and package installation failed due to network resolution, the signature tests used a test-only subprocess stand-in backed by real Ed25519 cryptography. This tests the application's verification/failure flow, not actual OpenSSH `ssh-keygen -Y` invocation or SSHSIG interoperability. The GitHub API/downloads and systemd service operations were mocked. No test key or stand-in is included in the release.

## Deployment tests still required

- Fresh interactive setup across two real servers: package installation, defaults, TAB completion, source key registration, pinned destination fingerprint and actual SSH transfers.
- Upgrade a real 1.0.0 installation: verify existing profiles, keys, vault files, cron, and old-format backup checksums; confirm a new short-name backup and restore.
- Run all negative SSH tests from README, including real authorization and forwarding denial; verify receiver systemd restart and cron behavior after reboot. Test actual 1.0.1 rollback with a test vault, including conversion of new names and receiver startup.
- Use the maintainer's own signing key and real `ssh-keygen -Y sign/verify` to publish a signed test release, then test detection, signature verification, refusal of modified assets and explicit installation on a disposable server. No real signed release is included in this package.
- Revalidate optional age, MySQL/MariaDB, PostgreSQL, SQLite, Telegram, rate limiting, live network interruption, large archives, concurrent sources, distribution variants and SELinux/PAM behavior.

Maintain independent backups and administrator console access before deploying. Local checks are not a security audit or production readiness certification.
