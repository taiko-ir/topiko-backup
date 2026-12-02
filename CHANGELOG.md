# Changelog

## 1.0.0 — Initial release candidate

- Independent self-contained source and destination scripts with Normal/Advanced setup and CLI management.
- Full TAR backups, five compression choices, optional age encryption and database dumps.
- Dedicated restricted SSH identities, isolated receiver and root-only vault; verified SHA256 transfer, atomic commit and idempotent retry.
- Cron scheduling, profile locks, retry queue, multiple profiles and destinations, retention, quota, rate limits, disk reserve, rotating logs, optional Telegram alerts.
- Administrative listing/export, safe staging restore, verified local-file updates and repair.
- Local tests passed; live SSH/systemd/cron integration, optional dependencies and distribution-specific behavior remain to be tested before production deployment.
