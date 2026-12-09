# The Overlift image: the single binary production runs (migrations, seed
# data and the built frontend are all embedded) on a minimal non-root base.
# CI builds it for linux/amd64 and linux/arm64 and pushes it to
# ghcr.io/uranury/oci-platform; local/compose.yaml builds it from the checkout.
# Config is environment variables only (internal/config, .env.example):
# nothing secret is baked in.
#
#   docker build -t overlift .                                    # this machine's arch
#   docker buildx build --platform linux/amd64,linux/arm64 .      # both, as CI does
#
# Multi-arch without emulation: the web and build stages run on the build
# machine's own platform ($BUILDPLATFORM) and Go cross-compiles for the
# target, so only the final COPY differs per architecture.

ARG GO_VERSION=1.26
# Keep the major in step with web/.nvmrc.
ARG NODE_VERSION=22

# The Vite/Svelte frontend; its output is embedded by web/embed.go and is the
# same for every architecture.
FROM --platform=$BUILDPLATFORM node:${NODE_VERSION}-alpine AS web
WORKDIR /src/web
COPY web/package.json web/package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci
COPY web/ ./
RUN npm run build

FROM --platform=$BUILDPLATFORM golang:${GO_VERSION}-alpine AS build
ARG TARGETOS
ARG TARGETARCH
WORKDIR /src
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download
COPY . .
COPY --from=web /src/web/dist/app ./web/dist/app
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags="-s -w" -o /out/app ./cmd/app

# Runs as uid 65532 (nonroot), with no shell or package manager.
FROM gcr.io/distroless/static-debian12:nonroot
ARG VERSION=dev
ARG REVISION=unknown
LABEL org.opencontainers.image.title="overlift" \
      org.opencontainers.image.description="Overlift, a workout log: Go API with the web app embedded" \
      org.opencontainers.image.source="https://github.com/Uranury/oci-platform" \
      org.opencontainers.image.licenses="AGPL-3.0-or-later" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${REVISION}"
COPY --from=build /out/app /app
# The app binds 127.0.0.1 by default; inside a container it must listen on
# all interfaces for the published port to reach it.
ENV LISTEN_HOST=0.0.0.0 PORT=8080
EXPOSE 8080
ENTRYPOINT ["/app"]
