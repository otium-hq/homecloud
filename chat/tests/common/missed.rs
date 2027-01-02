//! What the tests about `missed` share: the owner writes, OpenClaw's plugin notes what it takes, and Mercury asks again.
use std::io::Write;
use std::path::Path;
use std::process::Output;

use matrix_sdk::reqwest::Method;
use serde_json::json;

use super::Home;
use super::chat::{phone, say};

pub const ENGLISH: &str = "I was off and missed this. Please send it again.";

/// A message from the owner, unencrypted, for its event ID
pub async fn send(home: &Home, token: &str, room: &str, text: &str) -> String {
    let path = format!("/_matrix/client/v3/rooms/{room}/send/m.room.message/{}", text.replace(' ', "-"));
    let sent = home.call(Some(token), Method::PUT, &path, Some(json!({ "msgtype": "m.text", "body": text }))).await;
    sent["event_id"].as_str().unwrap().to_owned()
}

/// Mercury's asks in the room: (what it said, the message it replies to)
pub async fn asks(home: &Home, room: &str) -> Vec<(String, String)> {
    let read = phone(home, room).await;
    let asked = read.iter().filter(|m| m["sender"] == home.user("mercury") && m["body"].as_str().is_some_and(|b| b.starts_with("I was off")));
    asked.map(|m| (m["body"].as_str().unwrap().to_owned(), m["in_reply_to"].as_str().unwrap_or("").to_owned())).collect()
}

fn note(notes: &Path, line: &str) {
    let mut file = std::fs::OpenOptions::new().create(true).append(true).open(notes).unwrap();
    writeln!(file, "mercury {line}").unwrap();
}

/// OpenClaw's plugin noting that it takes this message
pub fn take(notes: &Path, event: &str) {
    note(notes, event);
}

/// That it started a helper for this message
pub fn helper(notes: &Path, event: &str) {
    note(notes, &format!("{event} helper"));
}

/// Mercury reminds the owner of something, and OpenClaw's plugin notes that this answers nobody
pub async fn remind(home: &Home, room: &str, notes: &Path) {
    say(home, "mercury", "mercury", room, "Reminder").await;
    let read = phone(home, room).await;
    let reminder = read.iter().find(|m| m["body"] == "Reminder").unwrap();
    note(notes, &format!("{} by-itself", reminder["event_id"].as_str().unwrap()));
}

/// That it goes on with what it was answering when it stopped
pub fn goes_on(notes: &Path) {
    note(notes, "goes-on");
}

/// Once the gateway is up, with OpenClaw's notes from since its start and from before it in K/taken and K/begun
pub async fn missed(home: &Home, keys: &Path, started: &str, ready: &str) -> Output {
    let path = |name: &str| keys.join(name).to_str().unwrap().to_owned();
    let (k, taken, begun) = (keys.to_str().unwrap(), path("taken"), path("begun"));
    home.run(&["missed", "mercury", "--keys", k, "--started", started, "--ready", ready, "--taken", &taken, "--begun", &begun], "").await
}
