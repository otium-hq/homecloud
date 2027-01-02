//! After an unclean stop OpenClaw's crypto state can't be trusted, and upstream refuses it. Each agent gets a new
//! device for OpenClaw instead, before the gateway starts.
use std::collections::HashSet;
use std::ops::Range;
use std::path::Path;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use matrix_sdk::{Room, RoomMemberships};
use matrix_sdk::ruma::events::relation::Reply;
use matrix_sdk::ruma::events::room::message::{Relation, RoomMessageEventContent};
use matrix_sdk::ruma::OwnedEventId;
use serde_json::{Value, json};

use crate::admin::Admin;
use crate::device::{NAME, ONCE};
use crate::{Args, Result, account, keys, talk, unread};

/// What agents.nix names OpenClaw's device
const OPENCLAW: &str = "Home server";
const DEVICE: &str = "openclaw-device.json";
/// When OpenClaw's old device was last seen, in ms; `missed` asks again for what came in after it
pub const OFF_SINCE: &str = "off-since";
/// How old Synapse's last_seen can be (LAST_SEEN_GRANULARITY in its client_ips.py)
const SEEN_WITHIN_MS: u64 = 120_000;
/// How long after --ready OpenClaw may still start on what it took: seen at 3 to 8 s on the tower. It counts from
/// --ready, so a missed that starts later watches less, and never more than 30 s of main's DEADLINE
const WATCH_MS: u64 = 30_000;
/// Nobody waits any longer for an answer that was cut off
const DAY_MS: u64 = 24 * 3600 * 1000;
/// How often --taken is read again while missed watches
const LOOK: Duration = Duration::from_millis(250);
const ENGLISH: &str = "I was off and missed this. Please send it again.";
const SPANISH: &str = "Estaba sin conexión y me perdí esto. Por favor, envíalo de nuevo.";
const ENGLISH_MORE: &str = "I was off and missed this and what came right after it. Please send it again.";
const SPANISH_MORE: &str = "Estaba sin conexión y me perdí esto y lo que vino justo después. Por favor, envíalo de nuevo.";

/// A new device for OpenClaw in K/openclaw-device.json; every other device but K, and OpenClaw's state for the
/// account, go. Locked when K/../LOGIN.recovery can't give OpenClaw the account's keys.
pub async fn new_device(args: &Args) -> Result<()> {
    let (Some(keys), Some(state)) = (&args.keys, &args.state) else { return Err("needs --keys and --state".into()) };
    let folder = state_folder(state, &args.login)?;
    let clock = Instant::now();
    keys::recovery(args).await?;
    let checked = clock.elapsed();
    let (admin, user) = (Admin::new(args)?, account::user(args)?);
    let devices = admin.devices(&user).await?;
    std::fs::create_dir_all(keys)?;
    let off = keys.join(OFF_SINCE);
    // Reason: once, and kept until `missed` is through, so a second cut doesn't take the new device's time
    if !off.exists() {
        let openclaw = devices.iter().filter(|d| d.name != NAME && d.name != ONCE);
        if let Some(seen) = openclaw.filter_map(|d| d.last_seen).max() {
            account::write_safely(&off, &format!("{seen}\n"))?;
        }
    }
    let (token, id) = admin.login(&user, &account::password(args)?, OPENCLAW).await?;
    account::write_safely(&keys.join(DEVICE), &json!({ "accessToken": token, "deviceId": id }).to_string())?;
    let signed_in = clock.elapsed();
    // Reason: the list is from before the login, so it has every device but K's and the new one
    for old in devices.iter().filter(|d| d.name != NAME) {
        admin.remove_device(&user, &old.id).await?;
    }
    // Reason: only once the new device is on disk; a run cut off before starts over from the old state
    match std::fs::remove_dir_all(&folder) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => return Err(e.into()),
        _ => {}
    }
    eprintln!("new-device {}: keys {:.1}s, sign-in {:.1}s, old devices and state {:.1}s", args.login,
        checked.as_secs_f64(), (signed_in - checked).as_secs_f64(), (clock.elapsed() - signed_in).as_secs_f64());
    Ok(())
}

/// Once the gateway is up after an unclean stop: per chat of two, the messages from someone else with nothing from the
/// agent after them that OpenClaw was answering (--begun) or dropped, and doesn't go on with by WATCH_MS after --ready
/// (--taken). A reply to the first of them. It drops what came since K/off-since (less Synapse's two minutes) and before
/// --ready. Then off-since goes. After a clean stop there's none, and OpenClaw goes on with everything.
pub async fn missed(args: &Args) -> Result<()> {
    let (Some(keys), Some(started), Some(ready)) = (&args.keys, args.started, args.ready) else {
        return Err("needs --keys, --started and --ready".into());
    };
    let (Some(file), Some(before)) = (&args.taken, &args.begun) else { return Err("needs --taken and --begun".into()) };
    let off = keys.join(OFF_SINCE);
    let Ok(since) = std::fs::read_to_string(&off) else { return Ok(()) };
    let dropped = since.trim().parse::<u64>()?.saturating_sub(SEEN_WITHIN_MS)..ready;
    let begun = notes(before, &args.login)?;
    let device = keys::ready(args).await?;
    let synced = talk::catch_up(&device).await?;
    let me = device.client.user_id().ok_or("not signed in")?.to_owned();
    // Reason: in a chat of more than two an agent only answers when it's mentioned, and "someone else" could be
    // another agent or the home's own notices
    let mut open = Vec::new();
    for room in device.client.joined_rooms() {
        if room.members(RoomMemberships::JOIN).await?.len() != 2 {
            continue;
        }
        let left = unanswered(&room, &synced, me.as_str(), started, &dropped, &begun).await?;
        open.push((room, left));
    }
    // Reason: OpenClaw takes what came after its own start, and takes up again what it kept from before the cut, both
    // up to seconds after --ready. Its read receipts can't say so: Synapse drops a second one on the same message
    loop {
        let now = notes(file, &args.login)?;
        for (_, left) in &mut open {
            left.retain(|event| !now.taken.contains(event.as_str()) && !(now.goes_on && begun.taken.contains(event.as_str())));
        }
        open.retain(|(_, left)| !left.is_empty());
        if open.is_empty() || now_ms()? >= ready + WATCH_MS {
            break;
        }
        tokio::time::sleep(LOOK).await;
    }
    for (room, left) in open {
        let first = &left[0];
        // Reason: no number, since near the start nobody knows how many OpenClaw got
        let (english, spanish) = if left.len() > 1 { (ENGLISH_MORE, SPANISH_MORE) } else { (ENGLISH, SPANISH) };
        let mut ask = RoomMessageEventContent::text_plain(talk::language(args, english, spanish));
        ask.relates_to = Some(Relation::Reply(Reply::with_event_id(first.clone())));
        // Reason: a run cut off after Synapse took it sends the same transaction again, which Synapse drops
        let room_id: String = room.room_id().as_str().chars().filter(char::is_ascii_alphanumeric).collect();
        room.send(ask).with_transaction_id(format!("missed-{started}-{room_id}").into()).await?;
    }
    // Reason: before off-since goes, so a run cut off in between writes it again
    account::write_safely(&keys.join(unread::UNREAD_SINCE), &ready.to_string())?;
    std::fs::remove_file(&off)?;
    talk::done(device).await
}

/// Messages from someone else that OpenClaw had begun or dropped, oldest first, and that the agent hadn't answered before
/// the gateway started. What it says after that answers what OpenClaw took, never these, and that includes this
/// program's own asks: a second run gets the same list, and only the transaction id keeps it from asking again. Not
/// those with a helper: OpenClaw goes on with its work after any stop, and the agent passes on what it found. A reminder
/// answers nobody. Without its note it counts as an answer, since asking for what was answered is worse than not asking.
async fn unanswered(room: &Room, synced: &str, me: &str, started: u64, dropped: &Range<u64>, begun: &Notes) -> Result<Vec<OwnedEventId>> {
    let from = dropped.start.min(started.saturating_sub(DAY_MS));
    let ts = |e: &Value| e["origin_server_ts"].as_u64().unwrap_or(0);
    let wanted = |e: &Value| {
        let id = e["event_id"].as_str().unwrap_or("");
        !begun.helped.contains(id) && (dropped.contains(&ts(e)) || ts(e) >= from && begun.taken.contains(id))
    };
    let newest_first = talk::since(room, synced, from).await?.iter().map(|e| serde_json::from_str(e.raw().json().get()))
        .collect::<std::result::Result<Vec<Value>, _>>()?;
    let answers = |e: &Value| e["sender"] == me && ts(e) < started && !begun.by_itself.contains(e["event_id"].as_str().unwrap_or(""));
    let answer = newest_first.iter().position(answers).unwrap_or(newest_first.len());
    let left = newest_first[..answer].iter().rev().filter(|e| e["sender"] != me && wanted(e));
    Ok(left.map(|e| OwnedEventId::try_from(e["event_id"].as_str().unwrap_or(""))).collect::<std::result::Result<_, _>>()?)
}

fn now_ms() -> Result<u64> {
    Ok(SystemTime::now().duration_since(UNIX_EPOCH)?.as_millis() as u64)
}

/// What OpenClaw's plugin (taken-plugin) notes about one agent
#[derive(Default)]
struct Notes {
    /// `LOGIN EVENT_ID`, as it starts on a message
    taken: HashSet<String>,
    /// `LOGIN EVENT_ID helper`, as it starts a helper for it
    helped: HashSet<String>,
    /// `LOGIN EVENT_ID by-itself`, as the agent has sent a reminder
    by_itself: HashSet<String>,
    /// `LOGIN goes-on`, as it goes on with what it was answering when it stopped
    goes_on: bool,
}

/// No file yet: nothing. Its last line may still be half written, so only whole lines count
fn notes(file: &Path, login: &str) -> Result<Notes> {
    let text = match std::fs::read_to_string(file) {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(Notes::default()),
        read => read?,
    };
    let mut notes = Notes::default();
    for line in text[..text.rfind('\n').map_or(0, |end| end + 1)].lines() {
        match line.split(' ').collect::<Vec<_>>()[..] {
            [who, "goes-on"] if who == login => notes.goes_on = true,
            [who, event] if who == login => _ = notes.taken.insert(event.to_owned()),
            [who, event, "helper"] if who == login => _ = notes.helped.insert(event.to_owned()),
            [who, event, "by-itself"] if who == login => _ = notes.by_itself.insert(event.to_owned()),
            _ => {}
        }
    }
    Ok(notes)
}

/// OpenClaw's folder for the account, S/matrix/accounts/LOGIN. Only a login OpenClaw keeps as it is, so the
/// folder is the one it uses and never anything above it
fn state_folder(state: &Path, login: &str) -> Result<std::path::PathBuf> {
    let plain = login.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || "._-".contains(c));
    if !plain || !login.chars().any(|c| c.is_ascii_alphanumeric()) {
        return Err(format!("{login}: not a login OpenClaw keeps as it is").into());
    }
    Ok(state.join("matrix").join("accounts").join(login))
}
