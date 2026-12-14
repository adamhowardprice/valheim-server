# valheim-server

Setup scripts and config for the Lunastan Valheim dedicated server.

The server runs on a Hostinger VPS (Ubuntu 24.04, x86-64) with crossplay on, so Xbox players can join. It loads server-side mods through BepInEx and serves a live map at `https://lunastan.playermap.cloud`.

This repo is the record of how the server was built, so it can be rebuilt on a new machine. It holds no secrets and no world data.

## Status of these files

- `scripts/setup-server.sh` is the script that built the running server.
- `files/` matches what was pasted onto the VPS by hand on 7 and 8 December 2026.
- The other scripts package those hand-run commands. Their syntax and config-editing logic were checked, but they have not been run end to end on a VPS. Read a script before its first real run.

## What is where

| Path | What it is |
|---|---|
| `scripts/setup-server.sh` | Installs the vanilla server with crossplay and imports the world |
| `scripts/install-bepinex.sh` | Adds the BepInEx mod loader |
| `scripts/install-valheimone.sh` | Adds the ValheimOne live map and applies its settings |
| `scripts/install-map-proxy.sh` | Puts the map online over HTTPS with Caddy, behind a login |
| `scripts/map-login.sh` | Adds, removes and changes map logins (email and password) |
| `scripts/install-backup.sh` | Installs the nightly world backup |
| `scripts/install-drive-upload.sh` | Makes the VPS upload each backup to Google Drive |
| `scripts/harden-ssh.sh` | Turns off SSH password login, leaving key login only |
| `scripts/harden-basics.sh` | Adds fail2ban, a default-deny firewall and automatic security updates |
| `scripts/install-deploy.sh` | Sets up automatic deploys from GitHub after each merge |
| `scripts/deploy.sh` | The deploy itself, run on the VPS as `valheim-deploy` |
| `scripts/update-server.sh` | Updates the server after a Valheim patch |
| `scripts/pull-backups.sh` | Copies backups from the VPS to your Mac (run on the Mac) |
| `scripts/install-mac-backup-pull.sh` | Makes the Mac run `pull-backups.sh` every day (run on the Mac) |
| `scripts/lib.sh` | Shared paths and helpers used by the scripts |
| `files/` | Files the scripts install: backup job, systemd drop-in, Caddyfile template |
| `docs/mods-guide.md` | How to build, install and choose server-side mods |

## Rebuild from scratch

On a new x86-64 Ubuntu 24.04 VPS, as root:

1. Copy this repo and a world archive to the VPS. The archive is a backup from `/var/backups/valheim`, or the original `Lunastan.zip`.

   ```bash
   scp -r ~/Code/valheim-server root@NEW_VPS:/root/
   scp Lunastan.zip root@NEW_VPS:/root/
   ```

2. Install the server. It asks for a server password and stops if the world archive is missing.

   ```bash
   cd /root/valheim-server
   bash scripts/setup-server.sh
   ```

   To restore from a `.tar.gz` backup, skip the zip and extract the backup first:

   ```bash
   mkdir -p /home/valheim/data
   tar -xzf Lunastan-YYYYMMDD-HHMM.tar.gz -C /home/valheim/data
   ```

   Then run `setup-server.sh`. It leaves an existing world untouched.

3. Join from the Xbox and confirm the world loads.

   Then lock down SSH. Install your key from the Mac with `ssh-copy-id root@NEW_VPS` first; the script refuses to run without one.

   ```bash
   bash scripts/harden-ssh.sh
   bash scripts/harden-basics.sh
   ```

4. Add the rest, one step at a time, joining from the Xbox after each:

   ```bash
   bash scripts/install-backup.sh
   bash scripts/install-bepinex.sh
   bash scripts/install-valheimone.sh
   ```

5. Point the DNS A records for `lunastan.playermap.cloud` and `playermap.cloud` at the new VPS, wait for them to resolve, then:

   ```bash
   bash scripts/install-map-proxy.sh lunastan.playermap.cloud playermap.cloud
   ```

   The optional second hostname is redirected to the first. It needs its own A record. On the first run it asks for your email and a password for the map's admin login.

## Day to day

Run these on the VPS as root.

| Task | Command |
|---|---|
| Start, stop, restart | `systemctl start valheim`, `stop`, `restart` |
| Is it running | `systemctl is-active valheim` |
| Join code | `journalctl -u valheim --no-pager \| grep -i "join code" \| tail -n 1` |
| Follow the log | `journalctl -u valheim -f` |
| Mod log | `tail -n 50 /home/valheim/server/BepInEx/LogOutput.log` |
| Back up now | `/usr/local/bin/valheim-backup.sh` |
| Update after a game patch | `bash scripts/update-server.sh` |
| Change the server password | Edit `/etc/valheim.env`, then `systemctl restart valheim` |

Use `systemctl is-active` and not `systemctl status` when pasting output anywhere. `status` prints the server's command line, which includes the server password.

The join code can change on any restart. The server does not update itself.

## Automatic deploys

After `scripts/install-deploy.sh` is set up, every merge to `main` runs the `Deploy to VPS` GitHub Action. It connects to the VPS with a key that can only run `valheim-deploy`, which:

1. Fetches `main` from GitHub into `/root/valheim-server` and checks out the merged commit. Local edits there are stashed, not lost.
2. Applies what is safe to apply unattended, only when its files changed: the backup job, the game server's umask drop-in (from its next restart) and the map's Caddyfile (Caddy reloads; the game server keeps running).
3. Lists any other changed install script, to run by hand. It never stops the game server, installs packages or asks questions.

The Action log is public, so it shows only a short summary. Details: `journalctl -t valheim-deploy`. To run a deploy by hand on the VPS: `valheim-deploy`.

## Layout on the VPS

| What | Path |
|---|---|
| Server files | `/home/valheim/server` |
| World | `/home/valheim/data/worlds_local/Lunastan` |
| Service | `/etc/systemd/system/valheim.service` |
| BepInEx switch | `/etc/systemd/system/valheim.service.d/bepinex.conf` |
| Private files (umask 077) | `/etc/systemd/system/valheim.service.d/umask.conf` |
| Mods | `/home/valheim/server/BepInEx/plugins/` |
| Mod settings | `/home/valheim/server/BepInEx/config/` |
| Backups | `/var/backups/valheim` (14 days) |
| Caddy config | `/etc/caddy/Caddyfile` |

Ports: UDP 2456 to 2458 for the game, TCP 80 and 443 for the map. The map itself listens on `127.0.0.1:8790` only.

The firewall (`ufw`) denies all other incoming traffic except SSH. fail2ban bans an address for an hour after 5 failed SSH logins in 10 minutes. A second game server needs its own ports opened in `ufw`.

## Backups in Google Drive

After `scripts/install-drive-upload.sh` is set up, the VPS uploads each backup to `Valheim Backups` in Google Drive as soon as it is made. The Mac does not need to be on. The setup needs your own Google client ID and a one-time sign-in on the Mac; the comments at the top of the script give the steps.

- **Retention.** Drive keeps 60 days. Older copies go to Drive's trash, where they can be recovered for 30 days.
- **Access.** The sign-in is limited to `drive.file`, so the VPS can only see files that rclone created, not the rest of your Drive.
- **Limit.** Someone with root on the VPS could still delete the Drive copies, and could skip the trash. The daily pull to the Mac is the copy they cannot delete.
- **Failures.** If an upload fails, the backup stays on the VPS. Check with `journalctl -t valheim-backup --no-pager | tail -n 20`. A missed archive is not retried by itself; upload it with `rclone copy /var/backups/valheim "valheim-drive:Valheim Backups"`.

## Map logins

`https://lunastan.playermap.cloud` asks for a username and password. The username is an email address. After the login, Caddy hands the map its token, so nobody has to type or bookmark a token link.

| Login | Password | Map view |
|---|---|---|
| Admin (`add-admin`) | Its own, typed on the VPS | Admin view (access token): stats, join code, world seed |
| Friend (`add`) | Set by `map-login.sh` | Same as the share link |

Run these as root on the VPS:

```bash
bash scripts/map-login.sh add-admin you@example.com
bash scripts/map-login.sh add friend1@example.com friend2@example.com
bash scripts/map-login.sh password friend1@example.com   # asks for a new one
bash scripts/map-login.sh remove friend1@example.com
bash scripts/map-login.sh list
```

- Only bcrypt hashes are stored, in `/etc/caddy/map-logins`. The list of emails stays on the VPS, not in this repo.
- Each change renders the Caddyfile again, checks it, keeps the old one as `/etc/caddy/Caddyfile.bak` and reloads Caddy. The game server keeps running.
- People cannot change their own password; you change it for them with `password`.
- Caddy does not limit password guesses, so use a long admin password. Anyone with a login can read their token in the page source.
- `?token=` links work as before, without a login.

## ValheimOne settings

`install-valheimone.sh` changes these from the plugin's defaults. Everything else, including every gameplay module, stays off.

| Section | Key | Value | Why |
|---|---|---|---|
| `LiveMap` | `Enabled` | `true` | Turns the map on |
| `LiveMap` | `BindIp` | `127.0.0.1` | Only Caddy and SSH tunnels can reach the map |
| `LiveMap` | `PublicView` | `false` | No access without a token |
| `LiveMap` | `StatusPublic` | `false` | No status endpoint without a token |
| `LiveMap` | `EntityLayer` | `true` | Shows ships, carts and portals |
| `LiveMap` | `FogMode` | `explored` | Reveals player trails plus cartography-table data |
| `LiveMap` | `SharedFog` | `true` | Friends on the share link see only explored areas |
| `Server` | `EnforceMod` | `false` | `true` would kick Xbox players |

To reveal a character's explored map on the web map, record it at a cartography table in the game.

## Secrets

None of these are in this repo. They exist only on the VPS.

| Secret | Where |
|---|---|
| Server password | `/etc/valheim.env` |
| Map tokens (`AccessToken`, `ShareToken`, `RelayKey`) | `/home/valheim/server/BepInEx/config/valheimone.cfg` |
| Relay key and tokens, rendered | `/etc/caddy/Caddyfile` |
| Map login hashes | `/etc/caddy/map-logins` |
| Google client secret and Drive token | `/root/.config/rclone/rclone.conf` |

The scripts generate new tokens on a fresh machine, so a rebuild changes the map links. To revoke a link, change its token in `valheimone.cfg` and restart the server.

## Not captured here

- **The world.** It lives on the VPS and in the nightly backups. The backup copies the last save without stopping the server, so it is up to 30 minutes old. Run `scripts/install-mac-backup-pull.sh` on the Mac once, and the Mac copies the backups off the VPS every day.
- **DNS.** The A records for `lunastan.playermap.cloud` and the bare `playermap.cloud` are set in Hostinger's panel. The bare domain redirects to the map.
- **The domain.** `playermap.cloud` was free for its first year. Check the renewal price before it renews.
- **TowerWatch.** The mod has its own repo. It was built for Valheim 1.0.21 and needs a rebuild before it goes on this server.
