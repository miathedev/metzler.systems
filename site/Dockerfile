# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183

# Bau Stage
# renovate: datasource=github-releases depName=gohugoio/hugo
ARG HUGO_VERSION=0.170.1
# sha256 des Release-Tarballs aus hugo_<version>_checksums.txt des Releases -
# bei einem HUGO_VERSION-Bump muss der Hash mitgezogen werden.
ARG HUGO_SHA256=841a5462853aefc9942e4de1e8a5d75584b6a5181941e6ad3f1d745190e03cd8

FROM node:24-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f AS build
ARG HUGO_VERSION
ARG HUGO_SHA256

# Ab Hugo 0.170.0 gibt es nur noch ein Binary ("extended" ist als Alias entfallen).
RUN apk add --no-cache curl tar \
 && curl -fsSL -o /tmp/hugo.tgz "https://github.com/gohugoio/hugo/releases/download/v${HUGO_VERSION}/hugo_${HUGO_VERSION}_linux-amd64.tar.gz" \
 && echo "${HUGO_SHA256}  /tmp/hugo.tgz" | sha256sum -c - \
 && tar -xzf /tmp/hugo.tgz -C /usr/local/bin \
 && rm /tmp/hugo.tgz \
 && hugo version \
 && corepack enable
# pnpm-Version kommt allein aus dem packageManager-Feld in package.json (corepack).

WORKDIR /src
# pnpm installiert die Vendor-Pakete (muicss, echarts) nach node_modules -
# Hugo mountet daraus das CSS als Vendor-Asset und js.Build loest echarts beim
# Bundlen auf. Kein Theme-Modul mehr, also kein go.
COPY package.json pnpm-lock.yaml .npmrc ./
RUN pnpm install --frozen-lockfile

COPY . .
RUN pnpm run build

# Letzte Stage
FROM nginx/nginx-unprivileged:1.30-alpine@sha256:0c53a1f2890c3526bfd201440f0fd3970e5b78f80630f58284aad0d34b5ec7bd
# Base-Image ist per Digest gepinnt, aber `apk upgrade` zieht bewusst whatever
# aktuell im Alpine-Repo liegt (z.B. libxml2-Fix) - das OS-Layer floatet also
# trotz Digest, der Trivy-Scan in CI ist dafuer das Gate.
# https://avd.aquasec.com/nvd/2026/cve-2026-86144/

USER root
RUN apk upgrade --no-cache
# server_tokens off: keine Versionsnummer im Server-Header / auf Fehlerseiten
COPY nginx/server_tokens.conf /etc/nginx/conf.d/server_tokens.conf
# relative Weiterleitungen und www -> Apex
COPY nginx/redirects.conf nginx/www-redirect.conf /etc/nginx/conf.d/

USER nginx
COPY --from=build /src/public/ /usr/share/nginx/html/
EXPOSE 8080
