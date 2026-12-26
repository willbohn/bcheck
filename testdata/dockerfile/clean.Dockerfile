# syntax=docker/dockerfile:1
ARG BASE_IMAGE=alpine:3.20
FROM scratch AS empty
FROM ${BASE_IMAGE} AS builder
ARG TAG=3.20
FROM alpine:${TAG} AS tagged
FROM builder
COPY --from=builder /out /out
COPY --from=empty /x /x
RUN --mount=type=cache,target=/var/cache/apt \
    --mount=type=cache,target=/var/lib/apt/lists \
    apt-get update && apt-get install -y --no-install-recommends curl
RUN pip install --no-cache-dir requests
ADD app.tar.gz /src
ADD https://example.invalid/tool /usr/local/bin/tool
COPY README.md /README.md
RUN <<EOF
echo hello from heredoc
FROM also-not-an-instruction
WORKDIR /not-an-instruction
EOF
WORKDIR /app
CMD ["echo", "ok"]
