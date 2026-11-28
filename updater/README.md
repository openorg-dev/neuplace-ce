# Neuplace CE Updater

Small single-purpose sidecar container that watches `/updater-requests/request`, verifies the release against the static CE manifest and Cosign public key, creates a MySQL backup in `/backups`, updates `NEUPLACE_VERSION=<version>@<digest>` in `.env`, runs migrations, restarts only the application services (`app worker scheduler reverb`), and rolls back on health or stability failures.

## Cosign Public Key

`docker/updater/Dockerfile` copies `docker/updater/cosign.pub` into `/etc/neuplace-updater/cosign.pub` at build time.

- No real signing key is committed in the repository until the release key-pair is generated (`cosign.pub.example` shows the expected format).
- If `docker/updater/cosign.pub` is missing, building the updater image fails immediately.
- `release-ce.yml` validates that `docker/updater/cosign.pub` exists and does not contain placeholder text before building or signing any release.
- Without a valid public key at `COSIGN_PUBLIC_KEY` (default `/etc/neuplace-updater/cosign.pub`), `updater.sh` fails closed (`status=rejected`) and refuses to pull or apply any update.

## Updating the Updater Container

Because the updater cannot safely recreate itself during a self-update (`docker compose up` would terminate its own container before writing `status.json`), update it manually on the host when a new updater version is published:

1. Verify the new updater image signature against your local `cosign.pub`:
   ```bash
   cosign verify --key cosign.pub --insecure-ignore-tlog=true \
     ghcr.io/kaanguryuva/neuplace-ce-updater:<vX.Y.Z@sha256:...>
   ```
2. Update `NEUPLACE_UPDATER_VERSION=<vX.Y.Z@sha256:...>` in `.env` (and pull any updated `docker-compose.yml` if needed).
3. Recreate only the `updater` service:
   ```bash
   docker compose pull updater && docker compose up -d --no-deps updater
   ```

## Testing

Fast stubbed scenarios (runs in PR CI):
```bash
bash tests/ce-updater/run.sh
```

Full Docker + Cosign + local `registry:2` + MySQL E2E scenarios (runs in `release-ce.yml` against the built candidate images):
```bash
# Build candidate images locally first (use a temporary cosign.pub for updater; e2e.sh mounts its own test key):
docker build -f docker/app/Dockerfile --target ce -t neuplace-ce:candidate .
tmp=$(mktemp -d) && cp docker/updater/Dockerfile docker/updater/updater.sh "$tmp/" && cp docker/updater/cosign.pub.example "$tmp/cosign.pub"
docker build -t neuplace-ce-updater:candidate "$tmp" && rm -rf "$tmp"

bash tests/ce-updater/e2e.sh neuplace-ce:candidate neuplace-ce-updater:candidate
```
