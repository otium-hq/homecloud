//! Writing and reading: `say`, `notice` and `read`. Plain and encrypted rooms alike.
use std::io::Read;
use std::time::Duration;

use matrix_sdk::Room;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::deserialized_responses::{TimelineEvent, TimelineEventKind};
use matrix_sdk::room::MessagesOptions;
use matrix_sdk::ruma::events::room::message::RoomMessageEventContent;
use matrix_sdk::ruma::{RoomId, UInt};
use serde_json::{Value, json};

use crate::device::Device;
use crate::{Args, Result, account, keys};

/// Stdin into the room
pub async fn say(args: &Args) -> Result<()> {
    let mut text = String::new();
    std::io::stdin().read_to_string(&mut text)?;
    let device = keys::ready(args).await?;
    let room = room(&device, &args.words[0]).await?;
    room.send(RoomMessageEventContent::text_plain(text.trim_end())).await?;
    // Reason: Synapse has the message, so "try again" (exit 1) would send it twice
    if let Err(e) = done(device).await {
        eprintln!("sent, but its key may not be in the backup yet: {e}");
    }
    Ok(())
}

/// Once per ID, in the owner's language. The ID is also the send's transaction ID: if a run is cut off after
/// Synapse took it but before D/LOGIN.notices says so, Synapse drops the second one from the same device.
pub async fn notice(args: &Args) -> Result<()> {
    let [room_id, id, english, spanish] = &args.words[..] else { unreachable!("parse takes 4 words") };
    let sent = account::read(args, ".notices")?.unwrap_or_default();
    if sent.lines().any(|line| line == id) {
        return Ok(());
    }
    let text = language(args, english, spanish);
    let device = keys::ready(args).await?;
    let room = room(&device, room_id).await?;
    // Reason: m.text, not m.notice: phones stay silent for m.notice (Matrix's default push rule .m.rule.suppress_notices)
    room.send(RoomMessageEventContent::text_plain(text)).with_transaction_id(id.as_str().into()).await?;
    let sent = sent.lines().chain([id.as_str()]).collect::<Vec<_>>().join("\n");
    account::write(args, ".notices", &sent)?;
    done(device).await
}

/// The room's last messages, oldest first, one JSON line each; one this device can't open says so
pub async fn read(args: &Args) -> Result<()> {
    let device = keys::ready(args).await?;
    let room = room(&device, &args.words[0]).await?;
    let backups = device.client.encryption().backups();
    if backups.are_enabled().await {
        backups.download_room_keys_for_room(room.room_id()).await?;
    }
    let mut options = MessagesOptions::backward();
    options.limit = UInt::try_from(args.limit)?;
    options.filter.types = Some(vec!["m.room.message".to_owned(), "m.room.encrypted".to_owned()]);
    let messages = room.messages(options).await?;
    for event in messages.chunk.iter().rev() {
        let raw: Value = serde_json::from_str(event.raw().json().get())?;
        let (sender, ts) = (&raw["sender"], &raw["origin_server_ts"]);
        let line = match &event.kind {
            TimelineEventKind::UnableToDecrypt { .. } =>
                json!({ "sender": sender, "ts": ts, "event_id": raw["event_id"], "undecryptable": true }),
            _ if raw["type"] == "m.room.message" => json!({ "sender": sender, "ts": ts, "event_id": raw["event_id"],
                "body": raw["content"]["body"], "in_reply_to": raw["content"]["m.relates_to"]["m.in_reply_to"]["event_id"] }),
            _ => continue,
        };
        println!("{line}");
    }
    done(device).await
}

/// The room's messages as of the sync whose next_batch is `synced`, newest first, back to `from` (ms) and at most a
/// page beyond. Reason: a message that came after the sync is missing the key the next sync brings
pub async fn since(room: &Room, synced: &str, from: u64) -> Result<Vec<TimelineEvent>> {
    let mut newest_first = Vec::new();
    let mut token = Some(synced.to_owned());
    loop {
        let mut options = MessagesOptions::backward().from(token.as_deref());
        options.limit = UInt::from(50u32);
        options.filter.types = Some(vec!["m.room.message".to_owned(), "m.room.encrypted".to_owned()]);
        let page = room.messages(options).await?;
        let older = page.chunk.last().is_some_and(|e| e.raw().get_field::<u64>("origin_server_ts").ok().flatten() < Some(from));
        let empty = page.chunk.is_empty();
        newest_first.extend(page.chunk);
        match page.end {
            Some(end) if !older && !empty => token = Some(end),
            _ => return Ok(newest_first),
        }
    }
}

/// The owner's language, from the file sign-up keeps: English unless it says Spanish
pub fn language<'a>(args: &Args, english: &'a str, spanish: &'a str) -> &'a str {
    let spoken = std::fs::read_to_string(&args.language).unwrap_or_default();
    if spoken.trim() == "es" { spanish } else { english }
}

/// Syncs until nothing more waits for this device, and gives the last sync's next_batch. Synapse hands out at most
/// 100 to-device messages a sync, and a K that only runs now and then can have months of keys waiting.
pub async fn catch_up(device: &Device) -> Result<String> {
    loop {
        // Reason: only what's there; waiting for news would hold the account's lock for nothing
        let synced = device.client.sync_once(SyncSettings::default().timeout(Duration::ZERO)).await?;
        if synced.to_device.is_empty() {
            return Ok(synced.next_batch);
        }
    }
}

/// The room, once this device has caught up on it and its people
async fn room(device: &Device, id: &str) -> Result<Room> {
    catch_up(device).await?;
    device.client.get_room(&RoomId::parse(id)?).ok_or_else(|| format!("not in {id}").into())
}

/// Waits for the room keys this run got to reach the backup, so the account's next device can read them too
pub async fn done(device: Device) -> Result<()> {
    let backups = device.client.encryption().backups();
    if backups.are_enabled().await {
        backups.wait_for_steady_state().await?;
    }
    device.close().await
}
