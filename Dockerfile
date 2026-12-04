# syntax=docker/dockerfile:1
FROM swift:6.4.2-noble AS build
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    apt-get -q update && apt-get -q install -y --no-install-recommends zlib1g-dev
WORKDIR /build
COPY Package.swift Package.resolved ./
RUN --mount=type=cache,target=/build/.build,sharing=locked \
    --mount=type=cache,target=/root/.cache,sharing=locked \
    swift package --force-resolved-versions resolve
COPY . .
RUN --mount=type=cache,target=/build/.build,sharing=locked \
    --mount=type=cache,target=/root/.cache,sharing=locked \
    swift build --force-resolved-versions -c release --product App && \
    mkdir -p /staging && \
    cp "$(swift build --force-resolved-versions -c release --show-bin-path)/App" /staging/App
RUN cp -R public /staging/public && chmod -R a-w /staging/public

# Garuda/Vega 2.2.0 targets glibc Linux. Its musl build does not compile;
# the Swift runtime image supplies the matching dynamic Swift libraries.
FROM swift:6.4.2-noble-slim
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    apt-get -q update && apt-get -q install -y --no-install-recommends ca-certificates tzdata zlib1g
RUN useradd --user-group --create-home --system --skel /dev/null --home-dir /app vinoguessr
WORKDIR /app
COPY --from=build --chown=vinoguessr:vinoguessr /staging/ /app/
USER vinoguessr:vinoguessr
EXPOSE 8080
ENTRYPOINT ["./App"]
CMD ["--env", "production", "--hostname", "0.0.0.0", "--port", "8080", "--threads", "2"]
