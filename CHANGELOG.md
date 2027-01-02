# Changelog

## [0.2.1] - 2027-01-02

### Added

- Astro-rendered study dashboard with server-side data loading and accessible retry state.
- PostgreSQL 17 to 19.0 data migration during upgrades, retaining the original cluster for rollback.

### Changed

- One-command Linux install now bundles PostgreSQL 19.0 and preserves configured runtime ports and URLs across updates.
- Local startup loads `.env` directly; Astro 7.5.8 and Go 1.27.5 remain the pinned framework and backend versions.

## [0.2.0] - 2027-01-02

### Added

- Self-contained Linux x86-64 release installs with bundled Node.js and PostgreSQL; no separate Go, Node.js, npm, or PostgreSQL installation is needed.
- A private PostgreSQL database initialized on first launch and preserved across app updates and uninstall.

### Changed

- Release startup uses the bundled database by default; a supplied `DATABASE_URL` continues to select an external PostgreSQL database.
