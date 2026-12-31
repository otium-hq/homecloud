//! `unread`: for a week after a repair, a phone that was offline may still write with the agent's old device list,
//! so only K gets the key. On a timer K syncs, which puts those keys in the agent's backup for OpenClaw's new device,
//! and asks once for each message in a chat of two that it can't read either.
mod common;

use common::chat::{group, now_ms, phone, say, unreadable};
use common::owner::history;
use common::{Home, show};
use matrix_sdk::Client;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::deserialized_responses::TimelineEventKind;
use matrix_sdk::ruma::{EventId, RoomId};

const ENGLISH: &str = "I couldn't read this message. Please send it again.";
const WEEK_MS: u64 = 7 * 24 * 3600 * 1000;

/// What OpenClaw's new device is after a repair: signed in afresh, with the recovery key and nothing else
async fn openclaw(home: &Home) -> Client {
    let password = std::fs::read_to_string(home.dir.join("mercury")).unwrap();
    let client = Client::builder().homeserver_url(&home.url).respect_login_well_known(false).build().await.unwrap();
    client.matrix_auth().login_username("mercury", &password).send().await.unwrap();
    client.sync_once(SyncSettings::default()).await.unwrap();
    let recovery = std::fs::read_to_string(home.dir.join("mercury.recovery")).unwrap();
    client.encryption().recovery().recover(recovery.trim()).await.unwrap();
    client
}

/// Whether the device opens the message with what the backup has for the room
async fn opens(device: &Client, room: &str, event: &str) -> bool {
    let room = device.get_room(&RoomId::parse(room).unwrap()).unwrap();
    device.encryption().backups().download_room_keys_for_room(room.room_id()).await.unwrap();
    let event = room.event(&EventId::parse(event).unwrap(), None).await.unwrap();
    !matches!(event.kind, TimelineEventKind::UnableToDecrypt { .. })
}

/// The messages Mercury asked to have sent again
async fn asks(home: &Home, room: &str) -> Vec<String> {
    let read = phone(home, room).await;
    let asked = read.iter().filter(|m| m["sender"] == home.user("mercury") && m["body"] == ENGLISH);
    asked.map(|m| m["in_reply_to"].as_str().unwrap_or("").to_owned()).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn after_a_repair_k_saves_what_only_it_can_read_and_asks_once_for_the_rest() {
    // Arrange: K has the only key to one message; nobody has one to the others
    let home = Home::start("unread").await;
    let room = history(&home, "Hello").await;
    let keys = home.keys("mercury");
    home.account("venus").await;
    let three = group(&home, &["mercury", "owner", "venus"]).await;
    let (broken, old) = (home.room("mercury", "owner", true).await, home.room("mercury", "owner", true).await);
    let owner = home.puppet("owner").await;
    unreadable(&home, &owner, &old, "before").await;
    std::fs::write(keys.join("unread-since"), now_ms().to_string()).unwrap();
    say(&home, "owner", "phone", &room, "From the plane").await;
    let first = unreadable(&home, &owner, &broken, "first").await;
    unreadable(&home, &owner, &three, "group").await;
    let plane = phone(&home, &room).await.into_iter().find(|m| m["body"] == "From the plane").unwrap();
    let plane = plane["event_id"].as_str().unwrap().to_owned();
    let device = openclaw(&home).await;
    assert!(!opens(&device, &room, &plane).await, "only K has the key so far");
    let unread = ["unread", "mercury", "--keys", keys.to_str().unwrap()];

    // Act: twice, as the timer runs it; then a week on
    for _ in 0..2 {
        let out = home.run(&unread, "").await;
        assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    }
    let saved = opens(&device, &room, &plane).await;
    std::fs::write(keys.join("unread-since"), (now_ms() - WEEK_MS - 60_000).to_string()).unwrap();
    unreadable(&home, &owner, &broken, "late").await;
    let late = home.run(&unread, "").await;

    // Assert
    assert!(saved, "K put the key in the backup, where OpenClaw finds it when it tries again");
    assert_eq!(asks(&home, &room).await, Vec::<String>::new(), "K could read it");
    assert_eq!(asks(&home, &broken).await, vec![first], "once, over two runs; nothing after a week");
    assert_eq!(asks(&home, &old).await, Vec::<String>::new(), "before the repair");
    assert_eq!(asks(&home, &three).await, Vec::<String>::new(), "a chat of three");
    assert_eq!(late.status.code(), Some(0), "{}", show(&late));
    assert!(!keys.join("unread-since").exists(), "the week is over");
}
