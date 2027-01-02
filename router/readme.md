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
- `/run/otium/router.json` says how the internet line is doing: `{"internet": "public"}`, `"private"` (usually another router is in front), `"shared"` (the provider gives several customers one address) or `"none"`. `"not-ours"` is a router that another home has set up: it has to be reset before this one can. No file: no OTIUM router, or it doesn't answer.
- The same file says which image the router has: `{"image": 1, "newest": 2, "update": true}`. `update` is whether the server would put the newest on.
- The router's own password is in `/var/lib/otium/router-password`.
- A time zone without a country, like `Etc/UTC`, leaves 6 GHz off: the rules for it differ per country.
- The internet side is plain DHCP. No login (PPPoE) and no VLAN yet.
- Off unless `otium.router.enable` is on; the image for homes turns it on.

## Put it on an ASUS ZenWiFi BT8

Not tried on a real one yet. You need a computer with a network cable. The steps for the first file are [OpenWrt's own](https://github.com/openwrt/openwrt/pull/18243).

1. Get two files: OpenWrt's [`…asus_zenwifi-bt8-factory.bin`](https://downloads.openwrt.org/releases/25.12.7/targets/mediatek/filogic/), a small starter system, and our `…asus_zenwifi-bt8-squashfs-sysupgrade.bin`.
2. Switch the router off. Hold reset while you switch it on, until its light pulses red or [stays purple](https://forum.openwrt.org/t/220023/331). That's ASUS's rescue page, not its normal one, which [refused this file](https://forum.openwrt.org/t/220023/345).
3. Give the computer the fixed address 192.168.1.70 with netmask 255.255.255.0, and plug it into one of the 1G LAN ports. Open http://192.168.1.1 and upload the first file.
4. Wait a few minutes for the starter system, then [open http://192.168.1.1 again by hand](https://forum.openwrt.org/t/220023/149). The user is `root`, with no password. Its Wi-Fi is off.
5. Go to System, then Backup / Flash Firmware, and choose "Flash image…". Upload the second file. In the window that opens, take the tick off "Keep settings", then press Continue.
6. Set the computer's address back to automatic, and plug the home server into the router. The Wi-Fi comes on within a few minutes.

Open: on one router the upload in step 3 [hung every time](https://forum.openwrt.org/t/220023/345). Nobody there found out why, and only an unofficial build went on.

## Put it on a GL.iNet Flint 2 (GL-MT6000)

Not tried on a real one yet. No starter system needed: its own page takes OpenWrt's file, also over its own Wi-Fi ([two](https://forum.openwrt.org/t/173524/113) [reports](https://forum.openwrt.org/t/173524/289), the newest from January 2024).

1. In the router's GL.iNet page, open the firmware upgrade and choose our `…glinet_gl-mt6000-squashfs-sysupgrade.bin`. Turn "Keep settings" off.
2. Its Wi-Fi goes off. Plug the home server into one of the LAN ports. The Wi-Fi comes on within a few minutes.

If its page [refuses the file](https://forum.openwrt.org/t/173524/105), use [GL.iNet's rescue page](https://docs.gl-inet.com/router/en/4/faq/debrick/). You need a computer with a network cable.

1. Switch the router off. Plug the computer into LAN 2, 3 or 4, not LAN 1, and nothing else. Give it the fixed address 192.168.1.2 with netmask 255.255.255.0.
2. Hold reset while you switch the router on, until its light has flashed blue 6 times and stays white.
3. Open http://192.168.1.1 and upload [the same file](https://forum.openwrt.org/t/173524/109). Never the one with `factory` in its name: the router [doesn't start with it](https://forum.openwrt.org/t/173524/105). Leave the power on for 3 minutes.
4. Set the computer's address back to automatic, and go on with step 2 above.

## Put it on an OpenWrt One

Not tried on a real one yet. You need a computer with a network cable. It comes with OpenWrt.

1. Plug the computer into the 1G port and open http://192.168.1.1. If nothing answers, try the 2.5G port: [one new router](https://forum.openwrt.org/t/253438) had the two the other way round. The user is `root`, with no password.
2. Go to System, then Backup / Flash Firmware, and choose "Flash image…". Upload our `…openwrt_one-squashfs-sysupgrade.itb`. In the window that opens, take the tick off "Keep settings", then press Continue.
3. With our image the 1G port is always for the home and the 2.5G port for the internet. Plug in the home server and the internet. The Wi-Fi comes on within a few minutes.

## Updates

At 05:15 the home server puts the newest published image on the router. The router can undo that by itself.

```mermaid
sequenceDiagram
    participant internet
    participant router
    participant home_server

    home_server ->> internet: are you there? If not, not tonight
    home_server ->> router: the new image, and the old one with today's settings as luggage
    router ->> router: writes the new one and starts it
    alt Wi-Fi and internet work, and it has run for 5 minutes
        home_server ->> router: you're good, drop the luggage
    else nobody says so within 10 minutes, or it's the third start
        router ->> router: puts the old one back, with the settings from before
    end
```

- Expect a few minutes without Wi-Fi and internet, and about 15 when an image is bad.
- The way back needs nobody: not the home server, not the internet. The new image only has to start far enough to run a script.
- What it can't undo: a power cut while the flash is written, or an image that doesn't start at all. Then it's up to the model's boot loader. Models that can't rescue themselves stay out of the published images.
- Each image gets two tries. After that the router waits for the next image. A try only counts once the router is told to write.
- How it went is in `/var/lib/otium/router-update.json`: `{"tries": {"2": 1}, "last": {"from": 1, "to": 2, "ended": "went back"}}`. The other endings are at the top of `update.sh`.
- It needs room in the router's flash for the old image twice, plus 4 MB. Too little, and nothing is installed.
- The router's settings from right before are in `/var/lib/otium/router-settings.tgz`. If a new image ever starts without them, the server sets the router up like a fresh one, and only what the owner changed on it is gone. That goes back by hand: copy the file to the router, `sysupgrade -r` with it, restart.
- The server needs a copy of the image that's on the router now. Without one there's no way back, so it doesn't start. So every release carries each image a home may still have.
- `number` in `images.nix` goes up by one with every published image. `otium.router.images` lists them: `{"model": {"1": "/path", "2": "/path"}}`. None is published yet.
- What happened: `journalctl -u update-router`.

## Build

```sh
nix build .#router-bt8                       # an image; also router-flint2 and router-openwrt-one
nix build -L .#checks.x86_64-linux.router    # the test, with virtual routers
nix build -L .#checks.x86_64-linux.router-update    # good and bad updates, about 20 minutes
```

OpenWrt rebuilds a release's packages almost daily and deletes the old ones, so:

- `openwrt/` holds the checksums of the package lists we build from. `openwrt/refresh.sh` takes today's. Run it on purpose, then build and test.
- An image can only be built again while its downloads are kept. After a build that ships, root them and keep the image with its checksum (`keep.sh`).
- A home never builds a router image. A release carries it finished.
- A new OpenWrt release: `release` in `images.nix`, and the new release's files from [nix-openwrt-imagebuilder](https://github.com/astro/nix-openwrt-imagebuilder) in `openwrt/`.
