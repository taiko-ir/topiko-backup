# TopikoBackup

[English](README.md) | [فارسی](README.fa.md)

![Version](https://img.shields.io/badge/version-1.0.1-11CE98) ![License](https://img.shields.io/badge/license-MIT-blue) ![Platform](https://img.shields.io/badge/platform-Linux-lightgrey)

**Secure Linux Backup Manager** — Simple to use. Secure by default.

TopikoBackup is a lightweight, self-hosted **push backup** manager for Linux. It uses two self-contained executable shell scripts (with an embedded Python 3 standard-library runtime), GNU tar, OpenSSH and cron. No Docker, web panel or application database is required.

> **Version 1.0.1 — unaudited release candidate.** The maintainer reported a successful real-server backup on 1.0.0; this release has local regression tests, not a full live SSH/systemd/cron or independent security audit. See [TEST_REPORT.md](TEST_REPORT.md). Do not use this as your only backup.

## Features

- Normal and Advanced interactive setup; press Enter for the displayed default.
- TAB completion for paths; multiple paths, exclusions, profiles and destinations.
- Full TAR snapshots, Zstandard by default; gzip, bzip2, xz and uncompressed TAR also supported.
- Dedicated ED25519 client key, verified host fingerprint, restricted SSH command and no forwarding.
- Separate destination accounts and a root-owned receiver vault; upload identities have no download, overwrite or deletion operation.
- SHA256 verification and atomic publication only after a complete transfer, with idempotent retries while a committed job remains retained.
- Automatic cron scheduling, per-profile locks, local retry queue, disk reserve and configurable bandwidth/priority.
- Destination retention by count, age, both or neither; protected minimum age, latest archive protection, per-source quota, maximum archive size and upload rate limit.
- Optional database dumps, age encryption, Telegram notifications, missing-backup monitoring, administrative export and safe staging restore.
- Root-only JSON configuration, bounded rotating logs, readable UTC archive names, signed GitHub release updates and rollback.

## Requirements and intended platforms

Two separate Linux machines, root or sudo for installation, Python 3.8+, GNU tar, a running systemd, cron/cronie, OpenSSH with ED25519 and `restrict`/`DisableForwarding` support, and adequate local/destination disk space. Package bootstrap targets apt-based Debian/Ubuntu and dnf-based Fedora/AlmaLinux/Rocky Linux/CentOS Stream. Older CentOS, Alpine, non-systemd hosts, non-GNU tar, FIPS-only policies that disallow ED25519, and customized SSH configurations are not supported or not validated. Actual package, SELinux, systemd and SSH integration has not been tested on those distributions.

The scripts install core packages and enable the required services. Optional MySQL/PostgreSQL dump tools and age must be installed when selected (the client offers age installation). Database authentication must already be configured; the app does not collect or store database passwords. Use a standard OpenSSH daemon/service and keep its packages patched.

## Quick start (two terminals / two machines)

| Terminal A — SOURCE | Terminal B — DESTINATION |
|---|---|
| Machine whose files are backed up | Machine storing backup archives |
| `source.sh` (formerly `client.sh`) | `destination.sh` (formerly `server.sh`) |
| `sudo topiko-backup` | `sudo topiko-backup-server` |
| Sends backups and displays its public key | Receives backups and displays its host fingerprint |

```mermaid
sequenceDiagram
    participant D as DESTINATION (Terminal B)
    participant S as SOURCE (Terminal A)
    Note over D: destination.sh setup / N to register now
    D-->>S: Copy SHA256:... host fingerprint (admin verifies)
    Note over S: source.sh setup / create profile b1
    S-->>D: Copy whole ssh-ed25519 ... public key
    Note over D: register b1 / SSH user tb-b1
    Note over S: Enter destination fingerprint / test
    S->>D: Restricted SSH backup upload
    D-->>S: SHA256-verified receipt
```

**Do not mix up the two values.**

| Prompt | Get the value from | What to copy |
|---|---|---|
| `Source ED25519 public key` (destination) | SOURCE: `sudo topiko-backup key --profile b1` | Entire one-line public key beginning `ssh-ed25519` (the trailing comment is optional). |
| `Verified destination SSH host fingerprint` (source) | DESTINATION: `sudo topiko-backup-server fingerprint` | Only the full `SHA256:...` fingerprint, not a public-key line. |
| `SSH username` (source) | DESTINATION registration result | `tb-b1` in this example. |

If the destination script is not installed yet, obtain its fingerprint in an independently trusted admin session with `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`. Copy the SHA256 token only, not the key length, comment or `(ED25519)`. These values are public; **never copy the source private key, a destination host private key, or an administrator's SSH credentials.**

### 1. Destination (backup vault)

Copy `destination.sh` to the destination through your existing administrator channel. Keep an existing administrator SSH session open and ensure console/recovery access before changing SSH configuration.

```bash
sudo bash destination.sh setup
```

Choose `1` for Normal. Accept `/backups` or enter a new, empty, dedicated absolute directory with root-owned non-writable parent directories. The storage directory itself must be root-owned mode `0700`. Do not point the vault at a directory containing existing unrelated files. Accept the default cleanup time (03:00 local time). Press Enter for `N` at “Register a source now” until you have the public key from step 2.

Obtain the destination host key fingerprint directly from the destination console or a previously trusted administrator session:

```bash
sudo topiko-backup-server fingerprint
```

This returns the standard ED25519 SSH host fingerprint (`SHA256:...`). A server configured with a nonstandard HostKey path must use the corresponding trusted public host key fingerprint instead. Confirm the existing SSH listening port (default 22); TopikoBackup does not change it or open a firewall port. If you have a restrictive firewall, allow the chosen SSH port from your source IP only where feasible.

### 2. Source (client)

Copy `source.sh` to the source:

```bash
sudo bash source.sh setup
```

Choose Normal (`1`). Set the profile name, e.g. `b1`. The client prints a new **public** ED25519 key and a suggested username `tb-b1`. Keep this setup terminal open at the next question. Copy the full line starting with `ssh-ed25519` (not a SHA256 fingerprint). Never share the private key.

### 3. Register the source on the destination

In the destination administrator terminal:

```bash
sudo topiko-backup-server register
```

Enter the exact source/profile name from step 2 (`b1`), accept the username `tb-b1`, paste the client's public key, and accept or adjust the defaults for retention and expected interval. The destination creates a dedicated locked-password system account and an isolated root-owned storage directory. For fixed source IPs, `register --advanced` lets you bind the public key to the source IP/CIDR.

### 4. Finish client setup

Back on the source, enter the paths (one per prompt, TAB to complete, blank line to finish), backup interval, destination hostname/IP, SSH port, username and **independently verified** host fingerprint from step 1. The source pins the matching host key; a mismatch is rejected. Accept the first backup prompt after the connection test succeeds.

After installation, the original downloaded `source.sh` and `destination.sh` can be deleted. Installed binaries, configuration, keys and cron files are still required. A reboot does not remove them. Do not copy one client's private key to another source.

### 5. Confirm operation

On the source:

```bash
sudo topiko-backup test --profile b1
sudo topiko-backup status
sudo topiko-backup logs
```

On the destination:

```bash
sudo topiko-backup-server status
sudo topiko-backup-server list b1
sudo topiko-backup-server verify b1
sudo topiko-backup-server logs
```

Do the negative SSH tests and an actual restore described below **before trusting the installation**. You can run `sudo topiko-backup` or `sudo topiko-backup-server` any time to open the corresponding menu.

## Default settings

| Client / Normal | Default |
|---|---|
| Profile | Sanitized local hostname |
| Paths / destination / verified fingerprint | Required |
| SSH port | 22 |
| SSH username | `tb-<profile>` (truncated safely) |
| Backup interval | 60 minutes |
| Compression | ZSTD level 3, 2 threads (`.tar.zst`) |
| Archive verification | Yes |
| Encryption | Off; enable age in Advanced |
| Retry | 3 total attempts, 60 seconds apart |
| Local successful archive retention | Off |
| Failed upload retention | 48 hours |
| Minimum local disk reserve | 10% |
| Telegram | Off |

| Destination / Normal | Default |
|---|---|
| Storage | `/backups` |
| SSH account | `tb-<source>` |
| Retention | Both count and age |
| Count / age | 100 / 30 days |
| Minimum protected age | 24 hours; latest archive always protected |
| Expected interval | 60 minutes |
| Minimum interval between newly accepted uploads | 300 seconds (Normal derives a smaller limit for intervals below 10 min) |
| Per-source quota | Auto: lesser of 20% disk capacity or currently available space above reserve |
| Maximum single file | Auto: half the assigned quota |
| Minimum destination disk reserve | 10% |
| Cleanup | Daily 03:00 local time and after verified commits |
| Incomplete file retention | 24 hours (normally immediately removed on failure) |

A value of 100 backups with hourly scheduling retains about 4 days, not 30 days. Both means delete when **either** threshold is crossed, except for the protected window and newest archive. A protected window can temporarily exceed the count target. The receiver rejects a new upload if quota or reserve would be exceeded; it does not delete a good backup just to make room. Allocate enough capacity for retained archives plus at least one new full backup. Automatic quotas are conservative logical limits, not kernel/filesystem quotas, and may need adjustment as more sources are enrolled.

## Advanced settings and behavior

Client: exclusions, compression algorithm/level/threads, database selection, age recipient, CPU nice priority, idle I/O priority, upload KiB/s, SSH and operation timeout, retry settings, local archive policy, temporary directory, free-space reserve, Telegram, extra destinations, custom cron and optional extra archive verification. Add other profiles using the menu; each profile has its own identity and configuration. Extra destinations must independently register the same profile key and have independently verified host fingerprints.

Destination: allowed IP/CIDR, custom `tb-` username, retention policy, count/age, protected hours, quota, maximum file size, free-space reserve, expected interval, minimum upload interval, upload timeout, incomplete file retention and optional missing-backup/Telegram alerts. Set the global cleanup schedule in `setup` Advanced. Missing backup alerts trigger when the latest receipt is older than twice the expected interval (minimum 2 minutes), checked every 5 minutes. Telegram token/chat settings are stored in root-only configuration; use a dedicated bot. Failure alerts do not require enabling success notifications.

The normal cron dispatcher runs every minute and starts a profile when its configured interval has elapsed since its last attempt. It resumes after downtime, but does not replay all missed schedules. Custom five-field numeric cron is supported with local server time. Concurrent runs for the same profile are prevented with a filesystem lock. If a previous upload is pending, the client tries it first rather than creating an unlimited queue during outages. After its expiry, a new archive can be created. Changing a destination while a pending job exists may require reverting the destination or letting that job expire.

Backup scope is explicitly selected paths, not a bare-metal disk image. Root selection excludes `/proc`, `/sys`, `/dev`, `/run`, the client configuration and temporary state. Be careful with mountpoints, other backup vaults and live application directories. Archive creation is strict: if GNU tar reports a changed/unreadable file, the run fails rather than publishing a potentially incomplete snapshot. Use application-level dumps or filesystem snapshots for changing data. The TAR archive records file metadata, ACLs, extended attributes and SELinux attributes where supported. The safe restore tool intentionally does not reapply privileged metadata or links.

## Commands

| Source command | Function |
|---|---|
| `topiko-backup` | Interactive menu |
| `topiko-backup setup --profile b1` | Create or edit a profile |
| `topiko-backup run --profile b1` | Run now (retry pending archive first) |
| `topiko-backup retry --profile b1` | Retry pending archives only |
| `topiko-backup test --profile b1` | Verify connection and receiver |
| `topiko-backup config --profile b1` | Advanced profile configuration |
| `topiko-backup enable --profile b1` / `disable` | Toggle automatic runs |
| `topiko-backup key --profile b1` | Print public key only |
| `topiko-backup export-config --profile b1` | Export JSON, with Telegram credentials omitted |
| `topiko-backup status` / `logs` | Status and logs |
| `topiko-backup repair` | Check/restore core packages, local schedule and pins |
| `topiko-backup update FILE SHA256` | Install a locally obtained release after digest verification |
| `topiko-backup uninstall` | Disable schedule and remove executable, retain state |

| Destination command | Function |
|---|---|
| `topiko-backup-server` | Manager menu |
| `topiko-backup-server register --advanced` | Register another source |
| `topiko-backup-server config b1` | Update source configuration/key/retention |
| `topiko-backup-server list b1` | List stored archives |
| `topiko-backup-server verify b1` | Recompute stored SHA256 hashes |
| `topiko-backup-server export b1 FILENAME /root/recovery.tar.zst` | Copy one verified archive for an administrator |
| `topiko-backup-server maintenance` | Run retention cleanup |
| `topiko-backup-server monitor` | Check missing backups |
| `topiko-backup-server disable b1` / `enable b1` | Revoke/restore upload ability |
| `topiko-backup-server status` / `logs` | Status and logs |
| `topiko-backup-server fingerprint` | Display default SSH host fingerprint |
| `topiko-backup-server repair` | Reinstall core prerequisites and validate/restart receiver |
| `topiko-backup-server update FILE SHA256` | Verified local release update (restarts receiver) |
| `topiko-backup-server uninstall` | Disable service/cron/keys, preserve vault and restricted accounts |

Both support `--help` and `--version`. Most administration commands require root. The installed command names and configuration paths have not changed.

## Upgrade from 1.0.0 (no reinstall)

Download the new release files to a trusted administrator machine and independently verify their checksums. Copy the correct file to each server. First upgrade the destination when no backup is in progress, then the source. Use the existing **local update** command (1.0.0 supports it) and the actual 64-character hash from a trusted copy of `SHA256SUMS`:

```bash
# DESTINATION only
sudo topiko-backup-server update /root/destination.sh DESTINATION_SHA256
sudo topiko-backup-server --version
# SOURCE only
sudo topiko-backup update /root/source.sh SOURCE_SHA256
sudo topiko-backup --version
sudo topiko-backup test --profile b1
```

Do not run setup again for an already installed instance. The existing profiles, keys, vault, cron, logs and old archive filenames remain valid. Inspect status and verify stored files after upgrading. The receiver is restarted during its update. Keep an independent backup and console access.

## GitHub updates and rollback (1.0.1+)

Both managers check the public `taiko-ir/topiko-backup` Releases API about once every 24 hours while their scheduled dispatcher/monitor is active. The cached notification appears in the menu. The checker considers numeric `vX.Y.Z` releases among the 30 most recent published releases, including explicitly marked pre-releases. No automatic installation occurs. The check sends only a standard public HTTP request (version in User-Agent); it does not transmit backup content, hostnames, keys, or configuration.

Source menu **13** / destination menu **11**: Updates / rollback. CLI equivalents (substitute `topiko-backup-server` on the destination):

| Command | Purpose |
|---|---|
| `sudo topiko-backup check-updates` | Check now |
| `sudo topiko-backup trust-release-key /root/topiko-release.pub` | Enroll independently verified maintainer public signing key |
| `sudo topiko-backup update-github` | Check, ask confirmation, verify and install |
| `sudo topiko-backup update FILE SHA256` | Manual local update with independently trusted hash |
| `sudo topiko-backup rollback` | Restore previous installed executable after confirmation |

GitHub installation is **fail-closed**: signed `SHA256SUMS`, `SHA256SUMS.sig`, and correct-role script asset must exist; a separately trusted ED25519 public signing key must be enrolled. The script SHA256, embedded role/version and syntax are checked; a downgrade is refused. OpenSSH must support `ssh-keygen -Y verify`. The maintainer's release-signing key is separate from both backup authentication and destination host keys. No signing key is bundled in this release; the maintainer must generate and distribute the public key/fingerprint over a trusted channel. The first 1.0.0 → 1.0.1 update remains manual.

The previous binary is retained as `.previous`. Rollback preserves configuration, not arbitrary future schema changes. Rolling the destination back to 1.0.0 through this menu verifies and renames new archives into the original long naming scheme before starting the old receiver. Do not manually replace the destination binary with 1.0.0 while new-style archives exist; that version cannot recognize them. If a rollback fails, inspect the logs and retain the metadata. This is not a full transactional recovery of system configuration.

### Publish a signed release (maintainer only)

On your own trusted workstation, generate a dedicated passphrase-protected release signing key once. Keep the private key offline or securely backed up; do not upload it, or copy it to backup servers.

```bash
ssh-keygen -t ed25519 -f ~/.ssh/topiko-release-signing -C topiko-release
ssh-keygen -lf ~/.ssh/topiko-release-signing.pub
# In the release folder, after ALL script changes:
sha256sum source.sh destination.sh > SHA256SUMS
ssh-keygen -Y sign -f ~/.ssh/topiko-release-signing -n topiko-backup-release SHA256SUMS
```

Attach `source.sh`, `destination.sh`, `SHA256SUMS`, `SHA256SUMS.sig` and the optional ZIP to the GitHub Release tagged `v1.0.1` (future releases use their matching version). Share the public key (e.g. `topiko-release.pub`) and its fingerprint independently; administrators enroll that key once using the command above. Never enroll a replacement key blindly from a potentially compromised release. A signature made with an unknown key, an unsigned manifest, or a mismatch will not install. GitHub commit signing is not a substitute for this asset signature. Do not publish private keys, live configs, Telegram tokens, or real backups.

## Archive filenames and metadata

New archives on a 1.0.1 destination look like `2026-12-03_00-30-00Z_8a7b6c5d4e3f.tar.zst`. The parent directory identifies the source, `Z` denotes UTC, and the final short suffix prevents collisions. The root-owned hidden `.meta-<archive>.json` sidecar records the full job ID, SHA256, size and format. Keep it alongside the archive when moving an entire vault. Existing 1.0.0 long filenames are recognized without migration. The `list`, `verify`, `export` and retention operations handle both formats. Missing or inconsistent metadata causes an error instead of silently ignoring the archive. Do not manually rename archives or remove sidecars. Exported standalone recovery files do not require a sidecar to restore.


## Databases and encryption

- MySQL/MariaDB: `mariadb-dump` or `mysqldump` with configured root socket/option-file authentication; `--single-transaction`, routines, events and triggers. Transactional consistency applies to supported transactional tables, not all storage engines. Exclude live database files from ordinary file backup unless using a suitable snapshot.
- PostgreSQL: `pg_dump` or `pg_dumpall`, using the local `postgres` OS user. Ensure client tools match the database version and the authentication is configured.
- SQLite: Python's online backup API; select the database file. The consistent copy is placed in `.topiko-database/` within the archive.

Generate an age keypair on a **separate trusted recovery system**, then copy only the public `age1...` recipient into the client configuration:

```bash
age-keygen -o recovery-key.txt
```

Protect and independently back up `recovery-key.txt`; loss of it makes encrypted archives unrecoverable. Do not store it on either backup machine. Encrypted output is e.g. `.tar.zst.age`. SSH itself encrypts all transfers regardless of this option. SHA256 is checked on the actual transmitted bytes (ciphertext when enabled).

## Restore

Upload accounts cannot download. Use an independent administrator account on the destination to list/export an archive and transfer it through a separately authorized recovery channel. Keep the original file extension.

```bash
sudo topiko-backup-server list b1
sudo topiko-backup-server export b1 EXACT_FILENAME /root/recovery.tar.zst
```

For a safe staging restore on a separate trusted Linux system with the client script available:

```bash
sudo bash source.sh restore /root/recovery.tar.zst /root/restore-staging
# Optional select only a relative member/prefix (e.g. etc/openvpn):
sudo bash source.sh restore /root/recovery.tar.zst /root/restore-selected --member etc/openvpn
# Encrypted file (on the recovery machine only):
sudo bash source.sh restore /root/recovery.tar.zst.age /root/restore-encrypted --identity /root/recovery-key.txt
```

The target must be a new root-owned directory with safe parents. Safe staging extracts regular files and directories only; symlinks, hardlinks, special devices and privileged metadata are not applied. Review staged data before transferring files to a service. To perform a full-fidelity restore of trusted data, inspect the archive and use distribution-specific GNU tar and database restore procedures in an isolated recovery environment; never automatically extract a potentially malicious source archive as root over a live filesystem. A SHA256 match alone does not prove a backup is logically correct or free of malware.

## Security model and SSH changes

The server installs a dedicated `topiko-upload` group and a restricted login-shell executable for each source. It appends a marked `Match Group topiko-upload` block to standard `/etc/ssh/sshd_config`, disables password and forwarding access for that group, restricts authentication to its authorized keys and forces a fixed command. The existing config is backed up under `/etc/topiko-backup-server/sshd_config.before-topiko`, the candidate is tested with `sshd -t`, and the service is reloaded (rollback attempted on failure). The effective SSH configuration is checked at source registration for a representative connection. Unusual pre-existing `Match`, Include, custom service/config, external identity providers, PAM or SELinux policies need administrator review. Do not disable SELinux or weaken SSH settings to make it work. If needed, use the console to restore the saved original config (review any later admin changes first). Keep the marked block at the end of the configuration. Uninstall leaves the group restrictions in place so retained accounts are not made unrestricted.

Each account's root-owned authorized_keys file additionally specifies `restrict,command="topiko-upload-v1"` and optional `from=` CIDR. The login shell validates the requested operation and forwards bytes to a local Unix socket. The independent receiver authenticates the socket peer's kernel UID using `SO_PEERCRED`; it validates metadata, enforces quota/rate/size, checks SHA256, then stores a root-owned file in a root-only directory. It does not execute sender commands or extract sender archives. Receipt is issued only after final publication and fsync. The receiver listens on a local socket only, not a new network port.

On a compromised source, the stolen backup key still authorizes a restricted SSH transport session to upload new data. It does **not** confer ordinary shell, SFTP/SCP, download, delete or overwrite access under the intended verified setup. A compromised source can still submit malicious or false archives, stop backups and eventually cause normal retention to age out legitimate data. Protected time windows, rate limits and quota reduce risk, not eliminate it. The daemon runs as root to isolate storage from upload identities; its implementation and SSH integration have not undergone an independent security audit. An authenticated uploader may still consume permitted resources or contribute to denial of service.

On a compromised destination root account, stored files can be destroyed, and plaintext backups can be read. Optional age encryption protects confidentiality if the offline recovery key stays safe. There are no source login credentials installed on the destination; however, the source must separately harden its own administrative SSH and firewall. TopikoBackup does not block all outbound traffic or administer your firewalls. Keep independent administrator credentials and at least one offline or immutable third copy (3-2-1 backup strategy).

### Mandatory live negative tests (from source)

After the first successful upload, test with the profile's actual key. Substitute the host, user and port. The pinned known_hosts file is in `/etc/topiko-backup/profiles/b1/known_hosts.*`; use the correct one. The following example assumes a single destination and a known-good pin.

```bash
KEY=/etc/topiko-backup/profiles/b1/id_ed25519
HOST=backup.example.com
USER=tb-b1
PORT=22
KH=$(find /etc/topiko-backup/profiles/b1 -maxdepth 1 -name 'known_hosts.*' -print -quit)
# Each must fail; do not use your administrator SSH credentials for this test.
ssh -F /dev/null -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$KH" -p "$PORT" "$USER@$HOST" id
ssh -F /dev/null -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$KH" -p "$PORT" "$USER@$HOST" 'rm /backups/b1/*'
sftp -F /dev/null -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$KH" -P "$PORT" "$USER@$HOST"
ssh -F /dev/null -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$KH" -p "$PORT" -o ExitOnForwardFailure=yes -N -R 19999:127.0.0.1:22 "$USER@$HOST"
```

Ensure the forwarding test reports a denial (terminate it if it remains open). Also test an attempted plain SSH shell, SCP download, altered payload, wrong key and another source's identity. Confirm existing backups remain untouched, the administrator SSH connection still works, cron runs after a reboot, and a real application restore works. The local test report does not replace these deployment tests.

## Noninteractive setup

After preparing the destination, you may use JSON-based configuration. Example source registration file, root-owned mode 0600, replace all placeholders:

```json
{
  "name": "b1",
  "user": "tb-b1",
  "public_key": "ssh-ed25519 REPLACE_WITH_REAL_CLIENT_PUBLIC_KEY",
  "allowed_ip": "Any",
  "policy": "both",
  "max_count": 100,
  "max_age_days": 30,
  "expected_minutes": 60,
  "quota_bytes": 0,
  "max_bytes": 0
}
```

```bash
sudo bash destination.sh init --storage /backups --cleanup 03:00
sudo topiko-backup-server register --file /root/source.json
```

Client configuration example (the independently verified host fingerprint must be real):

```json
{
  "name": "b1",
  "paths": ["/etc/openvpn", "/root/scripts"],
  "excludes": [],
  "interval": 60,
  "compression": "zstd",
  "level": 3,
  "destinations": [
    {"host":"backup.example.com","port":22,"user":"tb-b1","fingerprint":"SHA256:REPLACE_WITH_VERIFIED_FINGERPRINT"}
  ]
}
```

Generate the profile's public key first (requires OpenSSH client installed): `sudo bash source.sh key --profile b1`. Register it at the destination, then run `sudo bash source.sh configure /root/client.json`. Use `--skip-packages` with setup/configure/init only if you have already installed all requirements. The destination will not accept an unregistered key; the client pins the host before saving the configuration.

## Installed paths

| Source | Destination |
|---|---|
| `/usr/local/sbin/topiko-backup` | `/usr/local/sbin/topiko-backup-server` |
| `/etc/topiko-backup/profiles/` | `/etc/topiko-backup-server/` |
| `/var/lib/topiko-backup/` | `/var/lib/topiko-backup-server/` |
| `/etc/cron.d/topiko-backup` | `/etc/cron.d/topiko-backup-server` |
| `/var/log/topiko-backup.log` | `/var/log/topiko-backup-server.log` |
| — | `/var/lib/topiko-backup-accounts/` (root-owned SSH homes) |
| — | `/etc/systemd/system/topiko-backup-receiver.service` |
| — | `/run/topiko-backup-server/receiver.sock` |
| — | `/backups/<source>/` (or selected vault) |

Logs rotate at approximately 10 MiB, keeping 5 compressed versions. Keep configurations and SSH keys secure. Deleting the downloaded installers is safe; deleting installed binaries, configuration or private keys is not. Repair can restore prerequisites and schedules, but cannot recover a lost secret key or deleted data. For changing a vault root, stop the receiver, disable the server cron, copy the complete vault including its marker with root ownership/permissions intact, update the root configuration as an administrator, then repair/restart and verify. Do not move an active vault.

## License

MIT — Topiko. No developer telemetry. Public GitHub version checks and optional Telegram alerts are the only program-managed external requests beyond configured SSH backups and package setup.
