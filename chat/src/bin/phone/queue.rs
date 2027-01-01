//! The phone's sending: stdin into the rooms' send queues, the queues back on the way Element X does it, and a line
//! for each of its own messages.
use std::sync::Arc;
use std::time::Duration;

use matrix_sdk::attachment::AttachmentConfig;
use matrix_sdk::ruma::api::client::message::send_message_event;
use matrix_sdk::ruma::events::room::message::RoomMessageEventContent;
use matrix_sdk::ruma::serde::Raw;
use matrix_sdk::ruma::{RoomId, TransactionId};
use matrix_sdk::send_queue::{LocalEcho, LocalEchoContent, RoomSendQueueUpdate};
use matrix_sdk::{Client, Room};
use matrix_sdk_ui::sync_service::{State, SyncService};
use serde_json::json;
use tokio::sync::broadcast::error::RecvError;

use crate::Result;

/// element-x-android's SEND_QUEUES_RETRY_DELAY_MILLIS
const REQUEUE_AFTER: Duration = Duration::from_millis(500);

/// element-x-android's SendQueues: every queue back on once the sync state or a stopped queue has been quiet for
/// 500 ms, if the sync runs
pub async fn requeue(client: Client, sync: Arc<SyncService>) {
    let (mut state, mut errors) = (sync.state(), client.send_queue().subscribe_errors());
    let mut pending = true;
    loop {
        let changed = tokio::time::timeout(REQUEUE_AFTER, async {
            tokio::select! {
                s = state.next() => s.is_some(),
                e = errors.recv() => !matches!(e, Err(RecvError::Closed)),
            }
        });
        match changed.await {
            Ok(true) => pending = true,
            Ok(false) => return,
            Err(_) if pending && matches!(state.get(), State::Running) => {
                client.send_queue().set_enabled(true).await;
                pending = false;
            }
            Err(_) => {}
        }
    }
}

pub async fn report(client: Client) {
    let mut updates = client.send_queue().subscribe();
    loop {
        let update = match updates.recv().await {
            Ok(update) => update,
            Err(RecvError::Lagged(_)) => continue,
            Err(RecvError::Closed) => return,
        };
        let room = update.room_id.to_string();
        let line = match update.update {
            RoomSendQueueUpdate::NewLocalEvent(echo) => json!({ "kind": "queued", "room": room, "txn": echo.transaction_id }),
            RoomSendQueueUpdate::SentEvent { transaction_id, event_id } =>
                json!({ "kind": "sent", "room": room, "txn": transaction_id, "event_id": event_id }),
            RoomSendQueueUpdate::SendError { transaction_id, is_recoverable, .. } =>
                json!({ "kind": "send-error", "room": room, "txn": transaction_id, "recoverable": is_recoverable }),
            _ => continue,
        };
        println!("{line}");
    }
}

/// Stdin's lines into their rooms' send queues; the end of stdin ends only this
pub fn read_stdin(client: Client, sync: Arc<SyncService>) {
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<String>();
    std::thread::spawn(move || std::io::stdin().lines().map_while(std::io::Result::ok).try_for_each(|l| tx.send(l)));
    tokio::spawn(async move {
        while let Some(line) = rx.recv().await {
            if let Err(e) = handle(&client, &sync, &line).await {
                eprintln!("{line}: {e}");
            }
        }
    });
}

/// `!shut`: offline, as in a plane: no sync, and the queue keeps what's written. `!open MS`: back, the queue sends
/// at once and the sync starts MS after it's through, so what was written goes out with the device lists from before.
/// `!file ROOM NAME TEXT`: a text file, encrypted like the chat.
async fn handle(client: &Client, sync: &Arc<SyncService>, line: &str) -> Result<()> {
    if line == "!shut" {
        client.send_queue().set_enabled(false).await;
        sync.stop().await;
        println!("{}", json!({ "kind": "shut" }));
    } else if let Some(ms) = line.strip_prefix("!open ") {
        let hold = Duration::from_millis(ms.parse()?);
        client.send_queue().set_enabled(true).await;
        let sync = sync.clone();
        let client = client.clone();
        tokio::spawn(async move {
            // Reason: a slow send would lose the race to the sync and learn of the new devices
            while client.send_queue().local_echoes().await.is_ok_and(|rooms| rooms.values().flatten().any(waiting)) {
                tokio::time::sleep(Duration::from_millis(100)).await;
            }
            tokio::time::sleep(hold).await;
            sync.start().await;
            println!("{}", json!({ "kind": "syncing" }));
        });
    } else if let Some(line) = line.strip_prefix("!file ") {
        let (room, line) = line.split_once(' ').ok_or("expected !file ROOM NAME TEXT")?;
        let (name, text) = line.split_once(' ').ok_or("expected !file ROOM NAME TEXT")?;
        let room = known(client, &RoomId::parse(room)?).await?;
        room.send_attachment(name, &"text/plain".parse()?, text.into(), AttachmentConfig::new()).await?;
    } else {
        send(client, line).await?;
    }
    Ok(())
}

async fn send(client: &Client, line: &str) -> Result<()> {
    let (no_key, line) = line.strip_prefix("--no-key ").map_or((false, line), |rest| (true, rest));
    let (room, text) = line.split_once(' ').ok_or("expected [--no-key] ROOM TEXT")?;
    let room = known(client, &RoomId::parse(room)?).await?;
    if no_key {
        return broken(client, &room).await;
    }
    room.send_queue().send(RoomMessageEventContent::text_plain(text).into()).await?;
    Ok(())
}

/// An encrypted message under a session nobody was given, as a phone that encrypted for an old device list leaves
/// it. Sent around the queue, which would encrypt it properly.
async fn broken(client: &Client, room: &Room) -> Result<()> {
    let txn = TransactionId::new();
    let content = json!({ "algorithm": "m.megolm.v1.aes-sha2", "ciphertext": "AwgAEgNub2tleQ", "session_id": txn,
        "device_id": client.device_id(), "sender_key": client.encryption().curve25519_key().await.map(|k| k.to_base64()) });
    let body = Raw::from_json(serde_json::value::to_raw_value(&content)?);
    let request = send_message_event::v3::Request::new_raw(room.room_id().to_owned(), txn.clone(), "m.room.encrypted".into(), body);
    let sent = client.send(request).await?;
    println!("{}", json!({ "kind": "sent", "room": room.room_id(), "txn": txn, "event_id": sent.event_id }));
    Ok(())
}

/// The room once the sync has brought it
async fn known(client: &Client, id: &RoomId) -> Result<Room> {
    for _ in 0..60 {
        if let Some(room) = client.get_room(id) {
            return Ok(room);
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
    Err(format!("not in {id}").into())
}

/// Still to go: an event the queue hasn't sent and hasn't given up on
fn waiting(echo: &LocalEcho) -> bool {
    matches!(echo.content, LocalEchoContent::Event { send_error: None, .. })
}
