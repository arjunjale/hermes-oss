# Hermes: one image with the web app built in.
#   docker build -t hermes .
# Stage 1 builds the React app, stage 2 embeds it in the Go binary, stage 3 is a
# distroless image with nothing but that binary (no shell, runs as nonroot).

FROM node:24-alpine AS web
WORKDIR /src/design
RUN corepack enable
COPY design/package.json design/pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile
COPY design/ ./
RUN pnpm test && pnpm build

FROM golang:1.26-alpine AS server
WORKDIR /src/server
COPY server/go.mod server/go.sum ./
RUN go mod download
COPY server/ ./
COPY --from=web /src/design/dist ./web/dist
COPY --from=web /src/design/dist-share ./web/share
RUN go vet ./... && go test ./... && \
    CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/hermes .

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=server /out/hermes /hermes
ENV HERMES_ENV=prod HERMES_DATA=/data/live HERMES_LAKE=/data/lake \
    HERMES_PUBLIC_ADDR=:8100 HERMES_ADMIN_ADDR=:8101
EXPOSE 8100 8101
HEALTHCHECK --interval=30s --timeout=3s CMD ["/hermes", "health"]
ENTRYPOINT ["/hermes"]
