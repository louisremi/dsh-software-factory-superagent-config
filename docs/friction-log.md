# Friction log

What got in the way while setting up this stack, so that the next person has less of it. Written as it happens. No secrets.

**Rule:** a small, clean fix goes upstream. A workaround here needs an entry that says why.

Repositories: **factory** is louisremi/dsh-software-factory, **superagent** is louisremi/dsh-superagent-prototype, **reference** is the private deployment this one is modelled on.

| # | Step | What happened | Workaround here | Clean fix | Status |
| --- | --- | --- | --- | --- | --- |
| 1 | Superagent config in Git | A fresh container refuses to start when its config folder already has files, so a folder mounted from Git can never be used for a first start | none, waiting for the fix | superagent: `seed.js --write --keep-config`; factory: use it in the entrypoint | released in superagent v0.1.0-augmented.8 ([#38](https://github.com/louisremi/dsh-superagent-prototype/pull/38)); [factory#417](https://github.com/louisremi/dsh-software-factory/pull/417) |
| 2 | Config validation in CI | No command checks a config folder; a mistake shows only when the container fails to start | none | superagent: `seed.js --check` | released in superagent v0.1.0-augmented.8 ([#38](https://github.com/louisremi/dsh-superagent-prototype/pull/38)) |
| 3 | Superagent config in Git | The Compose overlay does not pass `DSH_SUPERAGENT_CONFIG_DIR` or `DSH_SUPERAGENT_CONFIG_READONLY`, and no guide covers this setup | set in our own Compose file | factory: pass them through, add a guide | [factory#417](https://github.com/louisremi/dsh-software-factory/pull/417) |
| 4 | Changing seeded settings | `DSH_SUPERAGENT_*` settings do nothing after the first start, without a message | settings live in files | factory: warn about variables without effect | first start warns in [factory#417](https://github.com/louisremi/dsh-software-factory/pull/417); later starts: [factory#398](https://github.com/louisremi/dsh-software-factory/issues/398) |
| 5 | Deploy workflow | Ignoring `**.md` changes, as the reference does, silently skips prompt edits. `paths-ignore` cannot make exceptions with `!` | explicit `paths` list | put a working workflow in a template | candidate |
| 6 | Deploying changed files | Compose does not restart a service when a mounted file or a file secret changes, and a file mounted on its own keeps its old content after `rsync` | hash labels in `scripts/deploy-remote.sh` | share the script in a template | candidate |
| 7 | Docker sidecar scripts | `dind/*.sh` are not in any image, so they are copied by hand | copies, compared with the release in CI | factory: ship them in an image or as release assets | [factory#384](https://github.com/louisremi/dsh-software-factory/issues/384) |
| 8 | Several Docker networks | Compose `priority` does not decide which network is `eth0`, so the web port can listen on the wrong one | `interface_name` | factory: fix the example | [factory#387](https://github.com/louisremi/dsh-software-factory/issues/387) |
| 9 | Custom `DSH_HOME` | A new volume mounted anywhere but the default path belongs to root, and the container cannot write to it | the volume is prepared before the first start | factory: mention it for the default user too, not only for `user:` overrides | confirmed: volumes are created with uid 1000 by the migration script |
| 10 | Creating the VM | Unraid has no tool to build a cloud-init ISO, and nothing upstream describes the VM | `host/create-vm.sh` | factory: link a VM recipe from the Kata guide | candidate |
| 11 | Tailnet setup | Tagging the VM drops its owner's access to the model servers, which is easy to miss | grants listed in the README | template: include a policy snippet | candidate |
| 12 | Accounts and secrets | Two GitHub Apps, an OAuth client, an auth key, a policy edit and up to ten secrets, all by hand | checklist in the README | a setup wizard | candidate |
| 13 | Upgrading an existing profile to dsh 0.4 | Two of eight plugins were skipped as incompatible and the sign-in plugin was missing. Each skip is only a log line, and the harness still starts | `dsh-lr/upgrade-profile.sh`, which fails while a plugin is skipped | factory: one command that brings a profile to the image's plugin versions | [factory#316](https://github.com/louisremi/dsh-software-factory/issues/316) |
| 14 | Replacing a sign-in plugin | After `dsh-oidc-login` is removed on purpose, every start suggests adding it back | ignore the message | factory: do not suggest one sign-in plugin when the other is configured | candidate |
| 15 | Rehearsing with real data | A copied Harness home holds live OAuth logins, schedules and SSH keys. Started online, it could rotate the original's login or run its schedules twice | rehearsed without network, schedules or keys | factory: a migration guide that says so | candidate |
| 16 | Secret scanning | GitGuardian reports `[R9700_API_KEY]=secrets/r9700_api_key`, a file path, as a leaked secret | mark it as a false positive | none here | noted |
