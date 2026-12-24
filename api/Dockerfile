# Multi-arch (amd64/arm64): runs natively on OCI Ampere A1. No npm deps, so no build stage.
FROM node:26-alpine
WORKDIR /app
ENV NODE_ENV=production
ENV DB_PATH=/data/finup.db
COPY package.json ./
COPY src ./src
# A new named volume copies this ownership, so the node user can write the database.
RUN mkdir -m 700 /data && chown node:node /data
USER node
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=3s CMD wget -qO- http://127.0.0.1:3000/health || exit 1
CMD ["node", "src/server.js"]
