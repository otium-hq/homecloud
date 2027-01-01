//! otium-chat-phone, the test phone that syncs and sends the way Element X does. Built with `--features phone`.
#![cfg(feature = "phone")]
mod common;

use common::chat::{fresh, opens};
use common::owner::{history, verified};
use common::phone::Phone;
use common::{Home, lines, show};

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

#[tokio::test(flavor = "multi_thread")]
async fn old_messages_open_from_the_backup_with_the_password_alone() {
    // Arrange: a message from before the phone, its key only in the owner's backup
    let home = Home::start("phone-backup").await;
    let room = history(&home, "Before the phone").await;

    // Act
    let mut phone = Phone::start(&home, "owner", &home.keys("element"), &home.url).await;

    // Assert: undecryptable at first, maybe, and printed again once the backup has opened it
    let old = phone.wait(90, |l| l["kind"] == "message" && l["body"] == "Before the phone").await;
    assert_eq!(old["room"], room.as_str());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_message_without_its_key_stays_unreadable_and_the_next_one_reads() {
    // Arrange
    let home = Home::start("phone-no-key").await;
    let room = history(&home, "Hello").await;
    let mercury = home.keys("mercury");
    let mut phone = Phone::start(&home, "owner", &home.keys("element"), &home.url).await;
    phone.wait(90, |l| l["kind"] == "ready").await;

    // Act
    phone.write(&format!("--no-key {room} Broken")).await;
    let broken = phone.wait(30, |l| l["kind"] == "sent").await;
    phone.write(&format!("{room} Fine")).await;
    let fine = phone.wait(30, |l| l["kind"] == "sent").await;

    // Assert: what Mercury reads
    let out = home.run(&["read", "mercury", &room, "--keys", mercury.to_str().unwrap()], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let read = lines(&out);
    let of = |sent: &serde_json::Value| read.iter().find(|m| m["event_id"] == sent["event_id"]).cloned();
    assert_eq!(of(&broken).map(|m| m["undecryptable"].clone()), Some(true.into()), "{read:#?}");
    assert_eq!(of(&fine).map(|m| m["body"].clone()), Some("Fine".into()), "{read:#?}");
}

#[tokio::test(flavor = "multi_thread")]
async fn back_from_offline_the_phone_writes_with_the_device_list_from_before() {
    // Arrange: the phone offline while Mercury gets a device it hasn't heard of
    let home = Home::start("phone-plane").await;
    let room = history(&home, "Hello").await;
    let mut phone = Phone::start(&home, "owner", &home.keys("element"), &home.url).await;
    phone.wait(90, |l| l["kind"] == "ready").await;
    phone.write("!shut").await;
    phone.wait(30, |l| l["kind"] == "shut").await;
    phone.write(&format!("{room} From the plane")).await;
    phone.wait(30, |l| l["kind"] == "queued").await;
    let device = fresh(&home, "mercury").await;

    // Act: back; however slow the send, the sync waits for it
    phone.write("!open 0").await;
    let sent = phone.wait(60, |l| l["kind"] == "sent").await;
    phone.wait(30, |l| l["kind"] == "syncing").await;

    // Assert: only Mercury's devices from before got the key; anyone who knows the new one reaches it
    let plane = sent["event_id"].as_str().unwrap();
    assert!(!opens(&device, &room, plane).await, "written with the device list from before");
    let mercury = home.keys("mercury");
    let out = home.run(&["read", "mercury", &room, "--keys", mercury.to_str().unwrap()], "").await;
    assert!(lines(&out).iter().any(|m| m["event_id"] == plane && m["body"] == "From the plane"), "{}", show(&out));
    let out = home.run(&["say", "owner", &room, "--keys", home.keys("phone").to_str().unwrap()], "Knows the new one").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let read = home.run(&["read", "owner", &room, "--keys", home.keys("phone").to_str().unwrap()], "").await;
    let known = lines(&read).into_iter().find(|m| m["body"] == "Knows the new one").unwrap();
    assert!(opens(&device, &room, known["event_id"].as_str().unwrap()).await, "the new device can be written to");
}
