//! otium-chat-phone, the test phone that syncs and sends the way Element X does. Built with `--features phone`.
#![cfg(feature = "phone")]
mod common;

use common::owner::verified;
use common::phone::Phone;
use common::{Home, show};

#[tokio::test(flavor = "multi_thread")]
async fn the_phone_is_signed_sends_through_its_queue_and_reads_the_answer() {
    // Arrange
    let home = Home::start("phone-basics").await;
    home.account("owner").await;
    home.account("mercury").await;
    let room = home.room("mercury", "owner", true).await;
    let mercury = home.keys("mercury");
    for args in [vec!["identity", "owner"], vec!["identity", "mercury", "--keys", mercury.to_str().unwrap()]] {
        let out = home.run(&args, "").await;
        assert_eq!(out.status.code(), Some(0), "{args:?}: {}", show(&out));
    }
    let mut phone = Phone::start(&home, "owner", &home.keys("phone"), &home.url).await;
    let ready = phone.wait(60, |l| l["kind"] == "ready").await;

    // Act
    phone.write(&format!("{room} Hello Mercury")).await;
    let queued = phone.wait(30, |l| l["kind"] == "queued").await;
    let sent = phone.wait(30, |l| l["kind"] == "sent").await;
    let out = home.run(&["say", "mercury", &room, "--keys", mercury.to_str().unwrap()], "Hello owner").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let answer = phone.wait(60, |l| l["kind"] == "message" && l["body"] == "Hello owner").await;

    // Assert
    assert!(verified(&home, "owner").await.contains(&ready["device"].as_str().unwrap().to_owned()), "signed by its password");
    assert_eq!((&queued["room"], &sent["room"], &sent["txn"]), (&room.clone().into(), &room.clone().into(), &queued["txn"]));
    assert!(sent["event_id"].as_str().unwrap().starts_with('$'));
    assert_eq!((&answer["room"], &answer["sender"]), (&room.into(), &home.user("mercury").into()));
}
