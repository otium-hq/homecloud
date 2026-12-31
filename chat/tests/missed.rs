//! `missed`: once the gateway with the new device is up, the agent asks once per chat of two for what came between
//! the cut and `--ready`, unless it answered that before the gateway's start or its read receipt shows OpenClaw took
//! exactly that message.
mod common;

use common::owner::history;
use common::{Home, lines, show};
use matrix_sdk::reqwest::Method;
use serde_json::{Value, json};

const ENGLISH: &str = "I was off and missed this. Please send it again.";
const ENGLISH_MORE: &str = "I was off and missed this and what came right after it. Please send it again.";

fn now_ms() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_millis() as u64
}

async fn say(home: &Home, login: &str, keys: &str, room: &str, text: &str) {
    let out = home.run(&["say", login, room, "--keys", &home.keys(keys).to_string_lossy()], text).await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
}

/// A chat of more than two, made by the first: here an agent only answers when it's mentioned
async fn group(home: &Home, logins: &[&str]) -> String {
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
async fn phone(home: &Home, room: &str) -> Vec<Value> {
    let out = home.run(&["read", "owner", room, "--keys", &home.keys("phone").to_string_lossy()], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    lines(&out)
}

/// A message from the owner, unencrypted, for its event ID
async fn send(home: &Home, token: &str, room: &str, text: &str) -> String {
    let path = format!("/_matrix/client/v3/rooms/{room}/send/m.room.message/{}", text.replace(' ', "-"));
    let sent = home.call(Some(token), Method::PUT, &path, Some(json!({ "msgtype": "m.text", "body": text }))).await;
    sent["event_id"].as_str().unwrap().to_owned()
}

/// Mercury's read receipt on it, as OpenClaw sends one for each message it takes
async fn receipt(home: &Home, token: &str, room: &str, event: &str) {
    home.call(Some(token), Method::POST, &format!("/_matrix/client/v3/rooms/{room}/receipt/m.read/{event}"), Some(json!({}))).await;
}

/// A message nobody got the key to, as a phone leaves it that encrypted for an old device list
async fn unreadable(home: &Home, token: &str, room: &str) -> String {
    let content = json!({ "algorithm": "m.megolm.v1.aes-sha2", "ciphertext": "AwgAEgNub2tleQ", "session_id": "nokey",
        "device_id": "PHONE", "sender_key": "nokey" });
    let sent = home.call(Some(token), Method::PUT, &format!("/_matrix/client/v3/rooms/{room}/send/m.room.encrypted/nokey"), Some(content)).await;
    sent["event_id"].as_str().unwrap().to_owned()
}

/// Mercury's asks in the room: (what it said, the message it replies to)
async fn asks(home: &Home, room: &str) -> Vec<(String, String)> {
    let read = phone(home, room).await;
    let asked = read.iter().filter(|m| m["sender"] == home.user("mercury") && m["body"].as_str().is_some_and(|b| b.starts_with("I was off")));
    asked.map(|m| (m["body"].as_str().unwrap().to_owned(), m["in_reply_to"].as_str().unwrap_or("").to_owned())).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn what_came_while_the_agent_was_off_is_asked_for_once_per_chat() {
    // Arrange: each chat of two shows one case
    let home = Home::start("missed-reply").await;
    let room = history(&home, "Hello").await;
    let keys = home.keys("mercury");
    home.account("venus").await;
    let three = group(&home, &["mercury", "owner", "venus"]).await;
    let mut chats = Vec::new();
    for _ in 0..4 {
        chats.push(home.room("mercury", "owner", true).await);
    }
    let [one, gap, took, read_before] = &chats[..] else { unreachable!() };
    let (mercury, owner) = (home.puppet("mercury").await, home.puppet("owner").await);
    let since = format!("{}\n", now_ms());
    std::fs::write(keys.join("off-since"), &since).unwrap();
    say(&home, "owner", "phone", &three, "To both of you").await;
    say(&home, "venus", "venus", &three, "From another agent").await;
    say(&home, "owner", "phone", &room, "Answered").await;
    say(&home, "mercury", "mercury", &room, "Reply").await;
    let missed_one = send(&home, &owner, &room, "Missed one").await;
    say(&home, "owner", "phone", &room, "Missed two").await;
    let broken = unreadable(&home, &owner, one).await;
    let never_answered = send(&home, &owner, read_before, "Read, never answered").await;
    receipt(&home, &mercury, read_before, &never_answered).await;
    let started = now_ms().to_string();
    // Reason: what the agent says after the start answers what OpenClaw got live, never what it dropped
    say(&home, "owner", "phone", &room, "Live").await;
    say(&home, "mercury", "mercury", &room, "Live answer").await;
    let in_the_gap = send(&home, &owner, gap, "In the gap").await;
    receipt(&home, &mercury, gap, &send(&home, &owner, gap, "Taken").await).await;
    say(&home, "mercury", "mercury", gap, "Answer").await;
    receipt(&home, &mercury, took, &send(&home, &owner, took, "Taken live").await).await;
    let ready = now_ms().to_string();
    say(&home, "owner", "phone", one, "After ready").await;
    let missed = ["missed", "mercury", "--keys", keys.to_str().unwrap(), "--started", &started, "--ready", &ready];

    // Act: a second run, as after a cut before off-since went, must not ask twice
    let out = home.run(&missed, "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert!(!keys.join("off-since").exists(), "off-since goes once every chat is done");
    std::fs::write(keys.join("off-since"), &since).unwrap();
    let again = home.run(&missed, "").await;

    // Assert
    assert_eq!(again.status.code(), Some(0), "{}", show(&again));
    let (one_ask, more) = (|id: &str| vec![(ENGLISH.to_owned(), id.to_owned())], |id: &str| vec![(ENGLISH_MORE.to_owned(), id.to_owned())]);
    assert_eq!(asks(&home, &room).await, more(&missed_one), "two missed, one answered live");
    assert_eq!(asks(&home, one).await, one_ask(&broken), "one it can't read, and one after ready");
    assert_eq!(asks(&home, gap).await, more(&in_the_gap), "a receipt on a later one");
    assert_eq!(asks(&home, read_before).await, one_ask(&never_answered), "a receipt from before the start");
    assert_eq!(asks(&home, took).await, vec![], "OpenClaw took it");
    assert_eq!(asks(&home, &three).await, vec![], "a chat of three");
}
