# Neuplace CE Updater

Small single-purpose sidecar container that watches `/updater-requests/request`, verifies the release against the static CE manifest and Cosign public key, creates a MySQL backup in `/backups`, updates `NEUPLACE_VERSION=<version>@<digest>` in `.env`, runs migrations, restarts only the application services (`app worker scheduler reverb`), and rolls back on health or stability failures.

## Cosign Public Key

`cosign.pub` in this folder is the public key that release images are signed with. The updater image carries the same key and rejects any update it cannot verify with it.

The updater's source, Dockerfile and tests are in [openorg-dev/neuplace](https://github.com/openorg-dev/neuplace) under `docker/updater/` and `tests/ce-updater/`.

## Updating the Updater Container

Because the updater cannot safely recreate itself during a self-update (`docker compose up` would terminate its own container before writing `status.json`), update it manually on the host when a new updater version is published:

1. Verify the new updater image signature against your local `cosign.pub`:
   ```bash
   cosign verify --key cosign.pub --insecure-ignore-tlog=true \
     ghcr.io/openorg-dev/neuplace-ce-updater:<vX.Y.Z@sha256:...>
   ```
2. Update `NEUPLACE_UPDATER_VERSION=<vX.Y.Z@sha256:...>` in `.env` (and pull any updated `docker-compose.yml` if needed).
3. Recreate only the `updater` service:
   ```bash
   docker compose pull updater && docker compose up -d --no-deps updater
   ```
