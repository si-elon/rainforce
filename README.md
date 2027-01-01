# Rainforce

Rainforce is a SAT and IELTS Academic learning application deployed as one unified Docker Compose stack:

- Astro 7.5.8 frontend
- Go 1.27.5 API
- PostgreSQL 19.0

The frontend and API containers are stateless. PostgreSQL persists in the `rainforce_postgres_data` named volume.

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

Deploy this repository with the root `compose.yaml`. Configure the variables from `.env.example` in Coolify, replace localhost URLs with public HTTPS URLs, configure CORS, and keep PostgreSQL reachable only on the private Compose network.

Use the same image definitions and Compose file for local and Coolify deployments. Do not add environment-specific Compose files or duplicate Dockerfiles.
