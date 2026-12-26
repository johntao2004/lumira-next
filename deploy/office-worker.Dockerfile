# syntax=docker/dockerfile:1
FROM node:26.15.1-bookworm-slim AS node-runtime

FROM eclipse-temurin:25-jdk AS build
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
    && for attempt in 1 2 3; do \
         apt-get -o Acquire::Retries=5 -o Acquire::http::Timeout=30 -o Acquire::http::Pipeline-Depth=0 update \
         && apt-get -o Acquire::Retries=5 -o Acquire::http::Timeout=30 -o Acquire::http::Pipeline-Depth=0 install -y --no-install-recommends ca-certificates curl libatomic1 libstdc++6 unzip \
         && break; \
         if [ "$attempt" -eq 3 ]; then exit 1; fi; \
         sleep 3; \
       done \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /workspace
COPY --from=node-runtime /usr/local/bin/ /usr/local/bin/
COPY --from=node-runtime /usr/local/lib/node_modules/ /usr/local/lib/node_modules/
COPY . .
RUN --mount=type=cache,target=/root/.m2/repository \
    node --version && ./backend/mvnw -f pom.xml -pl backend -am -B -Dmaven.test.skip=true package

FROM eclipse-temurin:25-jre
WORKDIR /app
# The Ubuntu 26.04 base includes Canonical Pebble, which this JVM service does not use.
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    rm -f /usr/bin/pebble /etc/apt/apt.conf.d/docker-clean \
    && for attempt in 1 2 3; do \
         apt-get -o Acquire::Retries=5 -o Acquire::http::Timeout=30 -o Acquire::http::Pipeline-Depth=0 update \
         && apt-get -o Acquire::Retries=5 -o Acquire::http::Timeout=30 -o Acquire::http::Pipeline-Depth=0 install -y --no-install-recommends \
            libreoffice-writer libreoffice-calc fontconfig tini \
         && break; \
         if [ "$attempt" -eq 3 ]; then exit 1; fi; \
         sleep 3; \
       done \
    && rm -rf /var/lib/apt/lists/*
COPY deploy/fonts/NotoSansCJKsc-Regular.otf /usr/local/share/fonts/lumira/NotoSansCJKsc-Regular.otf
RUN fc-cache -f
COPY --from=build /workspace/backend/target/platform-server-0.1.0-SNAPSHOT.jar /app/app.jar
RUN mkdir -p /tmp/lumira-office && chown -R 10001:10001 /tmp/lumira-office
USER 10001:10001
ENV LUMIRA_OFFICE_WORKER_JAR=/app/app.jar
EXPOSE 18091
# LibreOffice's orphaned GPG helpers must be reaped in Docker and Kubernetes.
ENTRYPOINT ["/usr/bin/tini","-g","--","java","-XX:ActiveProcessorCount=1","-XX:+UseSerialGC","-XX:CICompilerCount=2","-Xss512k","-Xms32m","-Xmx192m","-XX:MaxMetaspaceSize=160m","-XX:MaxDirectMemorySize=64m","-XX:ReservedCodeCacheSize=32m","-jar","/app/app.jar","--office-worker"]
