//! Chats as the home's agents see them: messages from the owner, one nobody can read, and chats of more than two.
use matrix_sdk::Client;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::deserialized_responses::TimelineEventKind;
use matrix_sdk::reqwest::Method;
use matrix_sdk::ruma::{EventId, RoomId};
use serde_json::{Value, json};

use super::{Home, lines, show};

pub fn now_ms() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_millis() as u64
}

/// Encrypted, from LOGIN's otium-chat device in home.keys(KEYS)
pub async fn say(home: &Home, login: &str, keys: &str, room: &str, text: &str) {
    let out = home.run(&["say", login, room, "--keys", &home.keys(keys).to_string_lossy()], text).await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
}

/// A chat of more than two, made by the first: here an agent only answers when it's mentioned
pub async fn group(home: &Home, logins: &[&str]) -> String {
    let token = home.puppet(logins[0]).await;
    let invite: Vec<_> = logins[1..].iter().map(|l| home.user(l)).collect();
    let body = json!({ "preset": "private_chat", "invite": invite });
    let room = home.call(Some(&token), Method::POST, "/_matrix/client/v3/createRoom", Some(body)).await;
    let room = room["room_id"].as_str().unwrap().to_owned();
    for login in &logins[1..] {
        let joiner = home.puppet(login).await;
        home.call(Some(&joiner), Method::POST, &format!("/_matrix/client/v3/join/{room}"), Some(json!({}))).await;
    }
    room
}

/// What the owner's phone reads in the room
pub async fn phone(home: &Home, room: &str) -> Vec<Value> {
    let out = home.run(&["read", "owner", room, "--keys", &home.keys("phone").to_string_lossy()], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    lines(&out)
}

/// A message nobody got the key to, as a phone leaves it that encrypted for an old device list. `name` makes it
/// one of its own.
pub async fn unreadable(home: &Home, token: &str, room: &str, name: &str) -> String {
    let content = json!({ "algorithm": "m.megolm.v1.aes-sha2", "ciphertext": "AwgAEgNub2tleQ", "session_id": name,
        "device_id": "PHONE", "sender_key": "nokey" });
    let path = format!("/_matrix/client/v3/rooms/{room}/send/m.room.encrypted/{name}");
    let sent = home.call(Some(token), Method::PUT, &path, Some(content)).await;
    sent["event_id"].as_str().unwrap().to_owned()
}

/// A device signed in afresh with the recovery key and nothing else: OpenClaw's after a repair, a new phone
pub async fn fresh(home: &Home, login: &str) -> Client {
    let password = std::fs::read_to_string(home.dir.join(login)).unwrap();
    let client = Client::builder().homeserver_url(&home.url).respect_login_well_known(false).build().await.unwrap();
    client.matrix_auth().login_username(login, &password).send().await.unwrap();
    client.sync_once(SyncSettings::default()).await.unwrap();
    let recovery = std::fs::read_to_string(home.dir.join(format!("{login}.recovery"))).unwrap();
    client.encryption().recovery().recover(recovery.trim()).await.unwrap();
    client
}

/// Whether the device opens the message, with what its sync brought and what the backup has for the room
pub async fn opens(device: &Client, room: &str, event: &str) -> bool {
    device.sync_once(SyncSettings::default()).await.unwrap();
    let room = device.get_room(&RoomId::parse(room).unwrap()).unwrap();
    device.encryption().backups().download_room_keys_for_room(room.room_id()).await.unwrap();
    let event = room.event(&EventId::parse(event).unwrap(), None).await.unwrap();
    !matches!(event.kind, TimelineEventKind::UnableToDecrypt { .. })
}
