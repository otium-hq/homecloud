# Home Cloud ☁️

![](https://img.shields.io/gitlab/pipeline-status/otium-hq/homecloud?branch=main&logo=gitlab)
![](https://img.shields.io/badge/nixos-gray?logo=nixos)

> The home cloud: the home server's NixOS image and the routers' OpenWrt images. The images are generic; each home's values are written onto the home server at flash, and first boot brings every service up, with accounts made and signed in, and no one at the keyboard. See the [system](../otium/readme.md).

## Diagrams

### Components

```plantuml
rectangle home_server #line.dashed {
    rectangle "containers (pinned images)" as containers {
        rectangle openclaw_gateway
        rectangle synapse
        rectangle jellyfin
        rectangle paperless
        rectangle wger
    }
    rectangle "systemd services (NixOS modules)" as systemd {
        rectangle caddy
        database postgres
        database redis
    }
}
caddy -- containers: http
containers -- postgres: unix socket
containers -- redis: unix socket
```

### Build and flash

```plantuml
participant gitlab
participant vm
participant order

gitlab -> gitlab: nix build: the generic image (services, agents' workspaces, brand)
gitlab -> vm: NixOS test: install, first boot, every service answers, update, roll back
gitlab -> gitlab: release: the signed home server image, one router image per model
order -> order: flash the image; write the home's values (name, owner, enrol token, DDNS password)
```

### First boot

```plantuml
participant home_server
participant lets_encrypt
participant ai_server
participant phone

home_server -> home_server: read the home's values; each service makes its own secrets
home_server -> lets_encrypt: a certificate per <service>.<domain>
home_server -> home_server: make the owner's account, and the agent's own login, in every service
opt AI server
    home_server -> ai_server: route local models to it
end
phone -> home_server: enrol over the home network (one-time token)
home_server --> phone: each app's sign-in, OpenClaw's gateway setup code, ntfy URL
phone -> home_server: OpenClaw node joins the gateway
```

### Update

```plantuml
participant platform
participant home_server
participant router

home_server -> platform: a newer release for me? (staged)
home_server -> home_server: switch to it, check every service
alt a check fails
    home_server -> home_server: roll back to the last good generation
end
home_server -> router: flash its new OpenWrt image, if the release changed it; re-apply the home's values
home_server -> platform: result (version, pass or fail)
```

## Check

CI has no Nix runner yet, so run the VM tests on a NixOS box with KVM:

```sh
nix flake check -L   # boots the real image, updates it, rolls it back
nix build .#image    # the raw disk image
```

The home server is a Framework Desktop (Ryzen AI Max 300), and no VM can stand in for its devices. On the first one, check by hand:

- Ethernet comes up on its own and gets an address (Realtek RTL8126, driver `r8169`).
- `journalctl -k | grep -i firmware` shows no failed loads.
- `/dev/dri/renderD128` exists, so Jellyfin and speech can use the GPU.

## Layout

| dir | what |
|---|---|
| `flake.nix` | the image, the server's modules (the tower imports these) and the tests |
| `server/` | one file per service, plus the disk image, first boot, phone sign-up and updates |
| `tests/` | a NixOS test per service, and one that boots the image |
| `router/` | one OpenWrt image per model, built with Image Builder, and the script that applies a home's values |
| `cfg.nix` | what both share: forwarded ports, the server's local address, the order-time value names |

## Rules

- The image holds no secrets: each home's are written at flash or made on first boot.
- Only 80 and 443 answer on the public address.
- Services sit on loopback behind Caddy as `<service>.<domain>`.
- The image is nixpkgs' raw disk image: a full NixOS install, so a home can update and roll back.
- Apps run in docker containers; Caddy, Postgres and Redis run as systemd services from NixOS's modules (system ADR §25).
- Routers run upstream OpenWrt (system ADR §27).
- The names of the flash-time secrets live in `template-secrets.env`; the other flash-time value names in `cfg.nix`.
