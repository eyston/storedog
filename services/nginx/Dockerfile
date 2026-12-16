ARG NGINX_VERSION=1.28.0

FROM nginx:$NGINX_VERSION

RUN apt-get update \
  && apt-get install -y gettext-base curl \
  && apt-get clean \
  && rm -rf /var/lib/apt/lists/*

ARG TARGETARCH
ARG NGINX_VERSION
RUN curl --fail --silent --show-error --location --retry 3 \
    "https://github.com/DataDog/nginx-datadog/releases/download/v1.31.0/ngx_http_datadog_module-${TARGETARCH}-${NGINX_VERSION}.so.tgz" -o /tmp/dd-nginx.tgz \
    && tar xzf /tmp/dd-nginx.tgz -C /usr/lib/nginx/modules \
    && rm /tmp/dd-nginx.tgz

COPY nginx.conf /etc/nginx/nginx.conf
COPY default.conf.template /etc/nginx/conf.d/default.conf.template
COPY status.conf /etc/nginx/conf.d/status.conf
COPY loading.html /usr/share/nginx/html/loading.html
COPY docker-entrypoint.sh /docker-entrypoint.sh

RUN chmod +x /docker-entrypoint.sh

ENTRYPOINT ["/docker-entrypoint.sh"]
