#!/bin/bash
# Railway entrypoint for Shopware: prepares the volume, checks the variables and the
# database, installs Shopware on the first boot (or runs its migrations after an update)
# with Shopware's deployment helper before the shop opens, then serves it with FrankenPHP
# and runs the queue worker and scheduled tasks next to it. Anything that would crash-loop
# or open a shop with a known password shows a page saying what to fix instead, and the
# deploy stays up.
set -uo pipefail
log() { echo "railway: $*"; }
notice() { stop_placeholder; exec railway-notice "$@"; }
# Values shown on the page are escaped for HTML.
esc() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
as_www() { setpriv --reuid=82 --regid=82 --clear-groups env HOME=/tmp "$@"; }

placeholder=
stop_placeholder() {
	if [ -n "$placeholder" ]; then
		kill "$placeholder" 2>/dev/null
		wait "$placeholder" 2>/dev/null
		placeholder=
		# The placeholder must have let go of the port before the next server binds it.
		sleep 1
	fi
}
# placeholder TITLE BODY: a page that reloads itself, served while this script works.
placeholder() {
	stop_placeholder
	NOTICE_FOOTER="This page reloads itself." railway-notice "$1" "$2<script>setTimeout(()=>location.reload(),15000)</script>" >/dev/null &
	placeholder=$!
}

app=/var/www/html
data=/data

case "${PORT:-}" in
'' | *[!0-9]*) export PORT=8000 ;;
esac

# Measured on Railway: Shopware with its queue worker peaks near 320 MB at 0.5 GB under
# load (two PHP threads there). Below the Free plan's 0.5 GB, PHP requests and the theme
# compiler get OOM-killed mid-request, which looks like a broken shop, not a small plan.
floor=${SHOPWARE_MEMORY_FLOOR:-450000000}
mem=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo max)
if [ "$mem" != max ] && [ "$mem" -lt "$floor" ]; then
	notice "Shopware needs more memory" "This service may use $((mem / 1000000)) MB, and Shopware needs at least $((floor / 1000000)) MB: its PHP requests, the queue worker and the theme compiler would be killed mid-request. Raise the service's memory limit to 0.5 GB or more (Settings, Resource limits) and redeploy. (<code>SHOPWARE_MEMORY_FLOOR</code> changes this check.)"
fi

if [ -n "${RAILWAY_ENVIRONMENT:-}" ] && [ "${VOLUME_CHECK:-true}" != false ] \
	&& ! awk -v d="$data" '$2 == d { found = 1 } END { exit !found }' /proc/self/mounts; then
	notice "Attach a volume at $data" "Shopware keeps product images, thumbnails, the compiled theme, invoices and other documents, and the extensions you install in <code>$data</code>, and this service has no volume there, so they would be lost at the next redeploy. Right-click the service on the Railway canvas, choose <b>Attach volume</b>, set the mount path to <code>$data</code>, and redeploy. (<code>VOLUME_CHECK=false</code> skips this check.)"
fi

# The shop's public address: Shopware builds every link and the storefront's domain from it.
url=${APP_URL:-}
url=${url%/}
if ! [[ $url =~ ^https?://[A-Za-z0-9.-]+\.[A-Za-z0-9-]+(:[0-9]+)?$ ]]; then
	notice "Fix APP_URL" "The service variable <b>APP_URL</b> (<code>$(esc "${APP_URL:-}")</code>) must be the shop's public address, like <code>https://shop.example.com</code>. The template sets it to <code>https://\${{RAILWAY_PUBLIC_DOMAIN}}</code>. Set it and redeploy."
fi
export APP_URL=$url

# APP_SECRET signs the Administration's and the API's access tokens: anyone who knows it
# can sign in as anyone.
secret=${APP_SECRET:-}
if [ ${#secret} -lt 32 ]; then
	notice "Set APP_SECRET" "The service variable <b>APP_SECRET</b> is empty or shorter than 32 characters. Shopware signs every Administration and API access token with it, so it must be long and secret. The template generates one (<code>\${{secret(64)}}</code>); set one and redeploy. Changing it signs everyone out."
fi
# Shopware wants an instance id (a cache prefix for app scripts); derived, so it never changes.
export APP_SECRET=$secret
export INSTANCE_ID=${INSTANCE_ID:-$(printf '%s' "$secret" | sha256sum | cut -c1-32)}

for v in SHOPWARE_DB_HOST SHOPWARE_DB_USER SHOPWARE_DB_PASSWORD SHOPWARE_DB_NAME; do
	if [ -z "${!v:-}" ]; then
		notice "Connect the database" "The service variable <b>$v</b> is empty. The template wires <code>SHOPWARE_DB_HOST</code>, <code>SHOPWARE_DB_USER</code>, <code>SHOPWARE_DB_PASSWORD</code> and <code>SHOPWARE_DB_NAME</code> to its MariaDB service (<code>\${{MariaDB.MARIADB_PASSWORD}}</code> and so on). Set them back and redeploy."
	fi
done
port=${SHOPWARE_DB_PORT:-3306}
if ! [[ $port =~ ^[0-9]{1,5}$ ]]; then
	notice "Fix SHOPWARE_DB_PORT" "The service variable <b>SHOPWARE_DB_PORT</b> (<code>$(esc "$port")</code>) is not a port number. Leave it at 3306 for the bundled MariaDB and redeploy."
fi
export SHOPWARE_DB_PORT=$port
DATABASE_URL=$(php -r 'printf("mysql://%s:%s@%s:%s/%s", rawurlencode(getenv("SHOPWARE_DB_USER")), rawurlencode(getenv("SHOPWARE_DB_PASSWORD")), getenv("SHOPWARE_DB_HOST"), getenv("SHOPWARE_DB_PORT"), rawurlencode(getenv("SHOPWARE_DB_NAME")));')
export DATABASE_URL

# The volume holds everything Shopware writes at run time that must outlive a deploy.
mkdir -p "$data"
for pair in files:files public/media:media public/thumbnail:thumbnail public/sitemap:sitemap \
	public/theme:theme custom/plugins:plugins custom/apps:apps; do
	link="$app/${pair%%:*}" dir="$data/${pair#*:}"
	mkdir -p "$dir"
	if [ ! -L "$link" ]; then
		rm -rf "$link"
		ln -s "$dir" "$link"
	fi
done
chmod 750 "$data"
find "$data" -xdev \( ! -user 82 -o ! -group 82 \) -exec chown -h 82:82 {} +

# On a fresh deploy MariaDB may still be initializing: show a page meanwhile. Credentials
# the server refuses get a page that stays until the variables are fixed.
for i in $(seq 100000); do
	out=$(php /usr/local/share/railway/db.php check 2>&1)
	rc=$?
	[ $rc = 0 ] && break
	if [ $rc = 2 ]; then
		notice "The database refused the credentials" "MariaDB at <code>$(esc "$SHOPWARE_DB_HOST")</code> answered: <code>$(esc "$out")</code>. Check <b>SHOPWARE_DB_USER</b>, <b>SHOPWARE_DB_PASSWORD</b> and <b>SHOPWARE_DB_NAME</b> against the MariaDB service's variables (the template wires them as <code>\${{MariaDB.MARIADB_PASSWORD}}</code> and so on), then redeploy."
	fi
	if [ "$i" = 1 ] || [ $((i % 20)) = 0 ]; then log "waiting for the database at $SHOPWARE_DB_HOST: $out"; fi
	if [ -z "$placeholder" ] && [ "$i" -ge 3 ]; then
		placeholder "Waiting for the database" "Shopware is waiting for MariaDB at <code>$(esc "$SHOPWARE_DB_HOST")</code> (<code>$(esc "$out")</code>). On a first deploy this takes a minute; if it lasts, check that the MariaDB service is running."
	fi
	if [ "$i" -lt 60 ]; then sleep 5; else sleep 30; fi
done

read -r state marked <<<"$out"

# An install that was begun here and never finished: a redeploy or a restart cut it short,
# or it failed. Shopware's installer can't carry on from a half-made database (it stops at
# the first table that already exists), so the tables are dropped and the install starts
# over. The shop opens only after an install has finished, so nothing of the owner's is in
# there; db.php checks that again and drops nothing from a shop with products, customers or
# orders. The same state without the marker was not begun here, so it is left alone unless
# the owner asks.
reset_unfinished() {
	if ! dropped=$(php /usr/local/share/railway/db.php reset 2>&1); then
		notice "The unfinished install was not cleared" "The database <code>$(esc "$SHOPWARE_DB_NAME")</code> holds a Shopware install that never finished, but nothing was deleted because $(esc "$dropped"). If that is a shop you imported, drop the table <code>railway_install_unfinished</code> from the database (and remove <b>SHOPWARE_RESET_UNFINISHED_INSTALL</b> if you set it), then redeploy. If none of it is needed, empty the database yourself and redeploy."
	fi
	log "an earlier install did not finish: dropped its $dropped tables to start over"
	state=empty
}
if [ "$state" != installed ] && [ "$marked" = marked ]; then
	reset_unfinished
elif [ "$state" = unfinished ]; then
	if [ "${SHOPWARE_RESET_UNFINISHED_INSTALL:-}" != true ]; then
		notice "The database holds an unfinished install" "The database <code>$(esc "$SHOPWARE_DB_NAME")</code> has tables in it but no finished Shopware install (no administrator or no sales channel), and this service did not begin one there, so it was left as it is. If it is a first install that was cut short, set the service variable <b>SHOPWARE_RESET_UNFINISHED_INSTALL</b> to <code>true</code> and redeploy: every table in that database is deleted and Shopware installs again. Remove the variable afterwards."
	fi
	reset_unfinished
fi

if [ "$state" = empty ]; then
	# The deployment helper gives the first administrator INSTALL_ADMIN_PASSWORD, and
	# Shopware's published default "shopware" without it.
	pass=${INSTALL_ADMIN_PASSWORD:-}
	if [ ${#pass} -lt 12 ] || [ "$pass" = shopware ]; then
		notice "Set INSTALL_ADMIN_PASSWORD" "The service variable <b>INSTALL_ADMIN_PASSWORD</b> is empty or shorter than 12 characters. It becomes the password of the first administrator when Shopware installs, instead of the published default <code>shopware</code>. Set a long one (the template generates one) and redeploy."
	fi
	if ! [[ ${INSTALL_ADMIN_USERNAME:-} =~ ^[A-Za-z0-9._@-]{2,64}$ ]]; then
		notice "Fix INSTALL_ADMIN_USERNAME" "The service variable <b>INSTALL_ADMIN_USERNAME</b> (<code>$(esc "${INSTALL_ADMIN_USERNAME:-}")</code>) must be a username of letters, digits, dots, dashes or underscores. Set it and redeploy."
	fi
	if ! [[ ${INSTALL_ADMIN_EMAIL:-} =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then
		notice "Fix INSTALL_ADMIN_EMAIL" "The service variable <b>INSTALL_ADMIN_EMAIL</b> (<code>$(esc "${INSTALL_ADMIN_EMAIL:-}")</code>) must be an email address. Set it and redeploy."
	fi
	if ! [[ ${INSTALL_LOCALE:-} =~ ^[a-z]{2}-[A-Z]{2}$ ]]; then
		notice "Fix INSTALL_LOCALE" "The service variable <b>INSTALL_LOCALE</b> (<code>$(esc "${INSTALL_LOCALE:-}")</code>) must be a locale like <code>en-GB</code>, <code>en-US</code> or <code>de-DE</code>. Set it and redeploy."
	fi
	if ! [[ ${INSTALL_CURRENCY:-} =~ ^[A-Z]{3}$ ]]; then
		notice "Fix INSTALL_CURRENCY" "The service variable <b>INSTALL_CURRENCY</b> (<code>$(esc "${INSTALL_CURRENCY:-}")</code>) must be a three-letter currency code like <code>EUR</code>, <code>USD</code> or <code>GBP</code>. Set it and redeploy."
	fi
	export SALES_CHANNEL_URL=${SALES_CHANNEL_URL:-$APP_URL}
	# Marks the database before the first table is made, so a later boot can tell an
	# install that was cut short from a database it must not touch.
	if ! out=$(php /usr/local/share/railway/db.php begin 2>&1); then
		notice "The database could not be written to" "MariaDB at <code>$(esc "$SHOPWARE_DB_HOST")</code> answered: <code>$(esc "$out")</code>. The database user needs all rights on <code>$(esc "$SHOPWARE_DB_NAME")</code>. Fix that and redeploy."
	fi
	marked=marked
	log "first boot: installing Shopware into an empty database"
	placeholder "Installing Shopware" "Shopware is installing its database and compiling the storefront theme. On a first deploy this takes two to four minutes."
else
	placeholder "Updating Shopware" "Shopware is checking its database and extensions and compiling the storefront theme after a deploy. This takes a minute or two."
fi

# Shopware's deployment helper installs Shopware on an empty database (schema, the first
# administrator, the storefront sales channel, the theme) or, on an installed one, runs the
# migrations of a newer version, refreshes the extensions and compiles the theme.
helper_log=/tmp/deployment-helper.log
if ! (cd "$app" && as_www php vendor/bin/shopware-deployment-helper run --skip-assets-install) >"$helper_log" 2>&1; then
	cat "$helper_log"
	notice "Shopware could not be installed or updated" "Shopware's deployment helper stopped: <code>$(esc "$(grep -v '^\s*$' "$helper_log" | tail -n 4)")</code>. The deploy logs have the details. Fix the cause and redeploy."
fi
grep -v '^\s*$' "$helper_log" | grep -v -E '^\s*[0-9]+/[0-9]+ \[' | tail -n 40
# The install finished: from here on the database is a shop and is never cleared.
if [ "$marked" = marked ] && ! out=$(php /usr/local/share/railway/db.php finish 2>&1); then
	notice "Shopware could not be installed or updated" "Shopware installed, but the database refused the last step: <code>$(esc "$out")</code>. Redeploy the service."
fi

# Never open a shop whose administrator still signs in with Shopware's published default.
if ! weak=$(php /usr/local/share/railway/db.php default 2>&1); then
	notice "An administrator still has the default password" "The administrator account <code>$(esc "$weak")</code> signs in with <code>shopware</code>, the default published in Shopware's documentation, so the shop was not opened. This happens when the database was installed without <b>INSTALL_ADMIN_PASSWORD</b>. Change that account's password from the command line (<code>bin/console user:change-password</code>) and redeploy."
fi

# FrankenPHP runs one PHP thread per concurrent request. Each can use up to PHP's
# memory_limit, so the count follows the plan's memory limit, never the host's CPUs.
[ "$mem" = max ] && mem=$((8 << 30))
threads=$(((mem / 1048576 - 384) / 128))
threads=${SHOPWARE_PHP_THREADS:-$((threads < 2 ? 2 : threads > 16 ? 16 : threads))}
export FRANKENPHP_CONFIG="num_threads $threads"

stop_placeholder
child=
worker=
trap 'log "stopping"; [ -n "$worker" ] && kill "$worker" 2>/dev/null; [ -n "$child" ] && kill -TERM "$child" 2>/dev/null; wait "$child"; exit 0' TERM INT
(cd "$app" && exec setpriv --reuid=82 --regid=82 --clear-groups env HOME=/tmp \
	frankenphp run --config /etc/caddy/Caddyfile --adapter caddyfile) &
child=$!
log "Shopware is up at $APP_URL with $threads PHP threads; the Administration is at $APP_URL/admin"

# The queue (mails, indexing, imports and exports, webhooks) and the scheduled tasks, one
# PHP process at a time to keep memory flat.
(
	cd "$app" || exit
	while sleep 5; do
		as_www php bin/console scheduled-task:run --no-wait -q || log "scheduled tasks stopped with an error"
		as_www php bin/console messenger:consume webhook async low_priority --time-limit=60 --memory-limit=192M -q \
			|| log "the queue worker stopped with an error"
	done
) &
worker=$!

wait "$child"
rc=$?
kill "$worker" 2>/dev/null
NOTICE_FOOTER="The database and the volume are untouched. Redeploy the service; if this comes back, the deploy logs above this page have the cause." \
	notice "Shopware stopped" "The web server exited with code $rc. The deploy logs have the details."
