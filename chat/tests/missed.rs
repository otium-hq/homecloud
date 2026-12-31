//! `missed`: once the gateway with the new device has connected, the agent asks once per chat for the first
//! message it never answered between the cut and the gateway's start.
mod common;

use common::owner::history;
use common::{Home, lines, show};
use serde_json::Value;

const ENGLISH: &str = "I was off and missed this. Please send it again.";

fn now_ms() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_millis() as u64
}

async fn say(home: &Home, login: &str, keys: &str, room: &str, text: &str) {
    let out = home.run(&["say", login, room, "--keys", &home.keys(keys).to_string_lossy()], text).await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
}

/// What the owner's phone reads in the room
async fn phone(home: &Home, room: &str) -> Vec<Value> {
    let out = home.run(&["read", "owner", room, "--keys", &home.keys("phone").to_string_lossy()], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    lines(&out)
}

#[tokio::test(flavor = "multi_thread")]
async fn the_first_unanswered_message_before_the_start_gets_one_reply() {
    // Arrange: one answered message, two the agent never saw, one after the gateway's start
    let home = Home::start("missed-reply").await;
    let room = history(&home, "Hello").await;
    let keys = home.keys("mercury");
    std::fs::write(keys.join("off-since"), format!("{}\n", now_ms())).unwrap();
    say(&home, "owner", "phone", &room, "Answered").await;
    say(&home, "mercury", "mercury", &room, "Reply").await;
    say(&home, "owner", "phone", &room, "Missed one").await;
    say(&home, "owner", "phone", &room, "Missed two").await;
    let started = now_ms().to_string();
    say(&home, "owner", "phone", &room, "After the start").await;
    // Reason: OpenClaw got this one live and may still be writing its answer
    let later = home.room("mercury", "owner", true).await;
    say(&home, "owner", "phone", &later, "Only after the start").await;
    let missed = ["missed", "mercury", "--keys", keys.to_str().unwrap(), "--started", &started];

    // Act: a second run, as after a cut in the middle, must not ask twice
    let out = home.run(&missed, "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert!(!keys.join("off-since").exists(), "off-since goes once every chat is done");
    std::fs::write(keys.join("off-since"), format!("{}\n", now_ms() - 600_000)).unwrap();
    let again = home.run(&missed, "").await;

    // Assert
    assert_eq!(again.status.code(), Some(0), "{}", show(&again));
    let read = phone(&home, &room).await;
    let id_of = |body: &str| read.iter().find(|m| m["body"] == body).unwrap()["event_id"].clone();
    let asks: Vec<_> = read.iter().filter(|m| m["body"] == ENGLISH).collect();
    assert_eq!(asks.len(), 1, "{read:#?}");
    assert_eq!(asks[0]["in_reply_to"], id_of("Missed one"), "{read:#?}");
    assert_eq!(asks[0]["sender"], home.user("mercury"));
    assert!(phone(&home, &later).await.iter().all(|m| m["body"] != ENGLISH), "nothing asked where all came after the start");
}
