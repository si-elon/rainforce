# Changelog

## [0.2.0] - 2027-01-02

### Added

- Self-contained Linux x86-64 release installs with bundled Node.js and PostgreSQL; no separate Go, Node.js, npm, or PostgreSQL installation is needed.
- A private PostgreSQL database initialized on first launch and preserved across app updates and uninstall.

### Changed

- Release startup uses the bundled database by default; a supplied `DATABASE_URL` continues to select an external PostgreSQL database.
