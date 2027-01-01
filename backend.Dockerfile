FROM golang:1.27.5 AS build
WORKDIR /src
COPY backend/go.mod backend/go.sum* ./
RUN go mod download
COPY backend/ ./
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/rainforce-api ./cmd/rainforce-api

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/rainforce-api /rainforce-api
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/rainforce-api"]
