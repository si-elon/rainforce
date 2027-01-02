# Rainforce

Rainforce is a SAT and IELTS Academic learning application deployed as one Docker container:

- Astro 7.5.8 frontend
- Go 1.27.5 backend
- PostgreSQL 19.0

The frontend, Go backend, and PostgreSQL run together in one Docker container. Only the Rainforce app port is published; the backend and database stay private inside that container. PostgreSQL persists in the `rainforce_postgres_data` named volume. On an empty database, Rainforce seeds the included 19-day campaign, 26 topics, 111 questions, and 380 vocabulary entries; subsequent starts preserve the saved data.

## Install or update on Linux

For a Linux desktop with a logged-in systemd user session, Docker Engine, and the Docker Compose v2 plugin, run:

```bash
curl -fsSL https://raw.githubusercontent.com/si-elon/rainforce/main/scripts/install.sh | bash
```

The installer pulls the latest prebuilt `main` image from GHCR, creates a private `.env` with a random PostgreSQL password, starts the user-level `rainforce.service`, checks the app, and opens `http://localhost:4321`. It does not install Docker or require root. The app binds to loopback; PostgreSQL is not published to the host.

Re-run the same command to update the app. Updates preserve the PostgreSQL data volume. The installation and credentials are stored in `$XDG_DATA_HOME/rainforce` (default: `~/.local/share/rainforce`); the user service is stored in `$XDG_CONFIG_HOME/systemd/user/rainforce.service` (default: `~/.config/systemd/user/rainforce.service`).

The `ghcr.io/si-elon/rainforce` package must allow public pulls for anonymous installs. After the image-publishing workflow succeeds, verify that the package is public. If installation reports that GHCR denied the pull, check that the `main` tag was published and that the package allows public pulls.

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

Open the application at `http://localhost:4321`.

Stop the stack without deleting study data:

```bash
docker compose down
```

The following command permanently deletes PostgreSQL data:

```bash
docker compose down -v
```

## Coolify deployment

Deploy this repository with the root `compose.yaml`. Configure the variables from `.env.example` in Coolify, set `PUBLISHED_BIND_ADDRESS=0.0.0.0`, and publish only the frontend port through the reverse proxy. The backend and PostgreSQL remain private inside the container. Change the example database password before deployment.

Use the same image definitions and Compose file for local and Coolify deployments. Do not add environment-specific Compose files or duplicate Dockerfiles.
