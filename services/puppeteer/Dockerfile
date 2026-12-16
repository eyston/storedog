FROM ghcr.io/puppeteer/puppeteer:20.0.0

# Set default environment variables
ENV STOREDOG_URL=http://service-proxy:80 \
  PUPPETEER_TIMEOUT=30000

USER pptruser
WORKDIR /home/pptruser

# Install separately from the base image's matching Puppeteer and browser.
RUN npm install --prefix /home/pptruser/tracing --no-audit --no-fund dd-trace@5.141.0
ENV NODE_PATH=/home/pptruser/tracing/node_modules

COPY ./scripts/puppeteer.sh .
COPY ./scripts/puppeteer.js .

CMD ["bash", "puppeteer.sh"]