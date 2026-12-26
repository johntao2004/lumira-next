# syntax=docker/dockerfile:1
FROM node:26.15.1-bookworm-slim AS node-runtime

FROM eclipse-temurin:25-jdk AS build
WORKDIR /workspace
COPY --from=node-runtime /usr/local/bin/ /usr/local/bin/
COPY --from=node-runtime /usr/local/lib/node_modules/ /usr/local/lib/node_modules/
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
    && for attempt in 1 2 3; do \
         apt-get -o Acquire::Retries=5 -o Acquire::http::Timeout=30 -o Acquire::http::Pipeline-Depth=0 update \
         && apt-get -o Acquire::Retries=5 -o Acquire::http::Timeout=30 -o Acquire::http::Pipeline-Depth=0 install --yes --no-install-recommends libatomic1 libstdc++6 python3 unzip zip \
         && break; \
         if [ "$attempt" -eq 3 ]; then exit 1; fi; \
         sleep 3; \
       done \
    && rm -rf /var/lib/apt/lists/*
RUN npm install -g pnpm@10.33.0 --fetch-retries=5 --fetch-retry-mintimeout=2000 --fetch-retry-maxtimeout=15000
COPY package.json pnpm-workspace.yaml pnpm-lock.yaml ./
COPY apps/web/package.json apps/web/package.json
COPY patches/ patches/
RUN --mount=type=cache,target=/root/.local/share/pnpm/store \
    pnpm install --frozen-lockfile --fetch-retries=5 --fetch-retry-mintimeout=2000 --fetch-retry-maxtimeout=15000
COPY . .
RUN --mount=type=cache,target=/root/.m2/repository \
    ./backend/mvnw -f pom.xml -pl backend -am -B -DskipTests package
RUN pnpm plugins:build --no-host
RUN node scripts/plugin-runtime-lock.mjs --bundle backend/target/plugin-runtime/bundle

FROM eclipse-temurin:25-jre
WORKDIR /app
# The Ubuntu 26.04 base includes Canonical Pebble, which this JVM service does not use.
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    rm -f /usr/bin/pebble /etc/apt/apt.conf.d/docker-clean \
    && for attempt in 1 2 3; do \
         apt-get -o Acquire::Retries=5 -o Acquire::http::Timeout=30 -o Acquire::http::Pipeline-Depth=0 update \
         && apt-get -o Acquire::Retries=5 -o Acquire::http::Timeout=30 -o Acquire::http::Pipeline-Depth=0 install --yes --no-install-recommends fontconfig \
         && break; \
         if [ "$attempt" -eq 3 ]; then exit 1; fi; \
         sleep 3; \
       done \
    && rm -rf /var/lib/apt/lists/*
COPY deploy/fonts/NotoSansCJKsc-Regular.otf /usr/local/share/fonts/lumira/NotoSansCJKsc-Regular.otf
RUN fc-cache -f
COPY --from=build /workspace/backend/target/platform-server-0.1.0-SNAPSHOT.jar app.jar
# Plugin bundles are part of the immutable release image; only extracted runtime state is writable.
COPY --from=build /workspace/backend/target/plugin-runtime/bundle /app/plugins
# The legacy local blob store is retained only for migration. Plugin extraction uses a private,
# container-local directory and never shares a writable plugin package volume between nodes.
RUN mkdir -p /data/files /tmp/lumira/plugins \
    && chown -R 10001:10001 /data/files /tmp/lumira/plugins \
    && chmod -R a-w /app/plugins
USER 10001:10001
ENV LUMIRA_BIND=0.0.0.0 \
    LUMIRA_FILES_LOCAL_ROOT=/data/files \
    LUMIRA_PLUGINS_PATH=/tmp/lumira/plugins \
    LUMIRA_PLUGINS_APPROVED_GRAPH=/app/plugins/approved-graph.json \
    LUMIRA_PLUGINS_FIXED_GRAPH=true
EXPOSE 8090
ENTRYPOINT ["java","-XX:MaxRAMPercentage=75","-jar","/app/app.jar"]
