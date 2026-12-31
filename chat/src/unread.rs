//! For a week after a repair a phone that was offline may still write with the agent's old device list, so only K
//! gets the key. On a timer K syncs, which puts those keys in the backup, where OpenClaw finds them when it tries
//! again, and asks once for each message it can't read either.
use std::collections::HashSet;
use std::time::{SystemTime, UNIX_EPOCH};

use matrix_sdk::config::SyncSettings;
use matrix_sdk::deserialized_responses::TimelineEventKind;
use matrix_sdk::ruma::OwnedEventId;
use matrix_sdk::ruma::events::relation::Reply;
use matrix_sdk::ruma::events::room::message::{Relation, RoomMessageEventContent};
use matrix_sdk::{Room, RoomMemberships};
use serde_json::Value;

use crate::{Args, Result, keys, talk};

/// When `missed` was through, in ms: `unread` looks at what came after
pub const UNREAD_SINCE: &str = "unread-since";
/// How long a phone may stay offline with the old device list and still get an answer
const FOR_MS: u64 = 7 * 24 * 3600 * 1000;
const ENGLISH: &str = "I couldn't read this message. Please send it again.";
const SPANISH: &str = "No he podido leer este mensaje. Por favor, envíalo de nuevo.";

pub async fn unread(args: &Args) -> Result<()> {
    let file = args.keys.as_ref().ok_or("needs --keys")?.join(UNREAD_SINCE);
    let Ok(since) = std::fs::read_to_string(&file) else { return Ok(()) };
    let since: u64 = since.trim().parse()?;
    if SystemTime::now().duration_since(UNIX_EPOCH)?.as_millis() as u64 > since + FOR_MS {
        std::fs::remove_file(&file)?;
        return Ok(());
    }
    let device = keys::ready(args).await?;
    let synced = device.client.sync_once(SyncSettings::default()).await?.next_batch;
    let me = device.client.user_id().ok_or("not signed in")?.to_string();
    for room in device.client.joined_rooms() {
        // Reason: as in missed: in a chat of more than two an agent only answers when it's mentioned
        if room.members(RoomMemberships::JOIN).await?.len() != 2 {
            continue;
        }
        for event in unreadable(&room, &synced, &me, since).await? {
            let mut ask = RoomMessageEventContent::text_plain(talk::language(args, ENGLISH, SPANISH));
            ask.relates_to = Some(Relation::Reply(Reply::with_event_id(event)));
            room.send(ask).await?;
        }
    }
    // Reason: the keys this sync brought have to reach the backup before OpenClaw can find them there
    talk::done(device).await
}

/// Messages from someone else since `since`, oldest first, that this device can't read and hasn't asked for yet.
/// Our reply's m.relates_to stays readable even encrypted, so a run cut off after sending asks nothing twice.
async fn unreadable(room: &Room, synced: &str, me: &str, since: u64) -> Result<Vec<OwnedEventId>> {
    let (mut asked, mut left) = (HashSet::new(), Vec::new());
    for event in talk::since(room, synced, since).await? {
        let raw: Value = serde_json::from_str(event.raw().json().get())?;
        if raw["sender"] == me {
            asked.extend(raw["content"]["m.relates_to"]["m.in_reply_to"]["event_id"].as_str().map(str::to_owned));
        } else if raw["origin_server_ts"].as_u64().is_some_and(|ts| ts >= since)
            && matches!(event.kind, TimelineEventKind::UnableToDecrypt { .. })
        {
            left.push(OwnedEventId::try_from(raw["event_id"].as_str().unwrap_or(""))?);
        }
    }
    Ok(left.into_iter().rev().filter(|id| !asked.contains(id.as_str())).collect())
}
