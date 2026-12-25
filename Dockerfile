FROM ubuntu:24.04 AS jdk29
RUN apt-get update && apt-get install -y --no-install-recommends wget ca-certificates \
    && rm -rf /var/lib/apt/lists/*
ENV JDK_URL=https://download.java.net/java/early_access/jdk29/3/GPL/openjdk-29-ea+3_linux-x64_bin.tar.gz
ENV JDK_SHA256=f6fd82cbe1d1a6eed3ffe0ce3db39fea1446e5f1ff74ea74e996b54e8aea7e4a
RUN wget -q "$JDK_URL" -O /tmp/jdk.tar.gz \
    && echo "$JDK_SHA256  /tmp/jdk.tar.gz" | sha256sum -c - \
    && tar -xzf /tmp/jdk.tar.gz -C /opt \
    && ln -s /opt/jdk-29* /opt/jdk \
    && rm /tmp/jdk.tar.gz
ENV JAVA_HOME=/opt/jdk
ENV PATH=$JAVA_HOME/bin:$PATH

FROM jdk29 AS builder
ENV JDK_JAVA_OPTIONS=-Djdk.reflect.allowNonSerializableConstruction=true
WORKDIR /workspace
COPY gradlew gradlew.bat* ./
COPY gradle/ gradle/
RUN chmod +x gradlew
COPY build.gradle.kts settings.gradle.kts gradle.properties* ./
RUN ./gradlew dependencies --no-daemon -q 2>&1 | tail -5 || true
COPY src/ src/
RUN ./gradlew bootJar --no-daemon -q

FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates netcat-openbsd \
    && rm -rf /var/lib/apt/lists/*
COPY --from=jdk29 /opt/jdk /opt/jdk
ENV JAVA_HOME=/opt/jdk
ENV PATH=$JAVA_HOME/bin:$PATH
RUN groupadd -r app && useradd -r -g app app
WORKDIR /app
COPY --from=builder /workspace/build/libs/*.jar app.jar
COPY docker-entrypoint.sh entrypoint.sh
RUN chmod +x entrypoint.sh
USER app
EXPOSE 8080
ENTRYPOINT ["./entrypoint.sh"]
