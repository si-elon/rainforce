# Rainforce

Rainforce is a SAT and IELTS Academic learning application deployed as one unified Docker Compose stack:

- Astro 7.5.8 frontend
- Go 1.27.5 API
- PostgreSQL 19.0

The frontend and API containers are stateless. PostgreSQL persists in the `rainforce_postgres_data` named volume.

## Install or update on Linux

For a Linux desktop with a logged-in systemd user session, Docker Engine, and the Docker Compose v2 plugin, run:

```bash
curl -fsSL https://raw.githubusercontent.com/si-elon/rainforce/main/scripts/install.sh | bash
```

The installer pulls the latest prebuilt `main` images from GHCR, creates a private `.env` with a random PostgreSQL password, starts the user-level `rainforce.service`, checks the app, and opens `http://localhost:4321`. It does not install Docker or require root. The app binds to loopback; PostgreSQL is not published to the host.

Re-run the same command to update the app. Updates preserve the PostgreSQL data volume. The installation and credentials are stored in `$XDG_DATA_HOME/rainforce` (default: `~/.local/share/rainforce`); the user service is stored in `$XDG_CONFIG_HOME/systemd/user/rainforce.service` (default: `~/.config/systemd/user/rainforce.service`).

The GHCR packages must be public for anonymous installs. After the first image-publishing workflow run, verify that both Rainforce packages allow public pulls.

## Completely uninstall Rainforce

Run this command in a terminal and type `yes` at the confirmation prompt:

```bash
curl -fsSL https://raw.githubusercontent.com/si-elon/rainforce/main/scripts/uninstall.sh | bash
```

Uninstall permanently deletes the PostgreSQL data volume, Rainforce's local installation and credentials, and known legacy SQLite data and service files. No backup is created and legacy SQLite data is not migrated. Docker itself and unrelated containers, images, volumes, and services are left alone. A non-interactive invocation or declining the prompt makes no changes.

The current container installation requires a running Docker daemon to remove its resources; otherwise the uninstaller refuses to remove files. A SQLite-only legacy install can still have its known user services and local data removed without Docker, but the command will report that Docker resources could not be inspected. If a Rainforce image tag is still used by another container, Docker will refuse to remove that tag and the uninstaller will report it.

## Local testing

```bash
cp .env.example .env
docker compose config
docker compose up --build
```

Open:

- Application: `http://localhost:4321`
- API: `http://localhost:8080`
- Health: `http://localhost:8080/api/health`

Stop the stack without deleting study data:

```bash
docker compose down
```

The following command permanently deletes PostgreSQL data:

```bash
docker compose down -v
```

## Coolify deployment

Deploy this repository with the root `compose.yaml`. Configure the variables from `.env.example` in Coolify, replace localhost URLs with public HTTPS URLs, set `PUBLISHED_BIND_ADDRESS=0.0.0.0`, configure CORS, and keep PostgreSQL reachable only on the private Compose network. Change the example database password before deployment.

Use the same image definitions and Compose file for local and Coolify deployments. Do not add environment-specific Compose files or duplicate Dockerfiles.
