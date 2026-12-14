# Neuplace Community Edition

Neuplace Community Edition (CE) runs the full Neuplace application on your own machine or server using Docker Compose. All Pro features are enabled out of the box with billing hidden, sign-in uses your own Google OAuth client, and access is restricted to an explicit email allowlist.

Follow this guide in order: check prerequisites, create your Google OAuth credentials, download the CE files, run the installer, put Caddy in front for HTTPS (if not using `localhost`), and verify your first login.

## Prerequisites

- **Operating system:** Linux or macOS host with `bash`, `openssl`, `curl`, and `jq` installed (plus standard POSIX utilities `tr`, `sed`, `awk`, `grep`).
  - **Architecture:** Published container images (`ghcr.io/openorg-dev/neuplace-ce` and `ghcr.io/openorg-dev/neuplace-ce-updater`) are built for **`linux/amd64` only**. ARM Macs (Apple Silicon) run them under Docker Desktop emulation.
- **Docker & Compose:** Docker Engine with the `docker compose` v2 plugin.
- **Domain & ports:** For anything other than `http://localhost`, you need a domain name pointing to your server with ports **80** and **443** open for TLS. Neuplace itself binds only to `127.0.0.1:8080` (configurable) and does not expose MySQL or Redis to the host.
- **Google account:** A Google account (personal Gmail or Google Workspace) to create your OAuth client in Google Cloud Console.
- **AI provider (optional):** Auto Tagging needs Google Gemini (an API key) or Ollama on your own computer. The installer does not ask for it; the owner connects one later in **Settings > AI**.

## Download

Clone the repository or download `install.sh` and `docker-compose.yml` into a dedicated folder:

```bash
git clone https://github.com/openorg-dev/neuplace-ce.git
cd neuplace-ce
```

Or download just the two required files:

```bash
mkdir -p neuplace-ce && cd neuplace-ce
curl -fsSLO https://raw.githubusercontent.com/openorg-dev/neuplace-ce/main/install.sh
curl -fsSLO https://raw.githubusercontent.com/openorg-dev/neuplace-ce/main/docker-compose.yml
chmod +x install.sh
```

> **Note:** `install.sh` writes `.env` in the current working directory and does not read `docker-compose.yml` itself, but `docker-compose.yml` expects `.env` in the same folder (and mounts both `./docker-compose.yml` and `./.env` into the `updater` service). Keep `install.sh`, `docker-compose.yml`, and `.env` together in the same directory.

## Step 1: Create Your Google OAuth Client

Each Community Edition server uses its own Google OAuth client so your tokens stay strictly between your Google account and your server.

### 1. Create a project and enable APIs

1. Open [Google Cloud Console](https://console.cloud.google.com/) and create a new project (or select an existing one).
2. Go to **APIs & Services → Library**, search for **Gmail API**, and click **Enable**.
3. Return to **APIs & Services → Library**, search for **YouTube Data API v3**, and click **Enable**.

### 2. Configure the OAuth consent screen & Audience

1. Go to **Google Auth Platform → Overview** (or **APIs & Services → OAuth consent screen**) and click **Get started**.
2. Enter an **App name** (for example, `Neuplace`) and your email address as **User support email** and **Developer contact email**.
3. Under **Audience**, choose your user type:
   - **Google Workspace:** Select **Internal**. No verification is needed, there is no unverified-app warning screen, and refresh tokens do not expire after 7 days.
   - **Personal Gmail (`@gmail.com`):** Select **External**. After creating the branding, open **Audience** and click **Publish app** to move it to **In production** (unverified). This avoids the 7-day token expiration that Google enforces on External apps in Testing mode. When you sign in, Google will show an *"unverified app"* warning—click **Advanced → Go to Neuplace (unsafe)** (it is your own OAuth client).
   - **Fallback (Testing mode):** If you leave an External app in **Testing**, add your Google email under **Test users**. Note that Google expires refresh tokens every 7 days in Testing mode, requiring you to reconnect Gmail.

### 3. Scopes

Under **Data Access → Add or remove scopes**, you can add the scopes Neuplace requests (or let Google prompt for them at runtime):

- `openid`, `email`, `profile` — Google sign-in
- `https://www.googleapis.com/auth/gmail.readonly` — read-only Gmail category sync
- `https://www.googleapis.com/auth/gmail.modify` — only if `GMAIL_READ_STATE_SYNC_ENABLED=true` (off by default)
- `https://www.googleapis.com/auth/youtube.readonly` — YouTube subscriptions sync

### 4. Create the OAuth Client ID

1. Go to **Clients → Create client** and choose **Web application**.
2. Under **Authorized redirect URIs**, add **both** URIs using your exact `APP_URL` (no trailing slash):
   ```text
   https://neuplace.example.com/auth/google/callback
   https://neuplace.example.com/google/callback
   ```
   The first handles Google sign-in; the second handles Gmail and YouTube authorization. For local-only testing, replace `https://neuplace.example.com` with `http://localhost:8080` (or your chosen port).
3. Click **Create** and copy your **Client ID** and **Client Secret**.

## Step 2: Run the Installer

From the directory containing `install.sh` and `docker-compose.yml`, run:

```bash
./install.sh
```

The script fetches the latest digest-pinned release references from `https://neuplace.app/ce/latest.json` (or accepts explicit `--version-ref` and `--updater-ref` flags) and prompts you for five values:

1. **Public `APP_URL`** — Default: `http://localhost`. For a domain, enter e.g. `https://neuplace.example.com`. Used to set `APP_URL`, `GOOGLE_LOGIN_REDIRECT_URI`, `REVERB_HOST/PORT/SCHEME`, and `SESSION_SECURE_COOKIE`.
2. **Host HTTP port to bind on `127.0.0.1`** — Default: `8080`. Sets `APP_PORT`. For a `localhost` or `127.0.0.1` URL without a port, the installer adds this port to `APP_URL` (e.g. `http://localhost:8080`); if the URL already has a different port, it stops with an error. Use the same `http://localhost:<port>` in your Google redirect URIs.
3. **Google OAuth Client ID** — Sets `GOOGLE_CLIENT_ID`.
4. **Google OAuth Client Secret** — Hidden prompt. Sets `GOOGLE_CLIENT_SECRET`.
5. **Owner Google email address** — Sets `CE_ALLOWED_EMAILS`. The first address in this list is the installation owner and receives admin privileges (`ce-admin`).

`install.sh` generates separate 32-byte random keys for `APP_KEY` and `GOOGLE_TOKEN_KEY`, plus random passwords and secrets for MySQL, Redis, and Reverb, writes `.env` with `chmod 600`, and refuses to overwrite an existing `.env`.

> **Important — Back up your `.env` file separately**
>
> The `backups` volume only stores MySQL database dumps—it does not include `.env`. Copy `.env` to a password manager or encrypted backup right away. If `GOOGLE_TOKEN_KEY` is lost or rotated, stored Google OAuth tokens cannot be decrypted and every user must reconnect Google; if `APP_KEY` is lost, sessions and encrypted values cannot be read.

## Step 3: Configure HTTPS with Caddy

Google only allows `http://` OAuth redirect URIs on `localhost`. If you access Neuplace over a domain name or a remote server, you must terminate TLS in front of it.

With [Caddy](https://caddyserver.com/) installed on the host, add your domain to `/etc/caddy/Caddyfile` (matching the `APP_PORT` you chose, default `8080`):

```caddyfile
neuplace.example.com {
    reverse_proxy 127.0.0.1:8080
}
```

Reload Caddy (`sudo systemctl reload caddy`). Caddy provisions and renews Let's Encrypt certificates automatically and proxies WebSocket connections (`/app`) to Neuplace.

## Step 4: Start Neuplace and Sign In

From your `neuplace-ce` directory (next to `docker-compose.yml` and `.env`), start the stack:

```bash
docker compose up -d
```

The `migrate` service runs database migrations first; once it completes, `app`, `worker`, `scheduler`, `reverb`, and `updater` start automatically.

Open your `APP_URL` in a browser and sign in with Google using the owner email address you entered in Step 2. Email/password login and public registration are disabled in CE; to allow additional users later, add their addresses as a comma-separated list to `CE_ALLOWED_EMAILS` in `.env` and run:

```bash
docker compose up -d --no-deps app
```

## Using Ollama for Auto Tagging

Auto Tagging can use models on your own computer instead of Gemini. In **Settings > AI**, connect Ollama with this address:

```
http://host.docker.internal:11434
```

Neuplace runs in Docker, so `localhost` would point to its own container.

On Linux, Ollama accepts connections only from the computer itself by default, so containers cannot reach it. Set `OLLAMA_HOST=0.0.0.0` for the Ollama service and restart it. Ollama has no password, so keep port 11434 closed to other networks with your firewall.

If you installed an earlier version, download the current `docker-compose.yml` and run `docker compose up -d`.

## Updating Neuplace CE

### One-click updates (Settings → Updates)

The installation owner can open **Settings → Updates** to check for releases and click **Update to vX.Y.Z**. When triggered, the `updater` container:

- Verifies the version and digest against `https://neuplace.app/ce/latest.json` and rejects downgrades.
- Verifies the image signature with Cosign using its baked-in public key.
- Creates a gzipped MySQL backup inside the `backups` volume before touching any running service.
- Pulls the digest-pinned image, updates `NEUPLACE_VERSION` in `.env`, runs `migrate`, and restarts `app`, `worker`, `scheduler`, and `reverb`.

### Manual CLI update

You can always update manually from the host. First back up MySQL, then set the new digest-pinned `NEUPLACE_VERSION=<vX.Y.Z@sha256:...>` in `.env` (from `https://neuplace.app/ce/latest.json`) and run:

```bash
# 1. Back up MySQL
docker compose exec mysql sh -c 'mysqldump -u root -p"$MYSQL_ROOT_PASSWORD" --single-transaction "$MYSQL_DATABASE"' | gzip > backup.sql.gz

# 2. Update NEUPLACE_VERSION in .env, then pull, migrate, and restart app services
docker compose pull app && docker compose run --rm --no-deps migrate && docker compose up -d --no-deps app worker scheduler reverb
```

### Upgrading from v0.7.0 or v0.7.1

Images moved from `ghcr.io/kaanguryuva/*` to `ghcr.io/openorg-dev/*` in v0.7.2, so a one-click update from v0.7.0 or v0.7.1 fails signature verification. To move while keeping all data:

1. Keep your `.env` and Docker volumes.
2. Replace `docker-compose.yml` with the one in this repository.
3. In `.env`, set `NEUPLACE_VERSION=v0.7.2@<digest>` and `NEUPLACE_UPDATER_VERSION=v0.7.2@<updater_digest>` using the digests from `https://neuplace.app/ce/latest.json`, then run `docker compose pull && docker compose up -d`.

## Rollback and Restoring Backups

If a new release fails the `/up` healthcheck or stability window, the updater automatically reverts `NEUPLACE_VERSION` in `.env` and restarts the previous containers.

> **Database migrations are not rolled back automatically**
>
> If a failed update ran partial or incompatible schema migrations, keep the previous image pinned in `.env` and restore your pre-update dump from the `backups` volume.

```bash
# 1. List available pre-update backups
docker compose exec mysql ls -lh /backups

# 2. Stop application services while restoring
docker compose stop app worker scheduler reverb

# 3. Restore the chosen backup file into MySQL
docker compose exec -T mysql sh -c 'gunzip -c /backups/<backup-file.sql.gz> | MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -u root "$MYSQL_DATABASE"'

# 4. Start application services again
docker compose up -d --no-deps app worker scheduler reverb
```

## Disabling or Updating the Updater

If you prefer to manage updates strictly by hand without a container holding Docker socket access, stop the updater service:

```bash
docker compose stop updater
```

The updater cannot safely recreate itself during a one-click update. When a new updater version is published, verify its Cosign signature, update `NEUPLACE_UPDATER_VERSION` in `.env`, and recreate only the `updater` service:

```bash
cosign verify --key updater/cosign.pub --insecure-ignore-tlog=true \
  ghcr.io/openorg-dev/neuplace-ce-updater:<vX.Y.Z@sha256:...>

# Update NEUPLACE_UPDATER_VERSION=<vX.Y.Z@sha256:...> in .env, then:
docker compose pull updater && docker compose up -d --no-deps updater
```

## Verifying Image Signatures

You can verify both the application and updater container images directly with [Cosign](https://docs.sigstore.dev/cosign/system_config/installation/) using [`updater/cosign.pub`](updater/cosign.pub):

```bash
cosign verify --key updater/cosign.pub --insecure-ignore-tlog=true \
  ghcr.io/openorg-dev/neuplace-ce:<vX.Y.Z@sha256:...>

cosign verify --key updater/cosign.pub --insecure-ignore-tlog=true \
  ghcr.io/openorg-dev/neuplace-ce-updater:<vX.Y.Z@sha256:...>
```

## Zero Telemetry

Neuplace Community Edition sends no usage analytics, error reports, or telemetry to Neuplace servers. The only outbound request to `neuplace.app` is a daily `GET https://neuplace.app/ce/latest.json` check at `04:30` (and hourly on a fresh install until the first manifest is cached).

All other outbound traffic goes only to the services you connect or follow: Google OAuth/Gmail/YouTube, the AI provider you connect in **Settings > AI**, Gemini or your own Ollama (only when Auto Tagging is enabled), your RSS feeds, and source favicons.

## Troubleshooting

### Error 400: `redirect_uri_mismatch`

Ensure **both** `{APP_URL}/auth/google/callback` and `{APP_URL}/google/callback` are saved under Authorized redirect URIs in Google Cloud Console, matching the exact scheme (`https://` vs `http://`), host, and port in `.env` with no trailing slash.

### Access blocked or "Access is restricted to allowed email addresses"

If Google blocks you before sign-in, your OAuth app is in **Testing** mode and your email is missing from **Test users** (or publish the app to **In production**). If Neuplace rejects the login after Google redirects back, add your Google email to `CE_ALLOWED_EMAILS` in `.env` and recreate the `app` container (`docker compose up -d --no-deps app`).

### Certificate errors or Google rejecting HTTP redirect URIs

Google rejects `http://` redirect URIs for any address other than `localhost`. Verify your DNS record points to your server, ports 80 and 443 are reachable for Caddy's ACME challenge, and `APP_URL` in `.env` uses `https://`.

## License & Links

- Licensed under the [GNU Affero General Public License v3.0](LICENSE) (`AGPL-3.0`).
- Website & documentation: [https://neuplace.app](https://neuplace.app)
