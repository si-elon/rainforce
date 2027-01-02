# Rainforce

Rainforce is a locally hosted SAT and IELTS Academic learning application. The
frontend runs on `127.0.0.1:4173`, the Go backend runs on `127.0.0.1:8080`, and
study data is stored in PostgreSQL.

## Run from a checkout

Install Go 1.27.5 or later, Node.js 24 or later, npm, and PostgreSQL. Create a
local role and database, then set the matching connection string:

```bash
sudo -u postgres createuser --pwprompt rainforce
sudo -u postgres createdb --owner=rainforce rainforce
cp .env.example .env
```

Edit `.env` and set `POSTGRES_PASSWORD` and `DATABASE_URL` to the password you
chose. Then install frontend dependencies and start Rainforce:

```bash
(cd frontend && npm ci)
set -a
source .env
set +a
./scripts/run-local.sh
```

Open [http://127.0.0.1:4173](http://127.0.0.1:4173). The app and API bind only to
loopback. Stop both processes with `Ctrl-C`. The database and study progress
remain in the local PostgreSQL database.

## Install as a user service

On Linux x86-64 (AMD64) with a logged-in systemd user session, the installer
downloads a prebuilt bundle from the latest GitHub release and starts
`rainforce.service`. The bundle includes the Go backend, Astro frontend, Node.js
runtime, and a private PostgreSQL server and database. You do not need to install
Go, Node.js, npm, or PostgreSQL or configure a database connection:

```bash
curl -fsSL https://raw.githubusercontent.com/si-elon/rainforce/main/scripts/install.sh | bash
```

The installer needs an internet connection to download the release and a
systemd user session, but does not compile the app, install system packages, or
require root. PostgreSQL data is kept privately in
`$XDG_DATA_HOME/rainforce-data` (default: `~/.local/share/rainforce-data`) and
survives updates and uninstalling the app. The release bundle and private
environment file are stored in
`$XDG_DATA_HOME/rainforce` (default: `~/.local/share/rainforce`); the user unit
is stored in `$XDG_CONFIG_HOME/systemd/user/rainforce.service` (default:
`~/.config/systemd/user/rainforce.service`). Re-run the command to install the
latest release. Pushing a `v*` tag builds one Linux x86-64 (AMD64) release
bundle and attaches it to that GitHub release. To use an existing PostgreSQL
database instead of the bundled one, export its `DATABASE_URL` before running
the installer; it will be saved to the private environment file.

Running from a source checkout is the developer setup and still requires Go,
Node.js, npm, and a running PostgreSQL database as described above.

## Uninstall

The uninstaller removes Rainforce's user service and locally installed files.
It preserves the PostgreSQL database and all unrelated system resources. To run
it, use a terminal and type `yes` at the confirmation prompt:

```bash
curl -fsSL https://raw.githubusercontent.com/si-elon/rainforce/main/scripts/uninstall.sh | bash
```

To permanently remove study data, remove `$XDG_DATA_HOME/rainforce-data` when
using the bundled database; for an external database, drop it with
`dropdb rainforce`.
