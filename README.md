# StreamStash LXC

Proxmox VE helper script that creates a Debian LXC container, installs Docker, and runs
[StreamStash](https://github.com/Mirvion/angular-monorepo/tree/main/apps/streamstash) from
the public `ghcr.io/mirvion/streamstash:latest` image.

StreamStash has no authentication and is intended for local/LAN use only. Do not expose
port `18322` to the internet.

## Install

Run as root on the Proxmox VE host:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/Mirvion/streamstash-lxc/refs/heads/main/streamstash.sh)"
```

The script picks the next free container ID, creates an unprivileged Debian container with
`nesting=1,keyctl=1` (required for Docker), installs Docker Engine and Compose, and starts
StreamStash on port `18322`. When it finishes it prints the URL to open.

Default resources: 2 cores, 2048 MB RAM, 512 MB swap, 32 GB disk, DHCP on `vmbr0`, host
port `18322`.

## Options

Set any of these before the command:

```bash
CTID=105 RAM=4096 DISK_SIZE=100 PORT=18323 bash -c "$(curl -fsSL https://raw.githubusercontent.com/Mirvion/streamstash-lxc/refs/heads/main/streamstash.sh)"
```

| Variable | Default | Description |
| --- | --- | --- |
| `CTID` | next free ID | Container ID |
| `CT_HOSTNAME` | `streamstash` | Container hostname |
| `CORES` | `2` | CPU cores |
| `RAM` | `2048` | Memory in MB |
| `SWAP` | `512` | Swap in MB |
| `DISK_SIZE` | `32` | Root disk size in GB |
| `PORT` | `18322` | Host port exposed for the web UI |
| `BRIDGE` | `vmbr0` | Network bridge |
| `STORAGE` | first active `rootdir` storage | Storage for the container disk |
| `TEMPLATE_STORAGE` | first active `vztmpl` storage | Storage for the Debian template |
| `TEMPLATE` | newest Debian 12/13 standard template | Template file name |

## Update

From the Proxmox host:

```bash
pct exec <ctid> -- update
```

Or open the container console in the Proxmox web UI (it auto-logs in as root) and run:

```bash
update
```

The command pulls the latest `ghcr.io/mirvion/streamstash:latest` image and recreates the
container. `streamstash-update` is installed as an alias. The container is configured in
`/opt/streamstash/docker-compose.yml`.

## Data and configuration

- App data lives in the `streamstash-data` Docker volume mounted at `/data` (SQLite database
  and the default `videos` folder). It survives updates.
- Twitch sign-in and license activation are done in the web UI at `http://<ct-ip>:18322`.
- To record to a host folder, add a Proxmox mount point (for example
  `pct set <ctid> -mp0 /mnt/recordings,mp=/mnt/recordings`), bind-mount it in
  `/opt/streamstash/docker-compose.yml`, run `update`, then set the path in
  Settings > Videos.
- The selected `PORT` is written to `/opt/streamstash/docker-compose.yml`; to change it
  later, edit the host side of the `ports` mapping there and run `update`.

## Console access

The installer configures root auto-login on the container's `tty1`, so the Proxmox web UI
Console opens directly to a root shell (no password prompt). Anyone with access to the
Proxmox console already controls the container; the app itself still has no authentication
and must stay LAN-only.

## Uninstall

```bash
pct stop <ctid>
pct destroy <ctid>
```

This removes the container and its data volume.
