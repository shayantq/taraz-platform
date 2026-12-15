FROM golang:1.26.12-bookworm@sha256:3b99e9aac875be108f84977411858dff8155b1ee26f154a4c025139f7b3353ff AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download
COPY . .
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build \
    go test ./... && CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/taraz-api .

FROM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates chromium-headless-shell fonts-noto-core \
    && rm -rf /var/lib/apt/lists/* \
    && install -d -o 10001 -g 10001 /home/taraz
COPY --from=build /out/taraz-api /usr/local/bin/taraz-api
ENV HOME=/home/taraz
USER 10001:10001
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/taraz-api"]
