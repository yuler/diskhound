# Stage 1: Install production dependencies
FROM oven/bun:1.3.3-alpine AS deps
WORKDIR /app

COPY package.json ./
RUN bun install --production

# Stage 2: Minimal runtime image
FROM oven/bun:1.3.3-alpine AS runtime
WORKDIR /app

RUN mkdir -p /data && chown -R bun:bun /app /data

COPY --from=deps --chown=bun:bun /app/node_modules ./node_modules
COPY --chown=bun:bun package.json ./
COPY --chown=bun:bun src ./src

USER bun

ENV NODE_ENV=production \
    HOST=0.0.0.0 \
    PORT=8787 \
    DATABASE_PATH=/data/diskhound-relay.db

EXPOSE 8787

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD bun -e 'const r = await fetch("http://127.0.0.1:" + (process.env.PORT ?? "8787") + "/health"); if (!r.ok) process.exit(1);'

CMD ["bun", "run", "src/bun-server.ts"]
