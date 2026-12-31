//! After an unclean stop OpenClaw's crypto state can't be trusted, and upstream refuses it. Each agent gets a new
//! device for OpenClaw instead, before the gateway starts.
use std::path::Path;
use std::time::Instant;

use matrix_sdk::{Room, RoomMemberships};
use matrix_sdk::config::SyncSettings;
use matrix_sdk::ruma::events::relation::Reply;
use matrix_sdk::ruma::events::room::message::{Relation, RoomMessageEventContent};
use matrix_sdk::ruma::events::receipt::{ReceiptThread, ReceiptType};
use matrix_sdk::ruma::{EventId, OwnedEventId, UserId};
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

/// Once the gateway is up: per chat of two, a reply to the first message from someone else since K/off-since (less
/// Synapse's two minutes) and before the start, with nothing from the agent after it. Then off-since goes.
pub async fn missed(args: &Args) -> Result<()> {
    let (Some(keys), Some(started), Some(ready)) = (&args.keys, args.started, args.ready) else {
        return Err("needs --keys, --started and --ready".into());
    };
    let off = keys.join(OFF_SINCE);
    let Ok(since) = std::fs::read_to_string(&off) else { return Ok(()) };
    let since: u64 = since.trim().parse()?;
    let device = keys::ready(args).await?;
    let synced = device.client.sync_once(SyncSettings::default()).await?.next_batch;
    let me = device.client.user_id().ok_or("not signed in")?.to_owned();
    // Reason: in a chat of more than two an agent only answers when it's mentioned, and "someone else" could be
    // another agent or the home's own notices
    for room in device.client.joined_rooms() {
        if room.members(RoomMemberships::JOIN).await?.len() != 2 {
            continue;
        }
        let left = unanswered(&room, &synced, me.as_str(), since.saturating_sub(SEEN_WITHIN_MS), started, ready).await?;
        let Some(first) = left.first() else { continue };
        if taken(&room, &me, first, started).await? {
            continue;
        }
        // Reason: no number, since near the start nobody knows how many OpenClaw got
        let (english, spanish) = if left.len() > 1 { (ENGLISH_MORE, SPANISH_MORE) } else { (ENGLISH, SPANISH) };
        let mut ask = RoomMessageEventContent::text_plain(talk::language(args, english, spanish));
        ask.relates_to = Some(Relation::Reply(Reply::with_event_id(first.clone())));
        // Reason: a run cut off after Synapse took it sends the same transaction again, which Synapse drops
        let room_id: String = room.room_id().as_str().chars().filter(char::is_ascii_alphanumeric).collect();
        room.send(ask).with_transaction_id(format!("missed-{since}-{room_id}").into()).await?;
    }
    // Reason: before off-since goes, so a run cut off in between writes it again
    account::write_safely(&keys.join(unread::UNREAD_SINCE), &ready.to_string())?;
    std::fs::remove_file(&off)?;
    talk::done(device).await
}

/// Messages from someone else in [from, until), oldest first, that the agent hadn't answered before the gateway
/// started. What it says after that answers what OpenClaw got live, never what it dropped, and that includes this
/// program's own asks: a second run gets the same list, and only the transaction id keeps it from asking again.
async fn unanswered(room: &Room, synced: &str, me: &str, from: u64, started: u64, until: u64) -> Result<Vec<OwnedEventId>> {
    let ts = |e: &Value| e["origin_server_ts"].as_u64().unwrap_or(0);
    let newest_first = talk::since(room, synced, from).await?.iter().map(|e| serde_json::from_str(e.raw().json().get()))
        .collect::<std::result::Result<Vec<Value>, _>>()?;
    let answer = newest_first.iter().position(|e| e["sender"] == me && ts(e) < started).unwrap_or(newest_first.len());
    let left = newest_first[..answer].iter().rev().filter(|e| e["sender"] != me && (from..until).contains(&ts(e)));
    Ok(left.map(|e| OwnedEventId::try_from(e["event_id"].as_str().unwrap_or(""))).collect::<std::result::Result<_, _>>()?)
}

/// Whether OpenClaw took it: it sends a read receipt for each message it takes. Only one on exactly this message,
/// sent after the start, says so: OpenClaw may have dropped this one and taken the next.
async fn taken(room: &Room, me: &UserId, event: &EventId, started: u64) -> Result<bool> {
    let receipt = room.load_user_receipt(ReceiptType::Read, &ReceiptThread::Unthreaded, me).await?;
    Ok(receipt.is_some_and(|(id, r)| id == event && r.ts.is_some_and(|ts| u64::from(ts.0) > started)))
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
