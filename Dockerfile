FROM node:24-bookworm-slim AS frontend-build
WORKDIR /app
COPY frontend/package.json frontend/package-lock.json* ./
RUN npm ci
COPY frontend/ ./
COPY rainforce/data/ ./content-data/
RUN RAINFORCE_CONTENT_DIR=/app/content-data node --experimental-strip-types scripts/export-content.mjs
RUN npm run build

FROM golang:1.27.5 AS backend-build
WORKDIR /src
COPY backend/go.mod backend/go.sum* ./
RUN go mod download
COPY backend/ ./
COPY --from=frontend-build /app/content-seed.json ./cmd/rainforce-api/content-seed.json
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/rainforce-api ./cmd/rainforce-api

FROM postgres:19.0

COPY --from=frontend-build /app/content-seed.json /opt/rainforce/content-seed.json
COPY --from=backend-build /out/rainforce-api /usr/local/bin/rainforce-api
COPY --from=frontend-build /app/node_modules /opt/rainforce/frontend/node_modules
COPY --from=frontend-build /app/dist /opt/rainforce/frontend/dist
COPY --from=frontend-build /app/package.json /opt/rainforce/frontend/package.json
COPY --from=node:24-bookworm-slim /usr/local/bin/node /usr/local/bin/node
COPY scripts/docker-entrypoint.sh /usr/local/bin/rainforce-entrypoint

RUN chmod 0755 /usr/local/bin/rainforce-api /usr/local/bin/rainforce-entrypoint

ENV GO_API_HOST=127.0.0.1
ENV GO_API_PORT=8080
ENV FRONTEND_HOST=0.0.0.0
ENV FRONTEND_PORT=4321
ENV RAINFORCE_CONTENT_SEED=/opt/rainforce/content-seed.json
ENV POSTGRES_HOST_AUTH_METHOD=scram-sha-256

EXPOSE 4321

ENTRYPOINT ["/usr/local/bin/rainforce-entrypoint"]
