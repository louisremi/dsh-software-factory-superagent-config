# dsh-software-factory-superagent-config

Deployment of a [DSH Software Factory](https://github.com/DshSoftwareFactory/dsh-software-factory) stack in a VM (`dsh-factory`) on an Unraid host, reachable from the tailnet only. This repository is public: it holds configuration and prompts, never secrets.

| Service | Role | Runtime |
| --- | --- | --- |
| `dsh-lr` | personal Harness, https://dsh-lr.tail668c20.ts.net | runc |
| `dind-dsh` | its Docker daemon | Kata microVM |
| `shodh-memory` | its memory server, not published | runc |
| `superagent-sf` | Superagent maintaining DshSoftwareFactory/dsh-software-factory as `lrb-superagent1`, https://superagent-sf.tail668c20.ts.net | runc |
| `dind` | its Docker daemon | Kata microVM |
| `browser` | its isolated headless browser | runc |
| `backup` | nightly encrypted backup of `dsh-lr` | runc |
| `tsdproxy` | publishes the web UIs on the tailnet | runc |

## Changing something

Open a pull request. Merging it into `main` runs [deploy.yml](.github/workflows/deploy.yml): it validates, joins the tailnet as `tag:ci-sf`, copies the files to `/home/ubuntu/dsh-stack` over Tailscale SSH, and runs [scripts/deploy-remote.sh](scripts/deploy-remote.sh). Only services whose definition, mounted files or secrets changed restart. To roll back, revert the commit.

Changes to `README.md`, `docs/` and `host/` do not deploy.

### Superagent settings and prompts

They are the files in [superagent-sf/config](superagent-sf/config); the panel only shows them. Merging an edit restarts `superagent-sf` alone. Pausing stays in the panel.

| File | Content |
| --- | --- |
| `policy.yaml` | which requests are accepted, and from whom |
| `eval.yaml`, `executor.yaml` | models, number of workers, how a checkout is prepared |
| `sources/github.yaml` | the watched repository |
| `prompts/communication.md`, `prompts/delivery.md` | team prompts. They replace the built-in text, so compare them with the new defaults after an update |

Never give `lrb-superagent1` write access to this repository: it could change its own rules.

## Secrets (environment `production`)

| Secret | Used by |
| --- | --- |
| `DSH_LR_GITHUB_CLIENT_SECRET` | sign-in of `dsh-lr` |
| `SUPERAGENT_SF_GITHUB_CLIENT_SECRET` | sign-in of `superagent-sf` |
| `SUPERAGENT_SF_GH_TOKEN` | classic token of `lrb-superagent1`: `repo`, `read:org`, `notifications` |
| `DEEPSEEK_API_KEY`, `R9700_API_KEY`, `LLAMA_API_KEY` | model routes ([config/providers.patch.yml](config/providers.patch.yml)) |
| `SHODH_API_KEY` | `shodh-memory` and its plugin |
| `RESTIC_PASSWORD`, `RESTIC_REST_PASSWORD` | `backup`: encryption, and access to the server on the host |
| `BACKUP_HEALTHCHECK_URL` | `backup`: healthchecks.io ping URL |
| `TSDPROXY_AUTHKEY` | tsdproxy, to register its tailnet nodes |
| `TS_OAUTH_CLIENT_ID`, `TS_OAUTH_SECRET` | the deploy job only |

To rotate one, update it and run the deploy workflow by hand.

## Backups

### Harness and workspace

The `backup` service sends an encrypted [restic](https://restic.net) backup of the `dsh-lr` home (sessions, settings, logins) and workspace to the Unraid host every night at 00:45. Its access is append-only: it cannot delete backups. The host keeps 7 daily, 5 weekly and 12 monthly ones, and copies them to S3 at 02:00. [backup/excludes.txt](backup/excludes.txt) lists what is left out, all `.tmp` folders among it.

**Without the restic password nothing can be restored.** It is in the `RESTIC_PASSWORD` secret, which GitHub never shows again, and on the host in `/mnt/user/system/duplicity/dsh-backup/restic_password`. Keep a copy in a password manager.

In the VM's `~/dsh-stack`:

```sh
docker compose exec backup /backup/run.sh once     # back up now
docker compose exec backup sh                      # then, to look at or restore from backups:
  export RESTIC_PASSWORD_FILE=/run/secrets/restic_password RESTIC_CACHE_DIR=/tmp/restic
  export RESTIC_REST_PASSWORD="$(cat /run/secrets/restic_rest_password)"
  restic snapshots
  restic find 'name-of-the-file'
  restic restore latest --include /workspace/some/folder --target /tmp/restore
```

`/tmp` in that container holds 512 MB. For more, run restic with a target volume of your own.

The Superagent is not backed up: its settings are in this repository, and only its Ticket history would be lost.

### shodh

Every night at 01:30 the Unraid host fetches [scripts/shodh-export.sh](scripts/shodh-export.sh) over SSH: it makes a fresh backup of every user, keeps the last 7, and streams them. The host then ships them to S3. Its key can run nothing else: in the VM's `~/.ssh/authorized_keys` it starts with `restrict,command="/home/ubuntu/dsh-stack/scripts/shodh-export.sh"`.

The host uses the VM's LAN address, so keep it stable with a DHCP reservation.

To restore, put the `backups/` folder into the `shodh-data` volume, owned by uid 1000, start `shodh-memory`, and for each user `POST /api/backup/restore` with `{"user_id": "…", "backup_id": N}`. Then restart it.

## One-time setup

1. **VM**, as root on the Unraid host: `SSH_PUBKEY="ssh-ed25519 …" ./host/create-vm.sh`. Then in the VM: `sudo SWAP_SIZE=4G ./host/setup-swap.sh` and `sudo ./host/install-kata.sh`, which fails unless the guest kernel differs from the VM's.
2. **Tailnet policy** (admin console, Access controls). Merge into the existing policy:

   ```jsonc
   "tagOwners": {
     "tag:ci-sf":   ["autogroup:admin"],
     "tag:dsh-vm":  ["autogroup:admin"],
     "tag:dsh-web": ["autogroup:admin"],
   },
   "grants": [
     // Not needed while the policy still allows everything to everyone.
     { "src": ["tag:ci-sf"],        "dst": ["tag:dsh-vm"],  "ip": ["tcp:22"] },
     { "src": ["autogroup:member"], "dst": ["tag:dsh-web"], "ip": ["tcp:443"] },
     { "src": ["autogroup:admin"],  "dst": ["tag:dsh-vm"],  "ip": ["tcp:22"] },
     // Model servers: a tagged machine has none of its owner's access.
     { "src": ["tag:dsh-vm"], "dst": ["100.101.235.30"], "ip": ["tcp:8731"] },
     { "src": ["tag:dsh-vm"], "dst": ["100.123.169.10"], "ip": ["tcp:8004"] },
     // Backup server on the Unraid host.
     { "src": ["tag:dsh-vm"], "dst": ["100.96.232.97"], "ip": ["tcp:8765"] },
   ],
   "ssh": [
     { "action": "accept", "src": ["tag:ci-sf"],       "dst": ["tag:dsh-vm"], "users": ["ubuntu"] },
     { "action": "accept", "src": ["autogroup:admin"], "dst": ["tag:dsh-vm"], "users": ["ubuntu"] },
   ],
   ```
3. **Join the VM:** `sudo tailscale up --ssh --advertise-tags=tag:dsh-vm`, then open the link it prints.
4. **Tailscale credentials:** an OAuth client (scope *Auth Keys* write only, tag `tag:ci-sf`) for the deploy job, and a reusable auth key with tag `tag:dsh-web` for tsdproxy. The auth key expires after 90 days at most. Web UIs already registered keep working; renew the key before adding a new one or after losing the `tsdproxy-data` volume.
5. **Sign-in:** a GitHub App per web UI with no permissions, no webhook and the callback `https://<name>.tail668c20.ts.net/auth/github/callback`. Leave *Allow wildcard matching* off: a link that prefills the form switches it on. Its client ID goes in `compose.yaml`, its client secret in the secrets.
6. **GitHub:** environment `production` limited to `main`, with the secrets above, and a ruleset on `main` requiring a pull request and the `validate` check.
7. **Data:** the `dsh-lr-home` and `dsh-lr-workspace` volumes must belong to uid 1000 before `dsh-lr` starts, since `DSH_HOME` is not the image's default. `shodh-data` too.

Problems met on the way are in [docs/friction-log.md](docs/friction-log.md).
