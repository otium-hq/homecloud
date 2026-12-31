//! The phone's rooms: each joined room's timeline, printed a JSON line per message.
use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use std::time::Duration;

use futures_util::StreamExt;
use matrix_sdk::ruma::{OwnedEventId, OwnedRoomId, RoomId};
use matrix_sdk::{Client, Room};
use matrix_sdk_ui::eyeball_im::VectorDiff;
use matrix_sdk_ui::sync_service::SyncService;
use matrix_sdk_ui::timeline::{MsgLikeKind, RoomExt, Timeline, TimelineItem};
use serde_json::json;

use crate::Result;

/// Every joined room, subscribed as Element X does for the rooms it shows, with its timeline printed
pub async fn watch(client: Client, sync: Arc<SyncService>) -> Result<()> {
    let mut watched: HashSet<OwnedRoomId> = HashSet::new();
    loop {
        let new: Vec<Room> = client.joined_rooms().into_iter().filter(|r| !watched.contains(r.room_id())).collect();
        if !new.is_empty() {
            watched.extend(new.iter().map(|r| r.room_id().to_owned()));
            let ids: Vec<&RoomId> = watched.iter().map(|id| id.as_ref()).collect();
            sync.room_list_service().set_room_subscriptions(&ids).await;
            for room in new {
                tokio::spawn(show(room.room_id().to_owned(), room.timeline().await?));
            }
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}

async fn show(room: OwnedRoomId, timeline: Timeline) {
    let (items, mut stream) = timeline.subscribe().await;
    let mut printed = HashMap::new();
    items.iter().for_each(|item| print(&room, item, &mut printed));
    while let Some(diffs) = stream.next().await {
        for diff in diffs {
            match diff {
                VectorDiff::Append { values } | VectorDiff::Reset { values } =>
                    values.iter().for_each(|item| print(&room, item, &mut printed)),
                VectorDiff::PushBack { value } | VectorDiff::PushFront { value } | VectorDiff::Insert { value, .. }
                | VectorDiff::Set { value, .. } => print(&room, &value, &mut printed),
                _ => {}
            }
        }
    }
}

/// A message once as it arrives, and again when one that couldn't be opened now can
fn print(room: &RoomId, item: &TimelineItem, printed: &mut HashMap<OwnedEventId, bool>) {
    let Some(event) = item.as_event() else { return };
    let (Some(id), Some(msg)) = (event.event_id(), event.content().as_msglike()) else { return };
    let mut line = json!({ "kind": "message", "room": room, "event_id": id, "sender": event.sender(),
        "ts": event.timestamp().0, "in_reply_to": msg.in_reply_to.as_ref().map(|r| r.event_id.to_string()) });
    let readable = match &msg.kind {
        MsgLikeKind::Message(message) => {
            line["body"] = message.body().into();
            true
        }
        MsgLikeKind::UnableToDecrypt(_) => {
            line["undecryptable"] = true.into();
            false
        }
        _ => return,
    };
    if printed.insert(id.to_owned(), readable) != Some(readable) {
        println!("{line}");
    }
}
