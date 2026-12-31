# Home Cloud ☁️

![](https://img.shields.io/gitlab/pipeline-status/otium-hq/homecloud?branch=main&logo=gitlab)
![](https://img.shields.io/badge/nixos-gray?logo=nixos)

> The home cloud: the home server's NixOS image and the routers' OpenWrt images. The images are generic; each home's values are written onto the home server at flash, and first boot brings every service up, with accounts made and signed in, and no one at the keyboard. See the [system](../otium/readme.md).

## Diagrams

### Components

```mermaid
flowchart TD
    subgraph home_server
        subgraph containers ["containers (pinned images)"]
            openclaw_gateway
            model_router
            ntfy
            synapse
            immich
            radicale
            paperless
            vaultwarden
            wger
        end

        subgraph systemd ["systemd services (NixOS modules)"]
            caddy
            postgres
            redis
        end
    end

    caddy -- http --> containers
    openclaw_gateway -- matrix --> synapse
    openclaw_gateway -- every word to a model --> model_router
    containers -- unix socket --> postgres
    containers -- unix socket --> redis
```

Immich keeps the photos and videos, at `immich.<domain>` and in its own app, with the home's one password. It runs without machine learning, so it can't search by what's in a picture or find faces yet.

Vaultwarden keeps the owner's passwords for websites, at `vault.<domain>` and in Bitwarden's apps, opened by the home's one password. That password also encrypts the logins, so a new one means wrapping the vault's key again:

```mermaid
sequenceDiagram
    participant home_server
    participant vaultwarden
    participant devices

    home_server ->> vaultwarden: shut the door, keep the account as it is beside the new one
    home_server ->> vaultwarden: open a login with the old password, then change it
    home_server ->> vaultwarden: sign in again with the new one and open a login
    alt it opens
        home_server ->> vaultwarden: open the door
        devices ->> vaultwarden: ask the owner for the new password, once
    else
        home_server ->> vaultwarden: put the old account back, the door stays shut, try again
        home_server -->> devices: after an hour, one message to the owner
    end
```

- While the door is shut, whoever is signed in still has their logins, and a lost phone gets nothing.
- Only the home changes that password. From outside, a new password, new keys, a second step and deleting the account are closed, because the home couldn't open the vault after them.

### Build and flash

```mermaid
sequenceDiagram
    participant gitlab
    participant vm
    participant order

    gitlab ->> gitlab: nix build: the generic image (services, agents' workspaces, brand)
    gitlab ->> vm: NixOS test: install, first boot, every service answers, update, roll back
    gitlab ->> gitlab: release: the signed home server image, one router image per model
    order ->> order: flash the image, write otium-home.json onto its boot partition (ESP), otium-check-home
```

### First boot

```mermaid
sequenceDiagram
    participant home_server
    participant lets_encrypt
    participant ai_server
    participant phone

    home_server ->> home_server: check otium-home.json, move it off the boot partition to a root-only file
    alt missing or bad
        home_server ->> home_server: say what's wrong on a plugged-in monitor, services that need it stay off
    end
    home_server ->> home_server: each service makes its own secrets
    home_server ->> lets_encrypt: a certificate per SERVICE.DOMAIN
    home_server ->> home_server: make the owner's account, and the agent's own login, in every service
    opt AI server
        home_server ->> ai_server: route local models to it
    end
    phone ->> home_server: enrol (one-time token, and a key the phone keeps)
    home_server -->> phone: each app's sign-in, OpenClaw's gateway setup code, ntfy URL
    phone ->> home_server: done, so those sign-ins can't be fetched again
    phone ->> home_server: OpenClaw node joins the gateway
    opt a service is added later
        phone ->> home_server: enrol again (same key)
        home_server -->> phone: only the new service's sign-in
    end
```

### Agents

They exist once the home has a model (`otium.model`). Changing it is one line and a switch.

```mermaid
sequenceDiagram
    participant owner
    participant synapse
    participant openclaw
    participant model_router
    participant model

    home_server ->> synapse: accounts for Mercury, Fiscus, Minerva, Atlas and Vulcan, each with a chat with the owner
    owner ->> synapse: signs in to chat for the first time
    home_server ->> synapse: Mercury speaks first, once per home
    owner ->> synapse: a message
    synapse ->> openclaw: to that agent, nobody but the owner gets an answer
    openclaw ->> model_router: the chat
    alt the model runs in the home (inHome)
        model_router ->> model: as it is
    else online
        model_router ->> model: surnames and numbers swapped, and put back in the answer
    end
```

A web search goes through the home's own SearXNG to Google, Bing and Yahoo with the real words, names included, as if the owner had typed it, from the home's address and with no account.

### Encryption keys

`otium-chat` (`chat/`) is how the home writes and reads in encrypted chats. It keeps each account's identity and key backup locked with that account's password, `/var/lib/otium/matrix/LOGIN`, so a new phone opens old messages with the password alone. It never replaces keys that somebody locked themselves. If an account's keys have no recovery key at all, they're only in one app, which made them on its own or reset them, and the home starts them over with its password. That app then asks for it once. Exit codes: 0 done, 1 try again, 2 wrong use, 4 the keys are locked with something the home doesn't have (the owner set a recovery key of their own).

The home itself writes to the owner as `@otium`, "Your home": an account like an agent's, in a chat where only it can write. If the owner leaves that chat, the next message brings them back.

A home device's own keys live in `/var/lib/otium-chat/LOGIN`, its id in `device-id` there. A restore or an undone update throws that folder away; the next run signs in as a new device, takes the keys from the backup, and the old one goes. `otium-chat identity LOGIN --keys …` also takes in every key that came for the device while it wasn't running and puts it in the backup. That's what the owner's home device is for: between a lost phone and the next one, the agents still write to it, and the next phone reads those messages from the backup. It writes nothing itself, and Synapse keeps a device's waiting keys until it syncs or goes, so a new password has to keep it by that id, never by name, which any device can take. An undone update or a restore throws the device away, so before every copy `otium-copy` runs `identity` for the owner's device, if there is one, and the keys waiting for it are in the copy's backup too. It never makes a new one there: that one would be unsigned for a moment, and Element X would hold back the owner's messages. When the owner's keys are locked with something the home doesn't have (exit 4), the home's script calls `otium-chat forget LOGIN --keys …`, and the device goes, along with its files: the home can't sign it any more, and Element X holds back the owner's messages while they have a device that isn't signed. That also happens when the owner only made a new recovery key in Element and kept their identity: whoever sets their own key locks the home out, and what the agents write while that owner has no phone can't be read on the next one. Never for an agent: after `--start-over` its K carries what it knew into the new backup.

The home runs it for the owner at every start, in every copy, and when a phone signs up and when it's done (`server/owner-keys.nix`), so the next phone finds everything in the backup. After a restore or an undone update it runs before the front door opens, because of that unsigned moment.

After an unclean stop OpenClaw refuses its agents' crypto state, since it may have lost keys it hadn't saved. Before the gateway starts, `otium-chat new-device LOGIN --keys /var/lib/otium-chat/LOGIN --state DIR` gives each agent a new device for OpenClaw: its token goes in `openclaw-device.json`, every other device but the home's own goes, and so does OpenClaw's state for the account. Exit 4 means the home's recovery key no longer opens the account's keys. Messages written while an agent was off never reach it: a new device has no saved sync, so OpenClaw drops whatever is older than its own start. Once the gateway answers, `otium-chat missed LOGIN --keys … --started MS --ready MS --taken FILE --begun FILE` replies once in each chat of two to the first message since the agent went off that it hadn't answered before the gateway started and that OpenClaw didn't take: "I was off and missed this. Please send it again.", or "…missed this and what came right after it…" when more are left. It also asks for what the agent was answering, however long ago that came in, up to a day back: before each start the plugin's notes move to `/var/lib/otium-chat/begun` (`--begun`). What OpenClaw took, our `taken-plugin` notes in `--taken`, also what it takes up again from before the cut and up to seconds after it answers, so `missed` waits until 30 seconds after `--ready`, or until nothing is left. Its read receipts can't say it: Synapse keeps the first one on a message, and OpenClaw may have sent that before the cut.

For a week after that, a phone that was offline may still write with the agent's old device list, so only the home's own device gets the key. `otium-chat unread LOGIN --keys …` runs on a timer: its sync puts those keys in the backup, where OpenClaw finds them when it tries again, and in each chat of two it answers once to any message it can't read either: "I couldn't read this message. Please send it again." `missed` starts that week, in `unread-since`.

There's no front door kept shut until the agents have new devices. Element X sends its queue as soon as the server answers again, often before it has heard of the new device, and the door made those messages arrive live, where the new device couldn't read 41 of 64 of them in a test with Element X's sync; without the door they arrive before the start, and `missed` asks for them. `otium-chat-phone` (`--features phone`) is that test phone: it syncs and sends the way Element X does, for the tests only, and `!shut` and `!open MS` take it offline and back with its sync held, so it writes with the device lists from before.

```mermaid
flowchart TD
    start[the gateway is about to start] --> clean{note of a clean stop?}
    clean -- yes --> keep[each agent keeps its device]
    clean -- "no: power cut, crash, restore, first start" --> new[a new device for each agent, signed by OpenClaw's own setup]
    new -- failed twice --> out[this agent stays out until the next start, and Your home says so]
    keep --> gateway[the gateway starts]
    new --> gateway
    out --> gateway
    gateway -- it can hear the owner again --> missed[each agent that was cut off asks again for what it was answering and what it missed, unless OpenClaw goes on with it]
```

After a clean stop OpenClaw goes on by itself with everything: the answer it was writing, what waits behind it, and the work of helpers. It does so only for the owner, and only because the Matrix plugin is in its own folder (`server/agents.nix`). After a power cut it goes on with the helpers' work alone: as of 2026.12.25 it saves who asked for a chat answer only while it stops, and without that refuses to go on ("The original requester's sign-in was not saved"), though its docs ("Restart recovery") promise otherwise. Check that with each new version, because once it's fixed, `missed` has less to ask for. The plugin also notes when OpenClaw goes on, and then `missed` asks only for what came in while it was off.

OpenClaw's databases can be seconds behind on disk. Cut off in that time, it would take a message for new that it had begun, and run all of it again, its tools too. So before every tool call and every answer the plugin flushes them: which messages are begun, and before a tool also the agent's history. After the cut the agent knows what it did, and the home asks.

Only a gateway that ended by itself and said "completed cleanly" in that run leaves the note, `/var/lib/otium-chat/agents-stopped`. Its exit code can't say it: 143 comes with everything saved and without. Every start takes the note away first (`server/agent-keys.sh`, `server/agents-back.sh`).

### Mercury's browser

Mercury has a browser of its own, in OpenClaw's container. When a website wants a person, the owner opens `https://openclaw.DOMAIN/take-control` and takes over from their phone.

```mermaid
sequenceDiagram
    participant owner
    participant caddy
    participant page as page (owner-pages)
    participant door as door (root)
    participant openclaw

    owner ->> caddy: /take-control
    caddy ->> page: no cookie yet? The home's password, once per phone
    page ->> door: a socket that takes no input
    door ->> openclaw: which tab did Mercury use last, and a token for one sign-in
    door -->> page: both
    page -->> owner: on to OpenClaw's own browser view, signed in with the token
```

Signing out a lost phone ends its sign-in here too, and any token nobody used. The websites Mercury is signed in to are in the backup, the browser's cache isn't.

Bitwarden's extension in this browser fills in the logins from the owner's vault, and a login that Mercury saves is on the owner's devices too. The home signs it in by itself, at first and again after every new password, and keeps the browser running: a page that has to start it would load before the logins are there.

### The owner's mail

At `https://openclaw.DOMAIN/mail`, behind the same password, the owner connects a mailbox: the address, then its password. Mercury then reads mail and leaves drafts; it can't send, delete or move anything.

- The home finds the mail server itself. For that it asks its DNS, the address's own domain and Mozilla's list (`autoconfig.thunderbird.net`), always with the domain and never with the name before the @.
- Google and iCloud want a password made for one app, so the page shows their steps. Microsoft doesn't take passwords any more, and the page says so before one is typed.
- The mailbox's password is in the backup. After a lost phone the owner has to change it with their provider: the phone's own mail app knows it too, and the home can't sign that out.

### New phone

```mermaid
sequenceDiagram
    participant owner
    participant new_phone
    participant home_server

    owner ->> home_server: press the power button
    new_phone ->> home_server: on the home's Wi-Fi, read the code (10 minutes)
    new_phone ->> owner: "this signs out your current phone", yes?
    new_phone ->> home_server: enrol (the code, and a new key)
    home_server ->> home_server: refuse the old phone, a new password for every service
    loop until every service has one
        home_server -->> new_phone: not yet (503), and which service is holding it up
    end
    home_server -->> new_phone: each app's sign-in
```

A lost phone can be signed out before there's a new one: the button on the same page, or `otium-phone sign-out` over SSH. `otium-phone new-code` prints a code without the page, for the tower. A new phone waits until every app has signed the old one out. One that runs but never answers keeps it waiting. An OpenClaw that's off doesn't, unless its database is broken: then it can't start, and the new phone waits until that's fixed.

The home speaks the language of its newest phone, Spanish or English: the phone sends it as `Accept-Language` when it enrols, and the server's own chat messages and sign-up's answers use it. Before the first phone it's English. The pages beside the power button follow the browser that opens them. A phone goes by the status code alone, never by the words.

### Backup and restore

```mermaid
sequenceDiagram
    participant owner
    participant home_server
    participant storage

    owner ->> home_server: open openclaw.DOMAIN/backup, sign in with the home's password: Backblaze's master key, or a USB drive
    home_server ->> storage: at Backblaze: make a bucket, and a key that can't delete for good. Then forget the master key
    home_server ->> storage: write a file, read it back, only then switch to it
    home_server -->> owner: the recovery sheet, and a chat message: backups go here now
    loop every hour, and when the drive is plugged in
        home_server ->> home_server: otium-copy: databases, calendars and agents, while every app runs
        home_server ->> storage: restic sends what changed, encrypted, keeps 24 hours, 30 days, 52 weeks
        home_server ->> storage: then the photos, into the folder photos there. With many new ones this goes on for days, beside the hourly backups
    end
    home_server ->> owner: one chat message if it stops (3 days, 30 for a drive), one when it works again

    Note over owner,storage: the drive dies
    owner ->> home_server: a new server with no home yet: press the power button, open otium.local:8788/backup, type the sheet
    storage ->> home_server: everything but the photos, otium-home.json included
    home_server ->> home_server: put it in place, start every app, each upgrades its own data
    storage ->> home_server: the photos, while the home is in use. Immich opens when they're all in
```

The recovery sheet is the env file restic runs on: where the backup is, its keys and its password. Without the sheet nobody can open the backup, us included; with it, anyone can, even with plain restic.

- The same hourly check sends one chat message when less than 20 GB is free on the server's drive, also in a home without a backup. It warns again only after 30 GB was free.
- Not in a backup: notifications of the last hours, Paperless's queue and search index (it makes the index again), and what websites cache in Mercury's browser. Its logins are in it.
- The photos have a backup of their own, in the same place and opened by the same sheet: restic can't delete old copies while something uploads, so in one backup the rest of the home would wait for them. Each of their copies has Immich's files, its database and its password from the same moment (`server/photo-backup.sh`). On a USB drive the two go one after the other.
- The owner hears to keep the originals when an upload takes over an hour, and when all photos are in. After 3 days in which it gets no further (30 for a drive), they hear why.
- After a restore, Immich's app would skip photos it remembers sending, also those the backup didn't have. So Immich has every phone start over with its list. A phone signed out since the photos' last copy stays out: Immich takes the home's newer password before it opens. A phone that signed in since then has to sign in again (`server/restore-photos.sh`).
- Until its photos are back, a home doesn't update itself, and one that comes back from a drive makes no new backup. The owner hears to leave the drive plugged in, and why, when nothing more has arrived for a day. From then on, `home_backup` can open Immich without them. Their backup stays untouched, so new photos need a new place.
- A restore marks the backup as the new server's. The old one, switched on again, stops backing up; it should still stay off, because both would answer to the home's address.
- A restore onto an older release is refused. Onto a newer one, each app upgrades its data at its first start. That has a limit: Paperless 3 only takes data from 2.20.15 or later. Before a release raises such a limit, homes that skipped updates need a way through the version in between.
- When part of a backup is damaged, a restore goes on without the files it can't read, and one chat message names them. The passwords, databases and sign-up's data must be whole; without them it stops, and the page says why and takes another sheet. The home then calls its backup damaged until the owner chooses a new place.
- At Backblaze, someone who has taken over the server can't destroy the backup: what its key deletes or overwrites stays there for 30 days, and the key can't change that (`server/backup-backblaze.sh`). Not tried against the real service yet, only against a stand-in that grants the same rights (`tests/backblaze.mjs`).
- It has to be noticed within those 30 days. A drive that stays plugged in has no such protection, and at another storage service it's up to the owner.
- Whoever has the key can also fill the bucket. Only a spending cap in the owner's Backblaze account limits that bill.

When the backup itself was deleted or overwritten, get it as it was before that. On any computer with rclone and a drive, with the recovery sheet's four lines in the file `sheet`:

```sh
when=2026-12-24T09:00:00Z drive=/media/drive # the last moment it was still good, in UTC
set -a; . ./sheet
place=${RESTIC_REPOSITORY#s3:https://} region=${RESTIC_REPOSITORY#*//s3.}
RCLONE_S3_PROVIDER=Other RCLONE_S3_ENV_AUTH=true RCLONE_S3_VERSION_AT=$when
RCLONE_S3_ENDPOINT=${place%%/*} RCLONE_S3_REGION=${region%%.*}
rclone copy ":s3:${place#*/}" "$drive/otium-backup"
```

That drive is a backup like any other: on a new server, type the sheet with `RESTIC_REPOSITORY=/run/otium-drive/otium-backup`. Give the home a new storage afterwards, because whoever deleted it has the old key.

Vulcan, the engineer agent, has one tool for this, `home_backup`: say how the backup is doing, start one (once an hour), propose another storage service than Backblaze, or open Immich without photos that can't come back. A proposal lasts a day and changes nothing until the owner types the key on the page. The tool's answers bring the link to it. No agent ever gets a key or the sheet, not even with a shell in OpenClaw's container (`server/agent-door.sh`).

### Update

Built, but off: `server/update.nix` joins the image once the real keys and ota.otium.run exist. The router's own update is in [`router/readme.md`](router/readme.md), and off as long as no image is published.

```mermaid
sequenceDiagram
    participant platform
    participant home_server
    participant owner

    loop every 6 hours
        home_server ->> platform: release.json: is there a release for me?
        platform -->> home_server: the release, all of it, checked against our signatures
    end

    Note over platform,owner: between 3 and 5 at night
    home_server ->> platform: still the same release? we may have stopped it
    home_server ->> home_server: which apps work now?
    home_server ->> home_server: close the front door (Caddy), stop the agents, copy the data
    home_server ->> home_server: restart into the new release
    alt everything works that worked before
        home_server ->> home_server: open the front door
    else one of them doesn't work in 20 minutes, or the release doesn't start in two tries, of 35 minutes at most
        home_server ->> home_server: restart into the old release, put the data back, open the front door
        home_server ->> owner: one chat message: it didn't work, everything is as it was
    end
    opt an app is still broken, as it was before
        home_server ->> owner: one chat message: which one
    end
    home_server ->> platform: the release, and "ok" or what didn't work
```

`release.json` is signed with `ssh-keygen`, the software with Nix's own key. Homes trust two keys for each: ours, and a spare that its owner makes with `release/spare-key.sh` and keeps offline.

```json
{"release": 43, "system": "/nix/store/...", "percent": 10, "stops": [{"release": 20, "system": "/nix/store/..."}], "expires": "2027-01-20"}
```

- `percent` of the homes get the release; 0 stops it. Each home draws a number once, so raising it only adds homes.
- `stops` are releases that nobody may skip, because an app needs them first. A home takes the lowest one above its own release, one a night, whatever the percentage. When a stop turns out to be broken, a fixed one with a higher number takes its place.
- No file, an expired one or a wrong signature means no update that day. An older release is never taken, nor one that failed here.
- Every home needs its front door, database, network, sign-up and updater after an update. An app only has to work if it worked before, checked the same way. Otherwise one broken app would keep a home from the release that repairs it.
- OpenClaw has to run to give a copy of its data. If it can't, the updater stops it and copies its folder. The hourly backup never does that.
- Signing out a lost phone never blocks an update, and an update never lets that phone back in. The copy waits for the attempt that's running, 5 minutes at most, and none starts until the restart. After it, also after going back, the first attempt comes before the front door opens. The owner hears which apps the phone may still get into.
- There's no update while another app gives no copy of its data, or less than 20 GB is free. After seven such nights the owner gets one chat message with the reason.
- After an update that worked, the home keeps that release and the one before, and deletes older ones.

The owner can have an update by day too, the home's or the router's: Vulcan has the tool `home_update` for that (`server/agent-door.sh`).

- Looking only reads what the last nights left behind. It never starts anything, because an image for the router gets two tries, ever.
- A start is the same as at night, with the same way back. It begins 2 minutes after the answer, so Vulcan can still say what will be away. One at a time, and none from 2:30 to 6 at night, when they start by themselves.
- Whoever asked hears in the chat how it went, whatever the end. After a normal night the owner hears of the router only when an image didn't work or its settings are gone, once for each image (`server/router-tell.sh`).
- A server that isn't updated this way, like the tower, says how it gets its updates.
- To replace a signing key: publish a release that trusts the old and the new one, wait until every home has it, and only then sign with the new one. A home undoes a release that can't read the `release.json` it came with.
- A report never says which home it's from, and none is sent until `otium.update.reports` is on.

`tests/update.nix` runs all of it on real restarts and cuts the power while the data is copied, right after the restart, and while the data is put back. `tests/update-hang.nix` does it with a release that hangs and with data that takes long to put back, `tests/update-broken.nix` with a broken app, `tests/update-lost-phone.nix` with a phone that is being signed out.

## Check

On every push, CI runs the quick checks: every script and unit of a home is built, and all that needs no virtual machine is tested. Only a green `main` goes to GitHub. The tests in virtual machines stay by hand, except `chat-power-cut`, which runs every day. Before every push, run `home` (the image a home gets, booted with no internet) and any test your change touches, on a NixOS box with KVM:

```sh
nix build -L .#quick-checks                # what CI runs, in about a minute and without KVM. Run it first
nix build -L .#checks.x86_64-linux.home    # one test
nix flake check -L                         # every test in tests/
nix build .#image                          # the raw disk image
nix run .#check-home -- otium-home.json    # is a home's values file good? exit 1 names each bad field
```

The home server is a Framework Desktop (Ryzen AI Max 300), and no VM can stand in for its devices. On the first one, check by hand:

- Ethernet comes up on its own and gets an address (Realtek RTL8126, driver `r8169`).
- `journalctl -k | grep -i firmware` shows no failed loads.
- `/dev/dri/renderD128` exists, so Jellyfin and speech can use the GPU.
- A short press of the power button opens http://otium.local:8788 and the server stays on; holding it still cuts the power. With a router of ours, the page also says what's wrong with the internet line: none, another router in front, or an address shared with other customers.

## Layout

| dir | what |
|---|---|
| `flake.nix` | the image, the server's modules (the tower imports these) and the tests |
| `server/` | one file per service, plus the disk image, first boot, phone sign-up and updates |
| `server/home-plugin/` | the OpenClaw plugin with Vulcan's tools for the backup and the updates |
| `server/start-page/` | the page at `https://<domain>`, in English and Spanish, with its fonts and icons |
| `chat/` | `otium-chat`, the home's own Matrix client for encryption keys (Rust), with its tests against Synapse in Docker |
| `signup/` | the code (Python, FastAPI) of phone sign-up and the owner's pages, and its unit tests |
| `tests/` | a NixOS test per service, and one that boots the image |
| `release/` | what we and the owner need to sign releases |
| `router/` | one OpenWrt image per model, built with Image Builder, and the script that applies a home's values |
| `cfg.nix` | each app's pinned image and loopback port |

## Rules

- The image holds no secrets: each home's are written at flash or made on first boot.
- Only 80 and 443 answer on the public address. The new-phone code page (8788) answers only on the home's own network, for 10 minutes after a press of the power button; no router may forward it.
- The owner's encryption keys are there before their first phone signs in: sign-up hands out nothing until then. Made later, they lock a phone that's already signed in out of Element X until its owner types the home's password.
- The home never replaces encryption keys that a person has locked themselves, not even if it can't open them.
- The owner's chats with the home and its agents are encrypted for good, and only in a release that stays (`server/encrypted-chats.nix`).
- An agent asks root for things only through `server/agent-door.sh`: a short list of words, never a command, and no answer holds a key.
- An app that a phone signs in to joins `server/sign-out.nix`, or a lost phone keeps it.
- An app with a page for people joins `server/start-page/`: one line in `index.html`, one in `es.html`, and its icon from the brand repo.
- An app that keeps data joins `server/copy.sh` or `copy.nix`, and `put-back.sh`, or a dead drive or a bad update loses it.
- Services sit on loopback behind Caddy as `<service>.<domain>`.
- The image is nixpkgs' raw disk image: a full NixOS install, so a home can update and roll back.
- Apps run in docker containers; Caddy, Postgres and Redis run as systemd services from NixOS's modules (system ADR §25).
- Routers run upstream OpenWrt (system ADR §27).
- A new app's system user must never become a login in the other services: an owner may already have that name there.
- A home's values are the fields of `otium-home.json`; `server/check-home.sh` is their one list. `owner_login` is the owner's name in every app and never changes; `server/check-home.nix` lists the names it can't be. A service that reads them requires `home-values.service`.
