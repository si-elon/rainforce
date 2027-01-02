# Rainforce

Rainforce is a locally hosted SAT and IELTS Academic learning application. The
frontend runs on `127.0.0.1:4173`, the Go API runs on `127.0.0.1:8080`, and data
is stored in a PostgreSQL database on the host.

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

On Linux with a logged-in systemd user session, the installer downloads the
prebuilt bundle for Linux x86-64 (AMD64) from the latest GitHub release and starts
`rainforce.service`. It requires Node.js 24 or later, a running local
PostgreSQL server, and a configured database as described above. Go and npm are
only needed to run from a source checkout, not to install a release:

```bash
curl -fsSL https://raw.githubusercontent.com/si-elon/rainforce/main/scripts/install.sh | bash
```

The installer does not compile or bundle the application on the host and does
not require root. The release bundle and private environment file are stored in
`$XDG_DATA_HOME/rainforce` (default: `~/.local/share/rainforce`); the user unit
is stored in `$XDG_CONFIG_HOME/systemd/user/rainforce.service` (default:
`~/.config/systemd/user/rainforce.service`). Re-run the command to install the
latest release. Pushing a `v*` tag builds one Linux x86-64 (AMD64) release
bundle and attaches it to that GitHub release. If the PostgreSQL credentials are
not the example values, export the correct `DATABASE_URL` before running the
installer; it will save it to the private environment file.

## Uninstall

The uninstaller removes Rainforce's user service and locally installed files.
It preserves the PostgreSQL database and all unrelated system resources. To run
it, use a terminal and type `yes` at the confirmation prompt:

```bash
curl -fsSL https://raw.githubusercontent.com/si-elon/rainforce/main/scripts/uninstall.sh | bash
```

To permanently remove study data too, drop the local PostgreSQL database
separately with `dropdb rainforce`.
