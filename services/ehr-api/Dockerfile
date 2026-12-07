# Build stages: node:22-bookworm-slim (Node 22.23.5) pinned by the digest of its
# multi-arch index as resolved on 2026-12-05. A repin takes the index digest of
# that tag again; scripts/verify-node-runtime-base.mjs holds the digest.
FROM node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb AS build
WORKDIR /app
COPY packages/api-client ./packages/api-client
COPY services/ehr-api/package.json services/ehr-api/package-lock.json ./services/ehr-api/
# Shared privacy-scrubbed error reporting (@hid/server-telemetry) with its own lockfile.
COPY packages/server-telemetry/package.json packages/server-telemetry/package-lock.json packages/server-telemetry/tsconfig.json /app/packages/server-telemetry/
COPY packages/server-telemetry/src /app/packages/server-telemetry/src
RUN cd /app/packages/server-telemetry && npm ci && npm run build
RUN cd services/ehr-api && npm ci
RUN services/ehr-api/node_modules/.bin/tsc -p packages/api-client/tsconfig.json
COPY services/ehr-api/nest-cli.json services/ehr-api/tsconfig.json services/ehr-api/tsconfig.build.json ./services/ehr-api/
COPY services/ehr-api/src ./services/ehr-api/src
RUN cd services/ehr-api && npm run build

FROM node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb AS production-dependencies
ENV NODE_ENV=production
WORKDIR /app
COPY packages/api-client/package.json packages/api-client/tsconfig.json ./packages/api-client/
COPY services/ehr-api/package.json services/ehr-api/package-lock.json ./services/ehr-api/
COPY packages/server-telemetry/package.json packages/server-telemetry/package-lock.json /app/packages/server-telemetry/
RUN cd /app/packages/server-telemetry && npm ci --omit=dev && npm cache clean --force
COPY --from=build /app/packages/server-telemetry/dist /app/packages/server-telemetry/dist
RUN cd services/ehr-api && npm ci --omit=dev && npm cache clean --force
COPY --from=build /app/packages/api-client/dist ./packages/api-client/dist

# Node runtime base (Q304 A): the pinned Node 22 Distroless image less three
# Debian packages that no HID process loads. node links its own OpenSSL, so
# nothing loads the system libssl.so.3 or libcrypto.so.3 (libssl3t64, with its
# engines-3 modules), and only libcrypto.so.3 needs zlib1g and libzstd1. The RUN
# deletes each package's files (its own md5sums list), the libz and libzstd links
# and its dpkg record, and fails if any of their libraries is left. It runs the
# pinned Distroless busybox from a read-only mount with no network, so the image
# gains no shell, and every other file keeps the base layers' bytes, owner and
# mode. The busybox digest is static-debian13:debug as resolved on 2026-12-03
# (plain static-debian13, :latest, has no busybox), so a repin takes the :debug
# digest again. scripts/verify-node-runtime-base.mjs holds these three lines
# exactly, and nothing else may follow them in node-runtime.
FROM gcr.io/distroless/static-debian13@sha256:a97e59debfbb00f104068c1de7d9c6d4163abc117d437d97797ba31b14e9ce9f AS distroless-busybox
FROM gcr.io/distroless/nodejs22-debian13@sha256:ac59d472876898dec74a0299bda277f68805a6db49236f46157ed2c330b2db34 AS node-runtime
RUN --mount=type=bind,from=distroless-busybox,source=/busybox,target=/busybox --network=none ["/busybox/sh", "-c", "set -eu; PATH=/busybox; cd /; for p in libssl3t64 libzstd1 zlib1g; do s=var/lib/dpkg/status.d/$p; for f in $(sed 's/^[0-9a-f]*  //' $s.md5sums); do rm -- $f; done; rm -- $s $s.md5sums; rmdir -- usr/share/doc/$p; done; rm -- usr/lib/*-linux-gnu/libz.so.1 usr/lib/*-linux-gnu/libzstd.so.1; rmdir -- usr/lib/*-linux-gnu/engines-3; if ls usr/lib/*-linux-gnu | grep -E '^(engines-3$|lib(ssl|crypto|z|zstd)[.]so)'; then exit 1; fi"]

# Controlled deployment job target. APIs never race the central ledger at
# startup; an orchestrator may run this target once before rolling services.
FROM node-runtime AS migration
ENV NODE_ENV=production
WORKDIR /app
COPY --chown=65532:65532 --from=production-dependencies /app/services/ehr-api/node_modules ./services/ehr-api/node_modules
COPY --chown=65532:65532 scripts/local-environment.mjs ./scripts/local-environment.mjs
COPY --chown=65532:65532 services/ehr-api/database ./services/ehr-api/database
COPY --chown=65532:65532 services/ehr-api/scripts ./services/ehr-api/scripts
# ORD-7's governed catalogue load (scripts/load-catalog.mjs, run by the deploy tool's opt-in catalogue phase with
# this image) reads /app/docs/codes: the sign-off (catalog-approvals.json), the Wave 0 codes (hid-lab-codes.json)
# and the signed seed files (hid-medicines.json, hid-lab-tests.json). Only these four, by name: nothing else under
# docs/codes (drafts never ship). The seed files are committed once the clinical lead signs them; until then their
# one-name pattern ("[n]") copies nothing, and the loader refuses a seed it cannot read.
COPY --chown=65532:65532 docs/codes/catalog-approvals.json docs/codes/hid-lab-codes.json docs/codes/hid-medicines.jso[n] docs/codes/hid-lab-tests.jso[n] ./docs/codes/
WORKDIR /app/services/ehr-api
USER 65532:65532
CMD ["scripts/apply-migrations.mjs"]

FROM node-runtime AS runtime
ENV NODE_ENV=production
WORKDIR /app
COPY --chown=65532:65532 --from=production-dependencies /app/services/ehr-api/node_modules ./services/ehr-api/node_modules
COPY --chown=65532:65532 --from=production-dependencies /app/packages/server-telemetry /app/packages/server-telemetry
COPY --chown=65532:65532 --from=production-dependencies /app/packages/api-client/package.json ./packages/api-client/package.json
COPY --chown=65532:65532 --from=build /app/packages/api-client/dist ./packages/api-client/dist
COPY --chown=65532:65532 --from=build /app/services/ehr-api/dist ./services/ehr-api/dist
WORKDIR /app/services/ehr-api
USER 65532:65532
EXPOSE 3002
STOPSIGNAL SIGTERM
HEALTHCHECK --interval=30s --timeout=10s --start-period=10s --retries=3 \
  CMD ["/nodejs/bin/node", "-e", "const port=process.env.PORT||'3002';fetch('http://127.0.0.1:'+port+'/api/v1/health/ready').then((response)=>{if(!response.ok)process.exit(1)}).catch(()=>process.exit(1))"]
CMD ["dist/main.js"]
