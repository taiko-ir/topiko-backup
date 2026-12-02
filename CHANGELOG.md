# Changelog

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
