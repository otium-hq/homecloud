# Router 🛜

One OpenWrt image per model, and the part of the home server that sets the router up.

```mermaid
sequenceDiagram
    participant provider
    participant router
    participant home_server

    router ->> router: fresh or reset: Wi-Fi off, no password, says "otium-router" on its web page
    loop every 2 minutes
        home_server ->> router: what are you?
        alt not one of ours, or no answer
            home_server ->> home_server: leave it alone, never sign in
        else fresh or reset
            home_server ->> router: the home's key, a random password, Wi-Fi, 80 and 443 to me
        else already set up
            home_server ->> router: fix the address and the forwards if they're wrong
        end
        router -->> home_server: the address the provider gave it
    end
```

- The Wi-Fi name and password are written once. What the owner changes later stays, until a reset.
- A reset or a new router gets the values from `otium-home.json` again, so the Wi-Fi password on the label works.
- A home server restored from its backup has the same key and takes over by itself. A new home without a restore has another key: reset the router.
- After a reset the Wi-Fi stays off until the home server is on. Until then, use a cable.
- `/run/otium/router.json` says how the internet line is doing: `{"internet": "public"}`, `"private"` (usually another router is in front), `"shared"` (the provider gives several customers one address) or `"none"`. No file: no OTIUM router, or it doesn't answer.
- The router's own password is in `/var/lib/otium/router-password`.
- A time zone without a country, like `Etc/UTC`, leaves 6 GHz off: the rules for it differ per country.
- The internet side is plain DHCP. No login (PPPoE) and no VLAN yet.
- Off unless `otium.router.enable` is on; the image for homes turns it on.

## Put it on an ASUS ZenWiFi BT8

Not tried on a real one yet. You need a computer with a network cable.

1. Get two files: OpenWrt's own [`…asus_zenwifi-bt8-factory.bin`](https://downloads.openwrt.org/releases/25.12.7/targets/mediatek/filogic/), a small starter system, and our `…asus_zenwifi-bt8-squashfs-sysupgrade.bin`.
2. In the router's ASUS page, use the firmware update and choose the first file.
3. The Wi-Fi is off now. Plug the computer into the router and open http://192.168.1.1. The user is `root`, with no password.
4. Go to System, then Backup / Flash Firmware, and flash the second file without keeping settings.
5. Plug the home server into the router. The Wi-Fi comes on within a few minutes.

## Build

```sh
nix build .#router-bt8                       # the image
nix build -L .#checks.x86_64-linux.router    # the test, with virtual routers
```

OpenWrt rebuilds a release's packages almost daily and deletes the old ones, so:

- `openwrt/` holds the checksums of the package lists we build from. `openwrt/refresh.sh` takes today's. Run it on purpose, then build and test.
- An image can only be built again while its downloads are kept. After a build that ships, root them and keep the image with its checksum (`keep.sh`).
- A home never builds a router image. A release carries it finished.
- A new OpenWrt release: `release` in `images.nix`, and the new release's files from [nix-openwrt-imagebuilder](https://github.com/astro/nix-openwrt-imagebuilder) in `openwrt/`.
