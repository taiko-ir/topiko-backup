# TopikoBackup

[English](README.md) | [فارسی](README.fa.md)

![Version](https://img.shields.io/badge/version-1.2.0-11CE98) ![License](https://img.shields.io/badge/license-MIT-blue) ![Platform](https://img.shields.io/badge/platform-Linux-lightgrey)

**Secure Linux Backup Manager** — Simple to use. Secure by default.

TopikoBackup is a lightweight, self-hosted **push backup** manager for Linux. It uses one self-contained executable shell script (with an embedded Python 3 standard-library runtime), GNU tar, OpenSSH and cron. No Docker, web panel or application database is required.

> **Version 1.2.0 — unaudited pre-release / release candidate.** The maintainer reported real-server testing of previous releases (including 1.1.0). This new release has local regression tests, not full live SSH/systemd/cron/Telegram integration or an independent security audit. See [TEST_REPORT.md](TEST_REPORT.md). Do not use this as your only backup.

## Features

- One installer for both roles; choose SOURCE or DESTINATION on first setup. Normal and Advanced modes; press Enter for displayed defaults.
- Clear role-specific menus, colored success/failure/status output (terminal only), guided Telegram bot identification and test messages.
- Separate Enable/Disable controls and confirmed complete uninstall with archive preservation.
- TAB completion for paths; multiple paths, exclusions, profiles and destinations.
- Full TAR snapshots, Zstandard by default; gzip, bzip2, xz and uncompressed TAR also supported.
- Dedicated ED25519 client key, verified host fingerprint, restricted SSH command and no forwarding.
- Separate destination accounts and a root-owned receiver vault; upload identities have no download, overwrite or deletion operation.
- SHA256 verification and atomic publication only after a complete transfer, with idempotent retries while a committed job remains retained.
- Automatic cron scheduling, per-profile locks, local retry queue, disk reserve and configurable bandwidth/priority.
- Destination retention by count, age, both or neither; protected minimum age, latest archive protection, per-source quota, maximum archive size and upload rate limit.
- Optional database dumps, age encryption, Telegram notifications, missing-backup monitoring, administrative export and safe staging restore.
- Root-only JSON configuration, bounded rotating logs in server local time, readable UTC archive names, signed GitHub release updates and rollback.
- Compact one-line-per-profile/source backup overview, independent detailed status, dynamic size units, and cleaner emoji-formatted Telegram notifications.
- Guided two-terminal SSH registration with a receiver connectivity check before a new schedule or first backup is offered.

## Requirements and intended platforms

Two separate Linux machines, root or sudo for installation, Python 3.8+, GNU tar, a running systemd, cron/cronie, OpenSSH with ED25519 and `restrict`/`DisableForwarding` support, and adequate local/destination disk space. Package bootstrap targets apt-based Debian/Ubuntu and dnf-based Fedora/AlmaLinux/Rocky Linux/CentOS Stream. Older CentOS, Alpine, non-systemd hosts, non-GNU tar, FIPS-only policies that disallow ED25519, and customized SSH configurations are not supported or not validated. Actual package, SELinux, systemd and SSH integration has not been tested on those distributions.

The scripts install core packages and enable the required services. Optional MySQL/PostgreSQL dump tools and age must be installed when selected (the client offers age installation). Database authentication must already be configured; the app does not collect or store database passwords. Use a standard OpenSSH daemon/service and keep its packages patched.

## Quick start — one installer, two terminals

[![Download installer v1.2.0](https://img.shields.io/badge/Download-topiko--backup.sh-11CE98?style=for-the-badge)](https://github.com/taiko-ir/topiko-backup/releases/download/v1.2.0/topiko-backup.sh) [![Releases](https://img.shields.io/badge/GitHub-Releases-24292f?style=for-the-badge)](https://github.com/taiko-ir/topiko-backup/releases)

### Quick Install — two commands

Run on each Linux machine, starting with DESTINATION. This short method downloads the same installer as the verified method, but does **not** check the initial signature or hash. Use only a trusted release; the verified method below is strongly recommended before running a program as root. Both methods install identical update capabilities. Never pipe a remote script directly to Bash.

```bash
curl -fL 'https://github.com/taiko-ir/topiko-backup/releases/download/v1.2.0/topiko-backup.sh' -o topiko-backup.sh && sudo bash topiko-backup.sh setup
```

### Verified Install (recommended) — download and verify before running

No browser download or manual upload is needed. Open an administrator terminal on each machine (DESTINATION first). Copy the following entire code block using GitHub's copy icon, paste it into your server terminal, and press Enter. It downloads the **pinned v1.2.0 release**, checks the maintainer's pinned signing-key fingerprint, verifies the signed manifest and SHA256, and launches the interactive installer only if every step succeeds. You do not need to create a signing key. If verification fails, do not bypass it.

Requires `curl`, `ssh-keygen` with `-Y verify` support, `sha256sum`, and standard Linux utilities. Use root or an account with sudo. The release must contain all four signed-install assets; if a download returns 404, check the [v1.2.0 release page](https://github.com/taiko-ir/topiko-backup/releases/tag/v1.2.0) before continuing. This version is a pre-release; the pinned URL is intentional and is not an alias for the newest release.

```bash
(
  set -eu
  release='https://github.com/taiko-ir/topiko-backup/releases/download/v1.2.0'
  workdir=$(mktemp -d)
  cd "$workdir"
  for file in topiko-backup.sh SHA256SUMS SHA256SUMS.sig topiko-release.pub; do
    curl -fsSL --proto '=https' --proto-redir '=https' "$release/$file" -o "$file"
  done
  test "$(ssh-keygen -E sha256 -lf topiko-release.pub | awk '{print $2}')" = \
    'SHA256:eGdqiErp6FSxPlctrr681xIwoqR8kfJ7BAiYw75GK4o' || {
      echo 'ERROR: Release signing key fingerprint mismatch.' >&2; exit 1;
    }
  printf 'topiko-release %s\n' "$(cat topiko-release.pub)" > allowed-signers
  ssh-keygen -Y verify -f allowed-signers -I topiko-release \
    -n topiko-backup-release -s SHA256SUMS.sig < SHA256SUMS
  sha256sum -c SHA256SUMS
  if [ "$(id -u)" -eq 0 ]; then
    bash ./topiko-backup.sh setup
  else
    sudo bash ./topiko-backup.sh setup
  fi
)
```

Choose `2` for DESTINATION (receives and stores backups), or `1` for SOURCE (sends backups). Follow the two-terminal instructions below. The verified download block already launches setup: do not run setup a second time. Where the guide shows `sudo bash topiko-backup.sh setup`, use the block above instead, unless you already have a verified installer in your current directory. The verified download stays in a temporary directory; once installation is complete, the installed manager does not depend on the downloaded script. To download **only** the installer without running it:

```bash
curl -fL 'https://github.com/taiko-ir/topiko-backup/releases/download/v1.2.0/topiko-backup.sh' -o topiko-backup.sh
```

The download button above saves the file to the device opening GitHub, not to a remote server. Use the terminal block for remote installation. Verified Install is recommended; Quick Install skips initial signature validation. Never pipe a remote script directly to Bash. For existing installations, use the upgrade instructions below or the signed update manager, not a fresh setup.

| Terminal A — SOURCE | Terminal B — DESTINATION |
|---|---|
| Machine whose data needs backup | Machine storing backup archives |
| Choose `[1] SOURCE` | Choose `[2] DESTINATION` |
| `sudo bash topiko-backup.sh setup` | `sudo bash topiko-backup.sh setup` |
| Sends new archives; displays its authentication public key | Receives archives; displays its SSH host fingerprint |

Once selected, the role is saved locally. On both machines use `sudo topiko-backup` for the manager; the existing destination command `sudo topiko-backup-server` also remains valid. Do not select two roles on the same machine. On first installation keep two administrator terminals open and console access available, especially on the destination.

```mermaid
sequenceDiagram
    participant D as DESTINATION (Terminal B)
    participant S as SOURCE (Terminal A)
    Note over D: topiko-backup.sh setup — 2, Normal, N to register now
    D-->>S: Copy only SHA256:... host fingerprint (independently verified)
    Note over S: topiko-backup.sh setup — 1, Normal, profile b1
    S-->>D: Copy whole ssh-ed25519 ... public key
    Note over D: topiko-backup register — source b1, user tb-b1
    Note over S: Finish destination questions and test
    S->>D: Restricted SSH backup upload
    D-->>S: SHA256-verified receipt
```

### 1. Set up DESTINATION first (Terminal B)

```bash
sudo bash topiko-backup.sh setup
```

Choose `2` (DESTINATION), then `1` (Normal). Accept `/backups` or enter an empty dedicated directory with safe root-owned parents. Accept the cleanup time. At **Register a source now**, press Enter for **N** if you have not generated the source key yet.

Run on DESTINATION:

```bash
sudo topiko-backup fingerprint
```

Save the complete `SHA256:...` line for the source setup. If TopikoBackup is not yet installed, use `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on the destination and copy only the SHA256 token. Confirm the existing SSH port (default 22); the installer does not change it or configure firewalls. If a custom `HostKey` is configured, independently obtain its corresponding trusted public-key fingerprint instead.

### 2. Start SOURCE setup (Terminal A)

```bash
sudo bash topiko-backup.sh setup
```

Choose `1` (SOURCE), then `1` (Normal), and set your backup/profile name, e.g. `b1`. The program generates and prints an ED25519 **public** key in a green-bordered, color-highlighted section before asking about destination settings. Each value is on a separate, unchanged line: do not insert spaces or line breaks inside a key or fingerprint. Copy the entire line beginning `ssh-ed25519 AAAA...`. Keep this terminal open.

If you need to see the key again, run on the **SOURCE**, not destination:

```bash
sudo topiko-backup key --profile b1
```

Replace `b1` with the exact source profile. If the source has never been installed, start its setup first to generate the key. Never copy `id_ed25519` (the private key).

### 3. Register SOURCE on DESTINATION (Terminal B)

```bash
sudo topiko-backup register
```

Enter the identical source name `b1`; default SSH user `tb-b1`. At **Source ED25519 public key**, paste the entire public key from step 2. The prompt itself now repeats the exact command and example for the selected profile. Choose retention and optionally enable missing-backup / heartbeat alerts. The schedule is synchronized by a v1.1.0 or newer SOURCE; a manual interval is only a fallback for older sources. The result prints the actual username and destination fingerprint. For a fixed IP, use `register --advanced` to restrict the source IP/CIDR.

### 4. Finish SOURCE setup (Terminal A)

Enter paths (one per prompt, TAB to complete, empty line to finish), the backup interval, destination IP/hostname, SSH port, actual username and verified destination fingerprint from step 1. For 5 days exactly, enter 7200 minutes and leave custom cron disabled. Keep both terminals open. The SOURCE setup asks whether its public key has been registered on every DESTINATION (default N), then tests the pinned SSH connection and restricted receiver identity. If the test fails, fix registration in Terminal B and retry. A new profile/schedule is not saved and the first backup is not offered until the test succeeds. Cancelling leaves the generated key available for another setup attempt; existing profiles are not replaced. After successful verification, accept or decline **Run first backup now**. Declining leaves the automatic schedule enabled.

| Prompt/value | Obtain on | Copy exactly |
|---|---|---|
| `Source ED25519 public key` | SOURCE: `sudo topiko-backup key --profile b1` | Entire `ssh-ed25519 AAAA...` line, not a fingerprint |
| `Verified destination SSH host fingerprint` | DESTINATION: `sudo topiko-backup fingerprint` | Only `SHA256:...`, not the source key |
| `SSH username` | DESTINATION: registration result | E.g. `tb-b1` |
| Release signing public key | Topiko maintainer; retrieved automatically using a pinned fingerprint | Used only for software updates, never SSH authentication |

### 5. Confirm operation

```bash
# SOURCE
sudo topiko-backup test --profile b1
sudo topiko-backup run --profile b1
sudo topiko-backup status

# DESTINATION
sudo topiko-backup status
sudo topiko-backup list b1
sudo topiko-backup verify b1
```

After installation you can remove the originally downloaded installer; the installed executable, role, configuration and schedule are separate. Do the negative SSH tests and an actual restore described below before relying on the backup. If a role was already installed, its saved role is reused rather than prompting again.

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
| Schedule | Automatically synchronized by SOURCE; fallback 60 minutes for older sources |
| Monitoring / Telegram alerts | Off until enabled by destination administrator |
| Allowed backup delay / heartbeat timeout | 60 minutes / 20 minutes |
| Minimum interval between newly accepted uploads | 300 seconds (independent of schedule; adjust in Advanced for more frequent backups) |
| Per-source quota | Auto: lesser of 20% disk capacity or currently available space above reserve |
| Maximum single file | Auto: half the assigned quota |
| Minimum destination disk reserve | 10% |
| Cleanup | Daily 03:00 local time and after verified commits |
| Incomplete file retention | 24 hours (normally immediately removed on failure) |

A value of 100 backups with hourly scheduling retains about 4 days, not 30 days. Both means delete when **either** threshold is crossed, except for the protected window and newest archive. A protected window can temporarily exceed the count target. The receiver rejects a new upload if quota or reserve would be exceeded; it does not delete a good backup just to make room. Allocate enough capacity for retained archives plus at least one new full backup. Automatic quotas are conservative logical limits, not kernel/filesystem quotas, and may need adjustment as more sources are enrolled.

## Advanced settings and behavior

Client: exclusions, compression algorithm/level/threads, database selection, age recipient, CPU nice priority, idle I/O priority, upload KiB/s, SSH and operation timeout, retry settings, local archive policy, temporary directory, free-space reserve, Telegram, extra destinations, custom cron and optional extra archive verification. Add other profiles using the menu; each profile has its own identity and configuration. Extra destinations must independently register the same profile key and have independently verified host fingerprints.

Destination: allowed IP/CIDR, custom `tb-` username, retention policy, count/age, protected hours, quota, maximum file size, free-space reserve, independent upload rate limit, upload timeout, incomplete file retention and optional missing-backup/Telegram alerts. Set the global cleanup schedule in `setup` Advanced. Telegram token/chat settings are stored in root-only configuration. Source failure alerts do not require success notifications. Destination receipt-success notifications are optional and off by default; enable only if you want a separate receipt message.

The normal cron dispatcher runs every minute and starts a profile when its configured interval has elapsed since its last attempt. It resumes after downtime, but does not replay all missed schedules. Custom five-field numeric cron is supported with local server time. Concurrent runs for the same profile are prevented with a filesystem lock. If a previous upload is pending, the client tries it first rather than creating an unlimited queue during outages. After its expiry, a new archive can be created. Changing a destination while a pending job exists may require reverting the destination or letting that job expire.

Backup scope is explicitly selected paths, not a bare-metal disk image. Root selection excludes `/proc`, `/sys`, `/dev`, `/run`, the client configuration, temporary state and preserved local archive directory. Be careful with mountpoints, other backup vaults and live application directories. Archive creation is strict: if GNU tar reports a changed/unreadable file, the run fails rather than publishing a potentially incomplete snapshot. Use application-level dumps or filesystem snapshots for changing data. The TAR archive records file metadata, ACLs, extended attributes and SELinux attributes where supported. The safe restore tool intentionally does not reapply privileged metadata or links.

## Schedule synchronization and independent Heartbeat

- Configure the backup interval or custom Cron **only on SOURCE**. The SOURCE sends schedule, estimated next run, enabled/disabled status, last run state, Cron-service health and software version through an authenticated extension of the existing restricted SSH ping. A dedicated systemd timer sends the report approximately every 5 minutes independently of the backup Cron. Setup/config changes request an immediate refresh; the next timer retries if the destination is unavailable or the request is rate-limited (15-second minimum between recorded reports). No incoming port or SSH key is added to SOURCE.
- DESTINATION monitors committed, SHA256-verified archive receipts and uses its own clock to track the advertised next deadline. Later reports do not postpone an overdue deadline unless the reported schedule/enabled state changes or a new accepted archive arrives. With monitoring enabled, alerts are evaluated every 5 minutes, normally after the deadline plus 60 minutes grace. Adjust grace and heartbeat timeout (default 20 minutes) in Advanced. A five-day (7200-minute) schedule normally triggers a missing-backup alert after the expected upload time plus grace, not after ten days. The source's estimate uses elapsed intervals since last attempt or the next local calendar Cron match; DST transitions, daemon-specific scheduling and long-running backups can affect estimates. Choose grace longer than a typical full backup and upload duration.
- A stale Heartbeat means **possible** shutdown, network failure or monitoring-service failure; the exact cause cannot be inferred. A fresh report can indicate that the SOURCE Cron service is inactive. Even if Cron is active, a missing backup may indicate a deleted schedule or failed job. Intentional SOURCE Disable suppresses backup-deadline/Cron alerts, but heartbeat alerts continue. Destination Disable blocks the registered source and suppresses its monitoring alerts. A compromised source can send misleading status or change its reported schedule; this is monitoring, not proof of server health or independent attestation.
- Old sources continue to upload. Before the first successful synchronization (or for legacy sources), the optional manual fallback interval (60 minutes by default, editable in Advanced) and grace are used. Legacy sources do not generate heartbeat-missing alerts until they have synchronized at least once. Existing destination limits and retention remain locally controlled; status reports never grant shell access or change quotas, retention, credentials or authorization.
- Destination alerts require enabling `Enable missing-backup / heartbeat alerts`. Configure Telegram on DESTINATION only if remote notification is desired; otherwise alerts are logged. Successful receipt messages are optional. An unresolved alert is normally repeated 24 hours after the first successfully delivered alert (then daily while unresolved); failed delivery is retried after about 15 minutes. A recovery/cleared notification is sent when the issue clears. Duplicate reports of the same condition are suppressed, but source failure and destination overdue alerts have different purposes.

```bash
# SOURCE: immediate heartbeat and timer initialization
sudo topiko-backup heartbeat --profile b1
sudo systemctl status topiko-backup-heartbeat.timer --no-pager
# DESTINATION: inspect all sources or select b1
sudo topiko-backup monitor-status
sudo topiko-backup monitor-status b1
sudo topiko-backup monitor
```

To test alerts on a disposable profile, set a short monitoring timeout/grace in Advanced, verify Telegram, and stop the SOURCE heartbeat timer/service or backup Cron separately. Restore the services immediately after testing. Do not stop production backup infrastructure merely to test alerts.

## Telegram notification test (both roles)

When offered Telegram setup, enable it, enter the BotFather token and target Chat ID (the token is hidden), and choose whether to notify on successful backups. If another profile on the same machine has Telegram credentials, the bot name and chat ID are shown, the token stays hidden, and the credentials are reused only after explicit confirmation (default No). No credentials are copied across machines. The program calls Telegram `getMe` to identify the bot, displays `@bot_username` and its `https://t.me/...` link, and asks you to open the bot and press **Start** (send `/start`). For a group/channel, add the bot and give it permission to send. Only after your confirmation does it attempt a test message. An API error is explained without printing the secret token. A failed or skipped test does not verify delivery; settings may still be kept and tested later.

- SOURCE menu **15** or `sudo topiko-backup telegram-test --profile b1`.
- DESTINATION menu **13** or `sudo topiko-backup telegram-test b1`.
- Telegram disabled by default; `NO_COLOR=1` disables terminal colors, and non-interactive output is plain text.

## Backup overview and detailed status

The main menu displays one line per profile (SOURCE) or registered source (DESTINATION), separated from management options. Each line shows enabled/disabled status, stored archive count, total archive size, latest stored archive time, and the last known backup result. On SOURCE, the result is the last completed local backup attempt; on DESTINATION, it is the last authenticated receiver upload result (or a stored archive as evidence of success before upgrading). An SSH authentication failure before reaching the receiver cannot be observed by DESTINATION; the detailed view also shows the source-reported heartbeat state and freshness when available. The destination total sums registered source archives, excluding preserved/offline archives and incomplete uploads.

Example (illustrative):

```text
BACKUP OVERVIEW — stored archives | server local time
b1 | active | 12 backups | 450 MiB | Last: 2026-12-04 14:30:00 +03:30 | success
b2 | active | 8 backups | 175 KiB | Last: 2026-12-04 15:10:00 +03:30 | failed
```

Select **19 on SOURCE** or **16 on DESTINATION**, or run `sudo topiko-backup status`, for the color-highlighted detailed view. The old status-and-logs menu entries remain available. Sizes use B, KiB, MiB, GiB and TiB automatically. On SOURCE the count and size are fetched from the destination(s) over the existing authenticated SSH ping; only the aggregate count, byte count and latest committed timestamp for that registered identity are returned. This read-only summary cannot list, download, delete or access other sources' files. For several destinations, totals count stored copies (not unique jobs); unavailable/busy/older destinations show `unknown` or partial totals, never a fabricated zero. Update the destination first for full statistics.

New log records use the server's local timezone and explicit UTC offset. The `logs` command converts old timestamps for display without rewriting the files. Internal scheduling, persisted UTC timestamps, and UTC archive filenames are unchanged. Telegram messages use a few Unicode emoji, readable fields and local timestamps; these are text messages, not separate Telegram sticker files. Existing rate limits and retry behavior are unchanged.

## Commands — CLI reference

In the menus, SOURCE option 17 sends Heartbeat/sync and option 18 shows help; DESTINATION option 14 shows monitoring and option 15 shows help. Existing option numbers are unchanged. SOURCE option **19** and DESTINATION option **16** open **Detailed backup status** without showing logs. Options 6 and 8 still show status and logs.

After installation, both machines use `sudo topiko-backup COMMAND [OPTIONS]`. The saved role determines the available commands. The legacy `topiko-backup-server` command remains valid on DESTINATION. In the examples, replace `b1` with your profile or registered source name, and replace capitalized placeholders with real values. Do not enter square brackets literally.

### Both roles

| Command | Function |
|---|---|
| `sudo topiko-backup` | Open the saved-role interactive manager. |
| `sudo bash topiko-backup.sh setup` | First-time interactive setup; choose the machine role. |
| `sudo bash topiko-backup.sh setup --role source` | Explicitly select SOURCE at setup. |
| `sudo bash topiko-backup.sh setup --role destination` | Explicitly select DESTINATION at setup. |
| `sudo topiko-backup status` | Display detailed backup status (archive count/size, last result, dates and role-specific information). |
| `sudo topiko-backup logs` | Show application logs. |
| `sudo topiko-backup repair` | Diagnose and repair installation; role-specific checks. |
| `sudo topiko-backup check-updates` | Check GitHub for a newer release. |
| `sudo topiko-backup update-github` | Install a signed GitHub update after approval. |
| `sudo topiko-backup update FILE SHA256` | Update from a local file using a trusted SHA256. |
| `sudo topiko-backup rollback` | Restore the previous executable; preserve configuration. |
| `sudo topiko-backup trust-release-key FILE` | Advanced manual signing-key enrollment (normally unnecessary). |
| `sudo topiko-backup uninstall` | Confirmed complete uninstall; preserve backup archives and metadata. |
| `sudo topiko-backup --version` | Print installed version. |
| `sudo topiko-backup --help` | Display commands for the installed role. |

### SOURCE only — sends backups

| Command | Function |
|---|---|
| `sudo topiko-backup setup --profile b1` | Create or edit a backup profile. |
| `sudo topiko-backup run --profile b1` | Run a backup now; process pending archives first. |
| `sudo topiko-backup retry --profile b1` | Retry pending uploads only. |
| `sudo topiko-backup test --profile b1` | Test SSH connection and try schedule synchronization. |
| `sudo topiko-backup heartbeat --profile b1` | Send status and schedule now; ensure independent timer. |
| `sudo topiko-backup config --profile b1` | Edit advanced profile settings. |
| `sudo topiko-backup enable --profile b1` | Enable scheduled backups for the profile. |
| `sudo topiko-backup disable --profile b1` | Disable scheduled backups; manual runs remain possible. |
| `sudo topiko-backup key --profile b1` | Display the source public SSH key (copy the whole line). |
| `sudo topiko-backup export-config --profile b1` | Export JSON configuration without Telegram credentials. |
| `sudo topiko-backup configure /root/client.json` | Install a profile noninteractively from JSON. |
| `sudo topiko-backup telegram-test --profile b1` | Identify the bot and test message delivery. |
| `sudo topiko-backup restore ARCHIVE TARGET` | Restore an archive into a separate staging directory. |

### DESTINATION only — receives backups

| Command | Function |
|---|---|
| `sudo topiko-backup init --storage /backups --cleanup 03:00` | Initialize destination noninteractively. |
| `sudo topiko-backup register` | Register a SOURCE server interactively. |
| `sudo topiko-backup register --advanced` | Register a source with advanced limits and retention. |
| `sudo topiko-backup register --file /root/source.json` | Register a source from JSON. |
| `sudo topiko-backup config b1` | Edit registered source configuration, key and retention. |
| `sudo topiko-backup list b1` | List stored archives for a source. |
| `sudo topiko-backup verify b1` | Recompute and verify stored SHA256 hashes. |
| `sudo topiko-backup export b1 FILENAME /root/recovery.tar.zst` | Export one verified archive for administrative recovery. |
| `sudo topiko-backup maintenance` | Run retention cleanup now. |
| `sudo topiko-backup monitor` | Evaluate monitoring alerts immediately. |
| `sudo topiko-backup monitor-status [SOURCE]` | Show synced schedule, tracked deadline, heartbeat age and warnings. |
| `sudo topiko-backup enable b1` | Allow uploads from a registered source. |
| `sudo topiko-backup disable b1` | Block uploads from that source; keep its archives. |
| `sudo topiko-backup fingerprint` | Print the destination SSH host fingerprint. |
| `sudo topiko-backup telegram-test b1` | Identify the bot and test notification for the source. |

### Command options

| Command | Function |
|---|---|
| `--role source / --role destination` | Choose the role explicitly; use with the installer before setup or for role-specific help. |
| `--profile NAME` | Select a SOURCE backup profile. |
| `--skip-packages` | Skip dependency installation in setup/configure/init; use only if all prerequisites are installed. |
| `--advanced` | Advanced DESTINATION source registration. |
| `--file FILE` | Use a JSON registration file with DESTINATION register. |
| `--storage PATH / --cleanup HH:MM` | Set vault path and daily cleanup time with DESTINATION init. |
| `--identity FILE / --member PATH` | Restore with an age identity or select archive members; --member can be repeated. |
| `--quiet` | Suppress normal output for check-updates and use its cached-check behavior. |
| `--scheduled` | Internal scheduled-run flag (SOURCE run); not needed for manual backup. |

Internal commands: `tick` (SOURCE cron dispatcher) and `daemon` (DESTINATION receiver service) are not intended for manual operation. To view help before installation, run `sudo bash topiko-backup.sh --role source --help` or `sudo bash topiko-backup.sh --role destination --help` after verifying the file.

## Upgrade from 1.1.0 to 1.2.0 — signed GitHub update

Do not uninstall. Wait for running backups to finish; independently preserve configuration, keys and at least one tested archive. Update DESTINATION first, then each SOURCE. The v1.1.0 updater already expects `topiko-backup.sh` and verifies the signed release. Confirm the new version only if the release and signature are valid.

```bash
# DESTINATION first
sudo topiko-backup check-updates
sudo topiko-backup update-github
sudo topiko-backup --version
sudo topiko-backup status
# Each SOURCE afterwards
sudo topiko-backup check-updates
sudo topiko-backup update-github
sudo topiko-backup --version
sudo topiko-backup heartbeat --profile b1
sudo topiko-backup test --profile b1
```

The heartbeat timer is also installed on the next source Cron tick; the explicit `heartbeat` command initializes it immediately. On DESTINATION, `sudo topiko-backup monitor-status b1` should show the synchronized schedule; use `config b1` if you want to enable alerts and Telegram. Existing settings and archives are retained. Rollback to 1.1.0 restores the previous executable and keeps the archive format, configuration and monitoring settings. The new status-only fields are ignored by 1.1.0. A rollback to a version older than 1.1.0 removes the independent source heartbeat units and resets the newer destination monitoring timeouts. Alerts previously disabled remain disabled on upgrade.

## Legacy upgrade from 1.0.0 / 1.0.1 (one-time, no reinstall)

The legacy updater expects different asset names. Version 1.0.2 and later distribute only `topiko-backup.sh`. Upgrade once using the existing **local update** command; future signed updates use the unified asset. The new installer contains both legacy role markers so the old role validation can accept it. Do not uninstall first. Wait until uploads are idle; make an independent backup of the existing archives, app config and keys before the change. Verify the signed manifest on a trusted admin computer and use the exact SHA256 from it, not a value copied from an unverified download.

```bash
# DESTINATION, using the existing installed command
sudo topiko-backup-server update /root/topiko-backup.sh VERIFIED_SHA256
sudo topiko-backup-server status
sudo topiko-backup-server --version
# The status command also activates the common command alias on upgraded destinations.
sudo topiko-backup status

# SOURCE, after checking the destination receiver
sudo topiko-backup update /root/topiko-backup.sh VERIFIED_SHA256
sudo topiko-backup --version
sudo topiko-backup test --profile b1
sudo topiko-backup run --profile b1
```

Use the same file and hash on both. Existing configuration, profiles, SSH keys, pins, signing trust, cron and archives remain unchanged. The receiver is restarted by the destination update; a restart failure attempts restoration of the previous executable. Existing 1.0.1 archives and older legacy long names are supported. Live legacy migration and restart still require testing.

## GitHub updates and rollback

Source menu **13**, destination menu **11**: Check updates / rollback. On either role:

| Command | Function |
|---|---|
| `sudo topiko-backup check-updates` | Check GitHub for a newer published numeric version (including pre-releases) |
| `sudo topiko-backup update-github` | Download and install a signed unified update after approval |
| `sudo topiko-backup update FILE SHA256` | Manually install a locally obtained verified release |
| `sudo topiko-backup rollback` | Restore previous installed executable, preserving configuration |
| `sudo topiko-backup trust-release-key FILE` | Optional manual enrollment for advanced recovery or intentional trust change |

Version checks are cached for about 24 hours; no unattended code installation. Fresh installations do not require the user to create or manually enroll a release key: at the first signed GitHub update, the program fetches `topiko-release.pub` from the target release or the v1.0.1 release, verifies its ED25519 fingerprint against the maintainer's pinned value, and stores the public key in root-only configuration. Previously enrolled keys are preserved. The pinned fingerprint is:

```text
SHA256:eGdqiErp6FSxPlctrr681xIwoqR8kfJ7BAiYw75GK4o
```

A different key, unavailable key without prior enrollment, invalid signature, hash mismatch, missing required assets, wrong version or syntax causes refusal. Manual trust enrollment is an explicit advanced action and must be independently verified. OpenSSH needs `ssh-keygen -Y verify`. The public signing key is not a backup authentication key. Never download a replacement and trust it blindly. Only the maintainer holds the signing private key. The first 1.0.1 → 1.0.2 migration uses the local verified method above.

### Publish a signed release (maintainer only)

Use the existing signing key on a trusted development computer; do not generate a different key for every version. In the extracted project directory:

```bash
sha256sum -c SHA256SUMS
# If you intentionally change the executable, regenerate the manifest before signing:
# sha256sum topiko-backup.sh > SHA256SUMS
env -u SSH_AUTH_SOCK -u SSH_AGENT_PID SSH_ASKPASS_REQUIRE=never \
  ssh-keygen -Y sign -f ~/.ssh/topiko-release-signing -n topiko-backup-release SHA256SUMS
cp ~/.ssh/topiko-release-signing.pub ./topiko-release.pub
ssh-keygen -lf topiko-release.pub
```

The fingerprint must match the pin above. Verify the signature (create a private temporary directory):

```bash
verify_dir=$(mktemp -d)
printf 'topiko-release %s\n' "$(cat topiko-release.pub)" > "$verify_dir/allowed"
ssh-keygen -Y verify -f "$verify_dir/allowed" -I topiko-release \
  -n topiko-backup-release -s SHA256SUMS.sig < SHA256SUMS
rm -f "$verify_dir/allowed"
rmdir "$verify_dir"
```

Commit the eight project files to `main`. No installer rename is needed when upgrading from 1.1.0. If the two old installers (`source.sh`, `destination.sh`) are still present, remove them from `main` only. Keep earlier release tags/assets intact. Create the tag `v1.2.0` from the final commit, mark it a pre-release until live testing is complete, attach `topiko-backup.sh`, `SHA256SUMS`, `SHA256SUMS.sig`, `topiko-release.pub`, and optionally the distribution ZIP. The ZIP is not covered by the executable-only manifest. GitHub commit signing is not a substitute for this asset signature. Never publish the signing private key, backup private keys, live configs, Telegram tokens or actual backups. This package is unsigned until the maintainer signs it.

## Enable / Disable versus complete uninstall

- SOURCE menu **9**: toggle automatic backups for the selected profile. Manual runs remain possible; configuration, key, pending files and archives are retained.
- DESTINATION menu **7**: toggle upload permission for a registered source. Other sources and the receiver continue to operate; existing archives and retention settings are retained. Automatic retention can continue for a disabled source.
- SOURCE menu **14** / DESTINATION menu **12**: complete uninstall. Type `UNINSTALL` exactly; Enter defaults to `CANCEL`. Active root operations can prevent removal until they finish. Stop any other administrative menus first.
- Source removes the installed executable, saved role, cron, configuration, SSH key/pins, signing trust, logs and managed runtime state. Existing locally retained and pending archives (and their job metadata) move under `/var/lib/topiko-backup-preserved/<UTC-time>-<id>/`. Remote archives are untouched. Custom temporary directories outside managed state are not recursively deleted.
- Destination stops/removes its receiver service and schedule, revokes managed keys, removes verified managed accounts and group, removes only the exact marked SSH block with config validation/reload, and removes configuration, logs, signing trust, role and program. Registered archive directories including hidden metadata move into `<storage>/.preserved-<UTC-time>-<id>/` in the same vault. Old archives there are not subject to the new installation's automatic retention. The vault marker and unrelated files are preserved. Use `ls -la` to see these folders. If a managed account, directory, SSH block or filesystem move is unsafe, uninstall stops rather than destroying data; inspect the error and retry.
- Installed system packages, the system's normal SSH service, downloaded installer and administrator-owned files are not removed. After full uninstall, start setup again, select the role, generate/register keys and enter fresh settings. Retained archives are not automatically imported into the new retention cycle. To restore them, use independent administrator access and the safe restore command.

## Archive filenames and metadata

New archives on a 1.0.1 or later destination look like `2026-12-03_00-30-00Z_8a7b6c5d4e3f.tar.zst`. The parent directory identifies the source, `Z` denotes UTC, and the final short suffix prevents collisions. The root-owned hidden `.meta-<archive>.json` sidecar records the full job ID, SHA256, size and format. Keep it alongside the archive when moving an entire vault. Existing 1.0.0 long filenames are recognized without migration. The `list`, `verify`, `export` and retention operations handle both formats. Missing or inconsistent metadata causes an error instead of silently ignoring the archive. Do not manually rename archives or remove sidecars. Exported standalone recovery files do not require a sidecar to restore.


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
sudo bash topiko-backup.sh --role source restore /root/recovery.tar.zst /root/restore-staging
# Optional select only a relative member/prefix (e.g. etc/openvpn):
sudo bash topiko-backup.sh --role source restore /root/recovery.tar.zst /root/restore-selected --member etc/openvpn
# Encrypted file (on the recovery machine only):
sudo bash topiko-backup.sh --role source restore /root/recovery.tar.zst.age /root/restore-encrypted --identity /root/recovery-key.txt
```

The target must be a new root-owned directory with safe parents. Safe staging extracts regular files and directories only; symlinks, hardlinks, special devices and privileged metadata are not applied. Review staged data before transferring files to a service. To perform a full-fidelity restore of trusted data, inspect the archive and use distribution-specific GNU tar and database restore procedures in an isolated recovery environment; never automatically extract a potentially malicious source archive as root over a live filesystem. A SHA256 match alone does not prove a backup is logically correct or free of malware.

## Security model and SSH changes

The server installs a dedicated `topiko-upload` group and a restricted login-shell executable for each source. It appends a marked `Match Group topiko-upload` block to standard `/etc/ssh/sshd_config`, disables password and forwarding access for that group, restricts authentication to its authorized keys and forces a fixed command. The existing config is backed up under `/etc/topiko-backup-server/sshd_config.before-topiko`, the candidate is tested with `sshd -t`, and the service is reloaded (rollback attempted on failure). The effective SSH configuration is checked at source registration for a representative connection. Unusual pre-existing `Match`, Include, custom service/config, external identity providers, PAM or SELinux policies need administrator review. Do not disable SELinux or weaken SSH settings to make it work. If needed, use the console to restore the saved original config (review any later admin changes first). Keep the marked block at the end of the configuration. Complete uninstall removes verified managed upload accounts and only the exact Topiko SSH block. If the block was modified or account identity is unexpected, it refuses unsafe cleanup. Keep independent administrator access during installation and removal.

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
sudo bash topiko-backup.sh --role destination init --storage /backups --cleanup 03:00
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

Generate the profile's public key first (requires OpenSSH client installed): `sudo bash topiko-backup.sh --role source key --profile b1`. Register it at the destination, then run `sudo bash topiko-backup.sh --role source configure /root/client.json`. Use `--skip-packages` with setup/configure/init only if you have already installed all requirements. The destination will not accept an unregistered key; the client pins the host before saving the configuration.

## Installed paths

Saved role: `/etc/topiko-backup.role`. On the destination, `/usr/local/sbin/topiko-backup` aliases `/usr/local/sbin/topiko-backup-server`.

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
