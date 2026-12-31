//! Writing and reading: an agent's `say` and the home's `notice` reach the owner in plain and encrypted chats, and
//! `read` shows what the owner's phone sees. A Synapse that stops answering costs at most 50 s.
mod common;

use std::time::{Duration, Instant};

use common::{Home, lines, show};
use matrix_sdk::reqwest::Method;
use serde_json::{Value, json};

/// The room's plain messages: (sender, msgtype, body)
async fn plain(home: &Home, room: &str) -> Vec<(Value, Value, Value)> {
    let path = format!("/_synapse/admin/v1/rooms/{room}/messages?dir=f&limit=50");
    let messages = home.call(Some(&home.admin_token()), Method::GET, &path, None).await;
    messages["chunk"].as_array().unwrap().iter().filter(|e| e["type"] == "m.room.message")
        .map(|e| (e["sender"].clone(), e["content"]["msgtype"].clone(), e["content"]["body"].clone())).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn say_reaches_a_plain_chat() {
    let home = Home::start("say-plain").await;
    home.account("owner").await;
    home.account("mercury").await;
    let room = home.room("mercury", "owner", false).await;
    let keys = home.keys("mercury");

    let out = home.run(&["say", "mercury", &room, "--keys", keys.to_str().unwrap()], "Hello, I'm Mercury").await;

    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert_eq!(plain(&home, &room).await, [(json!(home.user("mercury")), json!("m.text"), json!("Hello, I'm Mercury"))]);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_notice_goes_once_in_the_owners_language() {
    let home = Home::start("notice-encrypted").await;
    home.account("owner").await;
    home.account("home").await;
    let room = home.room("home", "owner", true).await;
    let (keys, phone, language) = (home.keys("home"), home.keys("phone"), home.dir.join("language"));
    for args in [["identity", "owner", "--keys", phone.to_str().unwrap()], ["identity", "home", "--keys", keys.to_str().unwrap()]] {
        let out = home.run(&args, "").await;
        assert_eq!(out.status.code(), Some(0), "{args:?}: {}", show(&out));
    }
    std::fs::write(&language, "es\n").unwrap();
    let notice = ["notice", "home", &room, "welcome", "Welcome home", "Bienvenido a casa", "--keys", keys.to_str().unwrap(),
        "--language-file", language.to_str().unwrap()];

    for again in [false, true, true] {
        if again {
            // what a cut between Synapse taking it and the sent list saying so leaves
            std::fs::remove_file(home.dir.join("home.notices")).unwrap();
        }
        let out = home.run(&notice, "").await;
        assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    }

    let out = home.run(&["read", "owner", &room, "--keys", phone.to_str().unwrap()], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let said: Vec<_> = lines(&out).into_iter().map(|l| (l["sender"].clone(), l["body"].clone())).collect();
    assert_eq!(said, [(json!(home.user("home")), json!("Bienvenido a casa"))], "{}", show(&out));
}

#[tokio::test(flavor = "multi_thread")]
async fn a_notice_reaches_a_plain_chat_in_english_before_the_first_phone() {
    let home = Home::start("notice-plain").await;
    home.account("owner").await;
    home.account("home").await;
    let room = home.room("home", "owner", false).await;
    let (keys, language) = (home.keys("home"), home.dir.join("no-language-yet"));

    let out = home.run(&["notice", "home", &room, "welcome", "Welcome home", "Bienvenido a casa", "--keys",
        keys.to_str().unwrap(), "--language-file", language.to_str().unwrap()], "").await;

    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    // an m.text, since phones stay silent for m.notice (Matrix's default push rule .m.rule.suppress_notices)
    assert_eq!(plain(&home, &room).await, [(json!(home.user("home")), json!("m.text"), json!("Welcome home"))]);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_synapse_that_stops_answering_costs_50_seconds() {
    let home = Home::start("deadline").await;
    home.account("owner").await;
    home.synapse.pause().await.unwrap();
    let start = Instant::now();

    let out = home.run(&["identity", "owner"], "").await;

    let took = start.elapsed();
    home.synapse.unpause().await.unwrap();
    assert_eq!(out.status.code(), Some(1), "{}", show(&out));
    assert!(took > Duration::from_secs(49) && took < Duration::from_secs(55), "took {took:?}");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_run_waiting_for_another_also_ends_at_50_seconds() {
    let home = Home::start("deadline-lock").await;
    home.account("owner").await;
    let other = std::fs::File::create(home.dir.join("owner.lock")).unwrap();
    other.lock().unwrap();
    let start = Instant::now();

    let out = home.run(&["identity", "owner"], "").await;

    let took = start.elapsed();
    drop(other);
    assert_eq!(out.status.code(), Some(1), "{}", show(&out));
    assert!(took > Duration::from_secs(49) && took < Duration::from_secs(55), "took {took:?}");
}
