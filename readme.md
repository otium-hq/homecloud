# Home Cloud ☁️

![](https://img.shields.io/gitlab/pipeline-status/otium-hq/homecloud?branch=main&logo=gitlab)
![](https://img.shields.io/badge/nixos-gray?logo=nixos)

> The home cloud: the home server's NixOS image and the router's settings. One generic image; each home's values are written onto it at flash, and first boot brings every service up, with accounts made and signed in, and no one at the keyboard. See the [system](../otium/readme.md).

## Diagrams

### Components

```plantuml
rectangle home_server #line.dashed {
    rectangle caddy
    rectangle "containers (pinned images)" as containers {
        rectangle openclaw_gateway
        rectangle synapse
        rectangle jellyfin
        rectangle paperless
        rectangle wger
    }
    rectangle "systemd (NixOS modules)" as systemd {
        database postgres
        database redis
    }
}
caddy -d- containers: http
containers -d- systemd: unix sockets
```

### Build and flash

```plantuml
participant gitlab
participant vm
participant order

gitlab -> gitlab: nix build: the generic image (services, agents' workspaces, brand)
gitlab -> vm: NixOS test: install, first boot, every service answers, update, roll back
gitlab -> gitlab: release: the signed image, router settings inside
order -> order: flash the image; write the home's values (name, owner, enrol token, DDNS password)
```

### First boot

```plantuml
participant home_server
participant lets_encrypt
participant dgx_spark
participant phone

home_server -> home_server: read the home's values; each service makes its own secrets
home_server -> lets_encrypt: a certificate per <service>.<domain>
home_server -> home_server: make the owner's account, and the agent's own login, in every service
opt DGX Spark
    home_server -> dgx_spark: route local models to it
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
home_server -> router: re-apply router/ settings, if the release changed them
home_server -> platform: result (version, pass or fail)
```

## Layout

| dir | what |
|---|---|
| `server/` | the NixOS flake: services, first boot, phone sign-up, updates |
| `router/` | the GL.iNet's settings: DDNS and port forwarding |
| `cfg.nix` | what both share: forwarded ports, the server's local address, the order-time value names |

## Rules

- The image holds no secrets: each home's are written at flash or made on first boot.
- Only 80 and 443 answer on the public address.
- Services sit on loopback behind Caddy as `<service>.<domain>`.
- GL.iNet updates the router's firmware; we only apply `router/`.
- The names of the flash-time secrets live in `template-secrets.env`; the other flash-time value names in `cfg.nix`.
