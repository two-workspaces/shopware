# Shopware 6 for Railway. This repository is a Shopware production project (the one
# `shopware-cli project create` makes, pinned by composer.lock to the release below); the
# build stage installs it with Shopware's own CLI image, and the result runs on Shopware's
# production base image (PHP with FrankenPHP). The wrapper adds what Railway needs: the
# port, one volume, the install from variables before the shop opens, a queue worker, and
# a page that says what to fix instead of a crash loop.

# upgrade: github shopware/shopware
ARG SHOPWARE_VERSION=6.7.17.1

FROM ghcr.io/shopware/shopware-cli:0.23.0-php-8.4 AS build
ARG SHOPWARE_VERSION
WORKDIR /src
COPY . /src
# composer.lock must hold the release this Dockerfile names, so the two never drift.
RUN grep -A1 '"name": "shopware/core"' composer.lock | grep -q "\"version\": \"v$SHOPWARE_VERSION\"" \
	|| { echo "composer.lock does not pin shopware/core $SHOPWARE_VERSION" >&2; exit 1; }
# Installs the locked packages without dev tools, installs the bundles' public assets and
# warms the container cache. Composer runs as root in a build, and Symfony Flex's scripts
# need its plugins; Shopware's kernel needs more than PHP's default 128 MB.
RUN echo 'memory_limit = 1G' > /usr/local/etc/php/conf.d/zz-build.ini \
	&& COMPOSER_ALLOW_SUPERUSER=1 /usr/local/bin/entrypoint.sh shopware-cli project ci /src \
	&& rm -rf /src/railway /src/README.md /src/LICENSE /src/template-*.json /src/icon.svg /src/Dockerfile

FROM ghcr.io/shopware/docker-base:8.4.28-frankenphp
USER root
COPY --from=build --chown=82:82 /src /var/www/html
COPY railway/Caddyfile /etc/caddy/Caddyfile
COPY railway/db.php railway/notice.php /usr/local/share/railway/
COPY --chmod=0755 railway/railway-notice /usr/local/bin/railway-notice
COPY --chmod=0755 railway/entrypoint.sh /usr/local/bin/railway-entrypoint

# Updates come as a new image (a newer release in composer.lock), not through the
# Administration's updater, which would write into the image.
# Caddy keeps its state in /tmp: the base image points it at /data, which is the volume here.
ENV SHOPWARE_DISABLE_UPDATE_CHECK=1 \
	XDG_DATA_HOME=/tmp/caddy/data \
	XDG_CONFIG_HOME=/tmp/caddy/config \
	SHOPWARE_DEPLOYMENT_TIMEOUT=900 \
	PORT=8000

ENTRYPOINT ["/usr/local/bin/railway-entrypoint"]
CMD []
STOPSIGNAL SIGTERM
