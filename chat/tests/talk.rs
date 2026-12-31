//! Writing and reading: an agent's `say` and the home's `notice` reach the owner in plain and encrypted chats, and
//! `read` shows what the owner's phone sees.
mod common;

use common::{Home, show};
use matrix_sdk::reqwest::Method;

#[tokio::test(flavor = "multi_thread")]
async fn say_reaches_a_plain_chat() {
    let home = Home::start("say-plain").await;
    home.account("owner").await;
    home.account("mercury").await;
    let room = home.room("mercury", "owner", false).await;
    let keys = home.keys("mercury");

    let out = home.run(&["say", "mercury", &room, "--keys", keys.to_str().unwrap()], "Hello, I'm Mercury").await;

    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let path = format!("/_synapse/admin/v1/rooms/{room}/messages?dir=b&limit=10");
    let messages = home.call(Some(&home.admin_token()), Method::GET, &path, None).await;
    let said: Vec<_> = messages["chunk"].as_array().unwrap().iter()
        .filter(|e| e["type"] == "m.room.message").map(|e| (e["sender"].clone(), e["content"]["body"].clone())).collect();
    assert_eq!(said, [(home.user("mercury").into(), "Hello, I'm Mercury".into())]);
}
