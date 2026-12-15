# One image, the whole estate: four apps, the mock, and the router. Built once
# per head and promoted by digest, so production runs the bytes staging proved
# (ADR 0007). The apps have no npm dependencies, so there is nothing to install.
FROM node:22-alpine@sha256:2dcba0c1231f6aeb65339ab6c76a46f4c1e5f697de5a48243abdcbf50edbc498
ARG BUILD_SHA
ENV BUILD_SHA=$BUILD_SHA BASE_PORT=9000 BLOCK=image
LABEL org.opencontainers.image.revision=$BUILD_SHA \
      org.opencontainers.image.source=https://github.com/aygp-dr/standard-change
WORKDIR /srv
COPY shared/ shared/
COPY apps/ apps/
COPY external/ external/
COPY router/ router/
COPY change/estate.mjs change/estate.mjs
USER node
CMD ["node", "change/estate.mjs"]
