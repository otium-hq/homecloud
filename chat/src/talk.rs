//! Writing and reading: `say`, `notice` and `read`. Plain and encrypted rooms alike.
use std::io::Read;

use matrix_sdk::Room;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::deserialized_responses::TimelineEventKind;
use matrix_sdk::room::MessagesOptions;
use matrix_sdk::ruma::events::room::message::RoomMessageEventContent;
use matrix_sdk::ruma::{RoomId, UInt};
use serde_json::{Value, json};

use crate::device::Device;
use crate::{Args, Result, keys};

/// Stdin into the room
pub async fn say(args: &Args) -> Result<()> {
    let mut text = String::new();
    std::io::stdin().read_to_string(&mut text)?;
    let device = keys::ready(args).await?;
    let room = room(&device, &args.words[0]).await?;
    room.send(RoomMessageEventContent::text_plain(text.trim_end())).await?;
    done(device).await
}

pub async fn notice(_args: &Args) -> Result<()> {
    unimplemented!()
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
            TimelineEventKind::UnableToDecrypt { .. } => json!({ "sender": sender, "ts": ts, "undecryptable": true }),
            _ if raw["type"] == "m.room.message" => json!({ "sender": sender, "ts": ts, "body": raw["content"]["body"] }),
            _ => continue,
        };
        println!("{line}");
    }
    done(device).await
}

/// The room, once a sync has told this device about it and its people
async fn room(device: &Device, id: &str) -> Result<Room> {
    device.client.sync_once(SyncSettings::default()).await?;
    device.client.get_room(&RoomId::parse(id)?).ok_or_else(|| format!("not in {id}").into())
}

/// Waits for the room keys this run got to reach the backup, so the account's next device can read them too
async fn done(device: Device) -> Result<()> {
    let backups = device.client.encryption().backups();
    if backups.are_enabled().await {
        backups.wait_for_steady_state().await?;
    }
    device.close().await
}
