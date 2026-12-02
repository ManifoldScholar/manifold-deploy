# Manifold Self-Hosted Deployment

This repository serves as a template and CLI tool for deploying [Manifold](https://manifoldapp.org) ([Github](https://github.com/ManifoldScholar/manifold)) on a single VM using [Kamal 2](https://kamal-deploy.org/).

## Overview

**Kamal** is a deployment tool by [37 Signals](https://37signals.com/) that orchestrates Docker containers on remote servers via SSH, providing zero-downtime deploys, rolling restarts, and accessory service management without unnecessary complexity.

Manifold is a twelve-factor application: the images are immutable, configuration comes entirely from environment variables, and the only persistent state is the **database** and **asset storage**. Everything else can be destroyed and redeployed.

Since Manifold version 9, Kamal is Manifold's supported deployment orchestrator.

## Features

- User-friendly CLI wizard to create Kamal configurations and secrets
- Support for managed or local (accessory) Postgres databases
- Support for cloud (S3) or local asset storage
- Automatic SSL certificate generation (via [Kamal Proxy](https://github.com/basecamp/kamal-proxy) and [Let's Encrypt](https://letsencrypt.org/))
- Easy reconfiguration, redeployment, log access, and server access.

## Prerequisites

- **Ruby ≥ 3.2** and Bundler on your local machine (to run the `bin/deploy` CLI).
- A **server** (bare-metal or VM) running a recent Linux distribution (Ubuntu 22.04+ recommended) with:
  - At least **4 GB RAM** (8 GB recommended).
  - **2 vCPUs**.
  - At least **40 GB SSD** persistent storage.
  - **Ports 80 and 443 open** to the internet (required for HTTPS and Let's Encrypt).
  - SSH access as `root`, or a non-root user set up for Docker (see [Deploying as a non-root user](#deploying-as-a-non-root-user)). Kamal installs Docker on first setup, if needed.
- A **domain name** pointing at the server's IP (optional, but required for HTTPS/SSL - strongly recommended for production use).
- Local `git`, `ssh`, and `scp` clients.

## Quick Start

### 1. Clone this repository to your local workstation

```bash
git clone https://github.com/ManifoldScholar/manifold-deploy.git manifold-deploy

cd manifold-deploy
```

### 2. Install the required Ruby gems

```bash
bundle install
```

### 3. Run the deployment configuration tool

```bash
bin/deploy configure
```

This command launches an interactive wizard that asks about your server and how you want Manifold to run, then writes the deployment config and secrets for your installation.

**NOTE**: `Destination` is the unique name of your deployment configuration. It is referred to throughout this document when required as an argument for CLI commands as `<dest>`. You can create and manage multiple Manifold installations by giving them each a unique destination name.

| Prompt | Default | Notes |
| --- | --- | --- |
| Destination name | `production` | Names this instance (e.g. `production`, `staging`). Enter the name of an existing destination to edit it. |
| Server IPv4 address | (required) | Your server's public IP address. |
| Domain name | (blank) | The domain name that is configured in DNS to point to your server. If blank, Manifold will be available at the IP address, but SSL will be disabled. |
| Image source | `prebuilt` | Whether to use official images (`prebuilt`) or build Manifold yourself (`build`). Using official images is recommended. |
| Manifold version | `v10` | Prebuilt only. A major (`v10`), minor (`v10.0`), or exact (`v10.0.0`) Manifold version to deploy. |
| Server architecture | `amd64` | Build only. `amd64` or `arm64`, matching your server. |
| Database | `local` | `local` runs a Postgres container; `external` connects to a managed database (prompts for host, port, user, name, password). |
| PostgreSQL version | `17` | Local DB only. Pick a major version. On reconfigure you may move up but never down. |
| Storage backend | `local` | `local` filesystem, `seaweedfs` (self-hosted S3 accessory), or `s3` (external). |
| Auto-generate secrets | `yes` | Generates cryptographically random keys and local-DB passwords for you. |

When you're done, the tool creates your deployment configuration and associated secrets: `config/deploy.<dest>.yml` and `.kamal/secrets.<dest>`.

Re-run the tool at any time to edit a destination (`bin/deploy configure -d <dest>`); existing secrets are preserved.

**Read the summary it prints at the end, which flags any external dependencies you must prepare before deploying (e.g. creating an external database).**

### 4. Deploy Manifold

```bash
bin/deploy setup -d <dest>
```

`bin/deploy setup` installs Docker on the server (if necessary), then deploys the application. The first deployment runs database setup and upgrades before the application starts; it will likely take several minutes. Wait until it's finished.

### 5. Create an administrator user

```bash
bin/deploy admin -d <dest>
```

This command will output a randomly-generated password for this user. Record it in a password manager.

### 6. Launch Manifold

After the first deployment is complete, visit your domain (or `http://<server-ip>`) in a browser and log in with the admin credentials you created above.

## Subsequent Deployments

If you make changes and need to re-deploy, simply use:

```bash
bin/deploy deploy -d <dest>
```

## CLI Commands

There are 2 tools at your disposal for managing and interacting with your Manifold instance.

`bin/deploy` offers a number of convenient commands to update, import, destroy, or shell into your Manifold installation.

`bin/kamal` is a thin wrapper around Kamal, the underlying deployment mechanism. Use it for any Kamal command not already covered by `bin/deploy`.

**NOTE:** Use `bin/kamal`, not just `kamal`. `bin/kamal` includes custom logic that bypasses some config validations that are not necessary to deploy Manifold. Failing to do so may result in deployment failures.

### `bin/deploy`

| Command | Description |
| --- | --- |
| `configure` | Interactive wizard. Prompts for server, domain, image source, database, and storage, then writes the destination's config and secrets. |
| `setup -d <dest>` | First-time provisioning (installs Docker) and deploy. Wraps `kamal setup`. |
| `deploy -d <dest>` | Routine zero-downtime redeploy. Wraps `kamal deploy`. |
| `admin -d <dest>` | Create an admin user on the remote instance (prompts for email and name; a temporary password is assigned automatically). |
| `status -d <dest>` | Show containers, volumes, disk usage, and proxy status for the destination. |
| `logs <container> -d <dest>` | Tail a container's logs. `<container>` is one of `api`, `worker`, `client`, `db`, `storage`, `proxy`. Defaults to `--tail 100 -f`; append Docker log flags to override. |
| `remote -d <dest> <cmd>` | Run an arbitrary command on the server over SSH. |
| `import <backup.tar> -d <dest>` | Restore a v8 backup tar. **Careful!** This **destroys and replaces** the destination's database and uploaded files. This is irreversibly destructive. |
| `nuke -d <dest>` | Permanently destroy a destination: containers, volumes, and data. **Careful!** This is irreversibly destructive. |

Run `bin/deploy --help` for the full list, or `bin/deploy <command> --help` for usage.

### `bin/kamal`

First-time setup and routine deploys have dedicated `bin/deploy setup` / `bin/deploy deploy` commands above. For everything else, call Kamal through `bin/kamal`.

| Command | Description |
| --- | --- |
| `bin/kamal app logs -d <dest>` | Raw app logs (see `bin/deploy logs` for a friendlier wrapper). |
| `bin/kamal console -d <dest>` | Rails console in the `api` container. |
| `bin/kamal shell -d <dest>` | Bash shell in the `api` container. |
| `bin/kamal logs-{api\|client\|worker}` | Convenience access to logs in the named container. |

See [Kamal's documentation](https://kamal-deploy.org/docs/commands/view-all-commands/) for more.

## Architecture

### Containers

Kamal builds and manages the **API image**; everything else runs as a Kamal *accessory* on the same Docker network (`kamal`), reachable by container name.

| Container | Role | Notes |
| --- | --- | --- |
| API (`web` role) | Rails API | Terminates `/api/*`. On boot runs DB setup + `manifold:upgrade`, then Puma — migrations happen automatically on deploy. |
| Worker (`worker` role) | Background jobs | Same image as the API; runs GoodJob. Deployed together with the API, zero-downtime. |
| `manifold-<dest>-client` | SSR client (accessory) | Serves all non-`/api` routes. Internally proxies `/system` (uploads) and `/api/proxy` back to the API. |
| `manifold-<dest>-db` | PostgreSQL (accessory) | Only present when database = **local**. Runs `pgautoupgrade`; the major version is chosen in the wizard. |
| `manifold-<dest>-storage` | SeaweedFS (accessory) | Present when storage = **seaweedfs**. S3-compatible, proxied at `/{svc}-storage/*`. |
| `kamal-proxy` | TLS + routing | Terminates HTTPS, provisions Let's Encrypt certs, routes `/api/*` → API, everything else → client. Shared across destinations. |

The API and worker are Kamal **server roles** (Kamal-managed container names, versioned per deploy); identify them by role (`web`/`worker`) rather than a fixed name — e.g. `bin/deploy logs api` / `logs worker`. The client, db, and storage are **accessories** with stable per-destination names.

### Database

Two Postgres databases per destination: `<name>` (primary) and `<name>_cache`.

- **Local** — a [`pgautoupgrade`](https://github.com/pgautoupgrade/docker-pgautoupgrade) accessory with a persistent data directory, created and initialized automatically on deploy.
  - If you upgrade the PostgreSQL version, `pgautoupgrade` runs `pg_upgrade` in place on the next deployment. The database server will be offline while the upgrade is in progress, plan for downtime.
  - While problems are unlikely, it is strongly recommeded you **back up your database before an upgrade** to prevent irreversible data loss.
- **External** — a managed/existing Postgres you supply by host/port/user/name. You must create both the primary and cache databases yourself before the first deploy — see [Using an external database](#using-an-external-database).

### Storage

Where uploaded files (images, resources, assets) live:

- **Local** — a Docker volume (`manifold-<dest>-uploads`) mounted at `/srv/app/public/system` on the API and worker.
- **SeaweedFS** — a self-hosted, S3-compatible object-storage accessory (`manifold-<dest>-storage`), served through kamal-proxy at `/{svc}-storage/*`. Credentials are generated for you; public asset reads work out of the box via SeaweedFS's anonymous-read identity.
- **S3** — any external S3-compatible bucket (AWS, DigitalOcean Spaces, Cloudflare R2, etc.). You supply endpoint, region, bucket, and credentials.

**NOTE:** MinIO, previously a self-hosted S3-compatible option, has ceased development of their open source images, and we have removed it as a storage option. Existing installations using MinIO can continue to use it, but it is unsupported. We recommend migrating to a different storage option, such as SeaweedFS.

### Images

By default, prebuilt API and client images are pulled from GitHub Container Registry (`ghcr.io/manifoldscholar/...`), pinned to a version you choose (e.g. `v10`). Choosing **build** instead compiles images from the `manifold/` submodule at deploy time — use only for advanced/customized builds.

### Multiple destinations

Several destinations can share one server; each gets isolated containers, volumes, and data prefixed `manifold-<dest>-`, and all share the same `kamal-proxy` and Docker network.

```bash
bin/deploy configure -d production
bin/deploy configure -d staging
bin/deploy setup -d production
bin/deploy setup -d staging
```

Running production and staging on the same VM is possible but generally discouraged for production, due to resource contention and a shared blast radius.

### Files per destination

The wizard generates two **gitignored** files per destination that deep-merge on top of the committed `config/deploy.yml` base:

- `config/deploy.<dest>.yml` — Kamal config overrides.
- `.kamal/secrets.<dest>` — secret values.

Re-running `configure` regenerates these from your answers, so do not hand-edit the destination file; put persistent manual overrides in `config/deploy.yml`.

## Deploying as a non-root user

By default this template connects as `root`. To deploy as a regular user, set the SSH user in the committed base config (`config/deploy.yml`), **not** the destination file — the destination file is regenerated on every `configure` run and would discard the change:

```yaml
ssh:
  user: deploy
```

On the server, that user must:

- Have **Docker already installed**. When Docker is present, Kamal runs every command directly as the SSH user and never needs `sudo`. (Letting Kamal install Docker during `bin/deploy setup` instead requires passwordless `sudo`, which is out of scope here.)
- Be in the **`docker` group**, so it can run Docker without `sudo`. Verify with `docker ps` over SSH as that user.

> **Security note:** the `docker` group is root-equivalent — any member can start a container that mounts the host filesystem as root. A non-root SSH user keeps you from operating as root directly, but is not a meaningful privilege reduction on its own. Treat docker-group access as you would root.

## Using an external database

When you select `external` in the wizard, no Postgres container is deployed and you supply the connection details. **The deploy does not create the databases for you.**

Managed Postgres providers often omit the `postgres` maintenance database that Rails connects to when bootstrapping, so `rails db:create` fails (e.g. DigitalOcean ships `defaultdb`, not `postgres`, and you'll see `FATAL: database "postgres" does not exist`). Create **both** databases on your cluster before the first deploy — the cache database must be named `<db_name>_cache`:

```sql
CREATE DATABASE manifold_production;
CREATE DATABASE manifold_production_cache;
```

Also confirm the managed cluster allows connections from your server's IP. The same applies to **external S3 storage**: the bucket and credentials must exist before deploy; the wizard only records them.

## Environment Variables

These are written into the generated config by the wizard — you normally do not set them by hand. Listed here for reference and troubleshooting.

### Core

| Variable | Purpose |
| --- | --- |
| `RAILS_ENV` / `RACK_ENV` | Runtime environment (`production`). |
| `DOMAIN` | Public hostname (or server IP when no domain is set). |
| `SSL_ENABLED` | `true` with a domain; `false` for IP-only deploys. |
| `CLIENT_URL` / `CLIENT_BROWSER_API_URL` | Public URLs the client and browser use to reach the app. |
| `CLIENT_SERVER_API_URL` | Internal URL the client uses to reach the API (`http://manifold-<dest>-api:3011`). |
| `API_PORT` | API listen port (`3011`). |
| `CLIENT_SERVER_PORT` | Client listen port (`3010`). |
| `WORKER_COUNT` / `RAILS_MAX_THREADS` | Puma concurrency tuning. |

### Database

| Variable | Purpose |
| --- | --- |
| `RAILS_DB_HOST` / `RAILS_DB_PORT` | Primary DB host/port. |
| `RAILS_DB_USER` / `RAILS_DB_NAME` | Primary DB user/name. |
| `RAILS_CACHE_DB_*` | Same, for the cache database (`<name>_cache`). |
| `PGHOST` / `PGPORT` / `PGUSER` | Used by `psql`/`pg_dump` inside the container. |

### Storage (SeaweedFS / S3)

| Variable | Purpose |
| --- | --- |
| `S3_ENDPOINT` | S3-compatible endpoint URL. |
| `S3_REGION` | Bucket region. |
| `UPLOAD_BUCKET` | Bucket name. |
| `S3_FORCE_PATH_STYLE` | `true` for most providers; `false` for AWS S3. |
| `MANIFOLD_SETTINGS_STORAGE_*` | Primary storage backend + object prefixes. |

### Secrets (`.kamal/secrets.<dest>`)

| Variable | Purpose |
| --- | --- |
| `SECRET_KEY_BASE` / `RAILS_SECRET_KEY` | Rails session/crypto keys. |
| `POSTGRES_PASSWORD` | Local DB superuser password (local DB only). |
| `RAILS_DB_PASS` / `RAILS_CACHE_DB_PASS` / `PGPASSWORD` | Application DB password(s). |
| `S3_ACCESS_KEY_ID` / `S3_SECRET_ACCESS_KEY` | Object storage credentials (SeaweedFS or external S3; auto-generated for SeaweedFS). |

The wizard can auto-generate the Rails and local-DB secrets. The secrets file supports `$VAR` and `$(command)` substitution, so derived values are set automatically.

## Backups

Persistent data lives on the server only when the corresponding service runs locally:

| Data | Location | When it exists |
| --- | --- | --- |
| Database | `manifold-<dest>-db` data directory | Local DB only |
| Uploads (local) | `manifold-<dest>-uploads` Docker volume | Local storage only |
| Uploads (SeaweedFS) | `manifold-<dest>-storage` data directory | SeaweedFS only |
| Uploads (S3) | External S3 bucket | External S3 only |

Dump a **local** database directly from the running Postgres container (external databases should be backed up via your provider's tooling):

```bash
bin/deploy remote -d production \
  "docker exec manifold-production-db pg_dump -U manifold manifold_production" > backup.sql
```

For **local-storage** uploads, copy the uploads volume off the server; on **S3**, rely on your bucket's own backup/versioning. Run backups on a schedule and store them off the server.

Always take a fresh database dump **before raising the PostgreSQL version**, since the upgrade runs in place on the next deploy and cannot be rolled back.

### Importing a v8 backup

To migrate from a legacy (v8 or earlier) installation, use the `.tar` produced by the [documented Manifold backup approach](https://manifoldscholar.github.io/manifold-docusaurus/docs/administering/backup_restore):

```bash
bin/deploy import -d production ./manifold-backup-YYYY-MM-DD.tar
```

The tar must contain `dump.sql` and an `uploads/` directory at its root (the standard v8 layout). The command uploads and extracts it, stops the web and worker containers, drops and reloads the database, replaces the destination's uploaded files, reboots the app (running migrations and `manifold:upgrade` on startup), and reindexes search.

This **replaces** all database and file data for the destination — you must type `yes` to confirm. Run `bin/deploy configure -d <dest>` first if the destination is not yet configured. Only v8 **filesystem** backups are supported as a source; if your v8 instance already used S3, copy the bucket contents to your new bucket directly instead.

## Troubleshooting

- **Site returns 503 right after deploy** — the API is still running migrations/upgrades. Watch progress: `bin/deploy logs api -d <dest>`.
- **Check what's running** — `bin/deploy status -d <dest>`.
- **Tail any container** — `bin/deploy logs <api|worker|client|db|storage|proxy> -d <dest>`.
- **Open a Rails console** — `bin/kamal console -d <dest>`.
- **Shell on the server** — `bin/deploy remote -d <dest> <command>`.
- **Build fails during `bin/deploy setup`** (build mode only) — ensure the submodule is checked out: `git submodule update --init --remote --recursive -- manifold`.
- **TLS certificate not issued** — confirm the domain's DNS resolves to the server IP and that ports 80/443 are open; Let's Encrypt must reach the server to issue the cert.
- **Client can't reach the API** — all containers must be on the `kamal` Docker network. Verify: `bin/deploy remote -d <dest> "docker network inspect kamal"`.
- **`/api` returns 502/404** — the API may not be healthy: `bin/deploy logs api -d <dest>`.
- **External DB connection fails** — verify both `<name>` and `<name>_cache` exist, the credentials in the secrets file are correct, and the cluster allows your server's IP.
- **Assets return 404** — on local storage, confirm the uploads volume is mounted; on S3, verify `S3_ENDPOINT`, `UPLOAD_BUCKET`, and `S3_REGION`, and that the access keys have `s3:GetObject`/`s3:PutObject` on the bucket.
- **Kamal leaves orphaned containers after a failed remove** — use `bin/deploy nuke -d <dest>`, which cleans up gracefully, then `bin/deploy setup -d <dest>` to redeploy.

## Development

The CLI lives in `lib/manifold/`. The committed base config is `config/deploy.yml`; per-destination files and secrets are generated and gitignored.

To build images locally instead of pulling from GHCR, choose **build** in the wizard. This requires the Manifold source as a submodule:

```bash
git submodule update --init --remote --recursive -- manifold
```

The submodule tracks a Manifold release. Updating Manifold normally means bumping the image version via `bin/deploy configure -d <dest>` (prebuilt mode), then `bin/deploy deploy -d <dest>`. In build mode, advance the submodule pointer and redeploy.

## Testing

```bash
bundle install   # includes the test group
rake test        # run the full Minitest suite (test/**/*_test.rb)
```

The suite covers the local CLI logic only — it never touches a server. Full deploys are validated by running `bin/deploy` and `bin/kamal` against a real server.

## License

This deployment template is provided as-is. Manifold itself is licensed under the [GNU General Public License v3.0](https://github.com/ManifoldScholar/manifold/blob/main/LICENSE.md).
