# Changelog

## 1.2.0 — Backup overview & clearer setup (pre-release)

- Guided two-terminal SSH key exchange: green section borders, highlighted unchanged copyable keys/fingerprints, explicit registration confirmation and receiver test before saving a new schedule or offering the first backup.
- One-line backup overview per profile/source; SOURCE option 19 and DESTINATION option 16 provide detailed color-highlighted status. Existing option numbers remain intact.
- Authenticated, read-only aggregate archive count, bytes and last timestamp for the requesting source only; older/unavailable destinations report unknown/partial statistics.
- Dynamic binary size units and server-local display/log timestamps, retaining UTC internally and in archive names.
- Cleaner Telegram messages with a few relevant emoji; verified existing default 60-minute grace and 24-hour reminder without changing configured values.
- No changes to upload rate limits, retries, compression, retention, archive format or signed update mechanism.
- Updated both READMEs and version-pinned install links. Local tests only; real SSH/systemd/Telegram integration and security audit remain outstanding.

## 1.1.0 — Schedule sync & independent monitoring (pre-release)

- Added authenticated, bounded status and schedule reporting over the existing restricted SSH ping; no reverse SSH, shell, new listening port or remote control of retention.
- Added independent SOURCE systemd heartbeat timer, immediate refresh on configuration changes, `heartbeat` and DESTINATION `monitor-status` commands.
- Added deadline + configurable grace, heartbeat timeout, legacy interval fallback, Cron-health reporting, deduplicated alerts and recovery notices.
- Added explicit reuse of Telegram credentials from another local profile with hidden token; destination receipt notifications remain optional.
- Separated key/fingerprint instructions by machine and exact copyable command; expanded `--help` and appended monitoring menu entries.
- Preserved existing archive formats and signed GitHub updater; upgrade DESTINATION first, then SOURCE from 1.0.2.
- Updated both READMEs with Quick Install, verified installation, command tables, monitoring and release workflow.
- Local verification only; live SSH/systemd/Cron/Telegram and release signing by maintainer remain required.

## 1.0.2 — Pre-release / release candidate

- Replaced two distribution installers with one `topiko-backup.sh`; role detection and persistent role choice, shared installed menu command on both machines, legacy restricted receiver path retained.
- Added Telegram bot `getMe`, exact bot link and Start guidance, confirmation before test message, sanitized errors and test commands on both roles.
- Improved terminal presentation, status colors and source/destination prompts (exact source profile public-key command and key types).
- Separated per-profile/source Enable/Disable from complete uninstall; explicit `UNINSTALL` confirmation, preserved local/pending and destination vault archives, removed managed installation state and checked SSH account/config cleanup.
- Added automatically pinned maintainer signing-key enrollment for fresh installs; existing trust retained. One-time verified local migration from 1.0.1; subsequent GitHub updates use a single asset.
- Destination setup restarts/checks receiver after installation to avoid leaving an old daemon running.
- Updated both READMEs with setup, upgrade, retention, Telegram, uninstall and release instructions.
- Local tests cover the unified CLI, compression, upgrade validation, mocked Telegram/key bootstrap and archive-preserving uninstall. Live systemd/SSH/Telegram integration and security audit remain outstanding.

## 1.0.1 — Release candidate

- Renamed distributed installers: `source.sh` (previously `client.sh`) and `destination.sh` (previously `server.sh`). Existing installed command names and configuration paths are unchanged.
- Added clear source/destination terminal guidance and explicit public-key/fingerprint copy instructions. Initial destination setup defaults to deferring source registration. The public-key command selects an existing profile when no profile is specified.
- Fixed Enter handling for false and numeric zero defaults in both installers.
- Added readable destination filenames with protected SHA256/job metadata; retained legacy filename support for listing, export, verification, duplicate detection and retention.
- Added public GitHub release checks (roughly daily), cached menu notices, explicitly approved signed-asset updates, role/version/syntax checks and signing-key enrollment. No unattended code installation.
- Added previous executable rollback, including conversion of new destination filenames for rollback to 1.0.0. Added receiver restart check for updates performed using 1.0.1 or later.
- Improved English README and added Persian README, including installation, existing-install upgrade, troubleshooting, and maintainer release-signing instructions.
- Live integration and independent security audit remain outstanding; see TEST_REPORT.md.

## 1.0.0 — Initial release candidate

- Independent self-contained source and destination scripts with Normal/Advanced setup and CLI management.
- Full TAR backups, five compression choices, optional age encryption and database dumps.
- Dedicated restricted SSH identities, isolated receiver and root-only vault; verified SHA256 transfer, atomic commit and idempotent retry.
- Cron scheduling, profile locks, retry queue, multiple profiles and destinations, retention, quota, rate limits, disk reserve, rotating logs, optional Telegram alerts.
- Administrative listing/export, safe staging restore, verified local-file updates and repair.
- Local tests passed; the maintainer subsequently reported a successful real-server backup. Full live SSH/systemd/cron integration and independent security testing remain to be done.
