# compile via gradle
FROM gradle:jdk17 AS temp_build_image
ENV APP_HOME=/usr/app/
WORKDIR $APP_HOME
COPY build.gradle settings.gradle $APP_HOME

COPY gradle $APP_HOME/gradle
COPY --chown=gradle:gradle . /home/gradle/src
USER root
RUN chown -R gradle /home/gradle/src

COPY . .
RUN gradle clean build

# app container
FROM alpine:latest
RUN apk --update add openjdk17-jre

ENV APP_HOME=/usr/app/ \
    ADS_SERVER_PORT=3030 \
    POSTGRES_PASSWORD=postgres \
    POSTGRES_USER=postgres \
    POSTGRES_HOST=postgres

WORKDIR $APP_HOME
COPY --from=temp_build_image /usr/app/build/libs/store-ads.jar store-ads.jar

# Datadog Java tracer, pinned and verified against the checksum published on Maven Central.
# https://docs.datadoghq.com/tracing/trace_collection/dd_libraries/java/
ARG DD_JAVA_AGENT_VERSION=1.70.0
ARG DD_JAVA_AGENT_SHA256=b9d5b62b74fc9cbbd9234fb9a1d1d6d7dade209349794d267d74d865a0774bb3
ADD https://repo1.maven.org/maven2/com/datadoghq/dd-java-agent/${DD_JAVA_AGENT_VERSION}/dd-java-agent-${DD_JAVA_AGENT_VERSION}.jar dd-java-agent.jar
RUN echo "${DD_JAVA_AGENT_SHA256}  dd-java-agent.jar" | sha256sum -c - && chmod 644 dd-java-agent.jar

ENTRYPOINT ["java", "-javaagent:/usr/app/dd-java-agent.jar", "-jar", "store-ads.jar"]
