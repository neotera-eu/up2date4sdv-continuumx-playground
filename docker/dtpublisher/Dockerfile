# Optional Device Twins Resources Publisher (ContinuumX CID 93).
# Build context is docker/dtpublisher/; ContinuumX source must be in .src/
# (make build dtpublisher clones it). Not part of the default stack.

FROM docker.io/library/golang:1.23.12-alpine3.21 AS builder

ARG GO_LDFLAGS=

WORKDIR /src
COPY .src/ ./

# ContinuumX uses go.work + vendor; match their documented build mode.
RUN GOWORK=off CGO_ENABLED=0 go build -mod=vendor -o /usr/local/bin/dtpublisher \
      -ldflags "$GO_LDFLAGS -w -s" \
      ./cloud/cmd/dtpublisher

FROM docker.io/library/alpine:3.21

RUN apk add --no-cache ca-certificates wget \
 && adduser -D -u 65532 -g 65532 -H -s /sbin/nologin nonroot \
 && mkdir -p /etc/dtpublisher

COPY --from=builder /usr/local/bin/dtpublisher /usr/local/bin/dtpublisher
COPY entrypoint.sh /usr/local/bin/dtpublisher-entrypoint.sh
COPY config.yaml /etc/dtpublisher/config.yaml

RUN chmod 755 /usr/local/bin/dtpublisher /usr/local/bin/dtpublisher-entrypoint.sh \
 && chmod 644 /etc/dtpublisher/config.yaml

USER 65532:65532

EXPOSE 8443 8080

HEALTHCHECK --interval=15s --timeout=5s --retries=10 --start-period=30s \
  CMD wget -qO- http://127.0.0.1:8080/healthz || exit 1

ENTRYPOINT ["/usr/local/bin/dtpublisher-entrypoint.sh"]
