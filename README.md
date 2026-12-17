# Deploy and Host Shopware on Railway

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/shopware-server?referralCode=sLjDXb&utm_medium=integration&utm_source=button&utm_campaign=shopware-server)

[Shopware](https://github.com/shopware/shopware) is the open-source e-commerce platform behind thousands of online shops: a storefront with products, variants, categories and search, cart and checkout, customer accounts, promotions, multiple sales channels, languages and currencies, rule-based prices and shipping, invoices and other documents, and an Administration for orders, customers and content, extended by thousands of plugins and apps. This template runs Shopware 6.7 (MIT, built from a pinned release on Shopware's own production image) with its own MariaDB, installs it on the first boot, and keeps media, the theme and documents on a volume.

## About Hosting Shopware

- **Installed and locked before it opens.** On the first boot Shopware's own deployment helper installs the shop from the command line before the web server starts: the database, the storefront sales channel on your Railway domain, the theme, and the first administrator with the generated `INSTALL_ADMIN_PASSWORD`. There is no web installer, and the shop refuses to open while any administrator still has Shopware's published default password.
- **Two services.** Shopware (PHP 8.4 on FrankenPHP, with the message queue worker and scheduled tasks running next to it, so mails, indexing and imports happen without the Administration open) and MariaDB 11.4. Product images, thumbnails, the compiled theme, invoices and documents, the sitemap and the extensions you upload live on a volume at `/data`; the database has its own.
- **Secrets generated.** `APP_SECRET` (which signs every Administration and API token), the administrator's password and the database passwords are generated at deploy.
- **Real visitor addresses.** Shopware trusts only Railway's edge, so it builds https links, and its sign-in rate limits apply per visitor instead of to one shared address.
- **A clear page instead of a crash loop.** If the volume is missing, the database refuses the credentials, a variable is unusable or the plan's memory is too small, the service shows a page that says what to fix and touches nothing.

## Common Use Cases

- A B2C online shop with your own domain, payments and shipping rules
- Several storefronts, languages and currencies from one Administration
- Headless commerce: the Store API and Admin API behind your own frontend
- Trying Shopware 6 and its extensions before committing to a host

## Dependencies for Shopware Hosting

- MariaDB (included)

### Deployment Dependencies

- [Shopware source on GitHub](https://github.com/shopware/shopware)
- [Shopware's production Docker image](https://github.com/shopware/docker)
- [Shopware documentation](https://developer.shopware.com/docs/)
- [Template source on GitHub](https://github.com/two-workspaces/shopware)

### Implementation Details

**Sign in.** Wait for the first deploy to finish (the install takes two to four minutes; a page says so meanwhile), open the service's domain and go to `/admin`. The username is `admin` (`INSTALL_ADMIN_USERNAME`) and the password is `INSTALL_ADMIN_PASSWORD` from the Shopware service's **Variables** tab. Change it in the Administration afterwards: editing the variable later has no effect. The first-run wizard is skipped; the shop's language and currency come from `INSTALL_LOCALE` (`en-GB`) and `INSTALL_CURRENCY` (`EUR`), set before the first deploy. The storefront starts as "Demostore" with no products: rename it under **Sales Channels > Storefront**.

**Memory.** Measured on Railway: Shopware with its queue worker uses about 0.25–0.35 GB (0.36 GB at most during the install) and MariaDB about 0.17 GB, so each fits the 0.5 GB per-service limit of the Free plan. PHP serves two requests at a time at 0.5 GB and more on bigger limits. Below 0.45 GB the service shows a page instead of starting. Together they cost about $5 a month in memory.

**Custom domain.** Add it to the Shopware service in Railway, then in the Administration open **Sales Channels > Storefront > Domains** and add `https://your-domain` with the language and currency. Set `APP_URL` to it as well and redeploy.

**Email.** Shopware sends order confirmations and password resets through the mailer in **Settings > System > Mailer**. Railway opens outbound SMTP on the Pro plan only; on the other plans use an extension that sends through an email provider's HTTPS API.

**Extensions.** Plugins and apps uploaded in **Extensions > My extensions** are kept on the volume and refreshed on every deploy. Store extensions need a Shopware Account.

**Updates.** Shopware's code is in the image, not on the volume, so updates arrive as a new version of this template: redeploying runs the database migrations before the shop opens. The Administration's own updater is turned off. Back up the database first.

Notes and limits:

- Copilot and the other Shopware-hosted services in the Administration need a Shopware Account.
- Search uses the database (no OpenSearch), which is fine for catalogues up to a few thousand products.
- Sessions are kept in the container, so a redeploy signs everyone out; carts are kept in the database.
- Back up the MariaDB database and the volume before updates: Railway volumes aren't a portable backup.
- This template is independent of shopware AG, which owns the Shopware name and logo. Shopware is MIT; this template's wrapper files are MIT.

## Why Deploy Shopware on Railway?

Railway is a singular platform to deploy your infrastructure stack. Railway will host your infrastructure so you don't have to deal with configuration, while allowing you to vertically and horizontally scale it.

By deploying Shopware on Railway, you are one step closer to supporting a complete full-stack application with minimal burden. Host your servers, databases, AI agents, and more on Railway.
