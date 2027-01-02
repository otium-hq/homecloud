//! `new-phrase`: after the home gives an account a new password, the keys are locked with it and old messages still
//! open; a key of the owner's own is never taken over; a run cut off anywhere is finished by the next.
mod common;

use std::time::Duration;

use common::owner::{element, history, master, new_password};
use common::{Home, lines, show};
use serde_json::json;

fn recovery(home: &Home, login: &str) -> String {
    std::fs::read_to_string(home.dir.join(format!("{login}.recovery"))).unwrap()
}

#[tokio::test(flavor = "multi_thread")]
async fn old_messages_open_with_the_new_password_alone() {
    let home = Home::start("phrase-old-messages").await;
    let room = history(&home, "Before the new password").await;
    let (before, new_phone) = (recovery(&home, "owner"), home.keys("new-phone"));
    new_password(&home, "owner", "five new random words here").await;

    let out = home.run(&["new-phrase", "owner"], "").await;

    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert!(!home.dir.join("owner.old").exists());
    assert_ne!(recovery(&home, "owner"), before);
    let out = home.run(&["read", "owner", &room, "--keys", new_phone.to_str().unwrap()], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let said: Vec<_> = lines(&out).into_iter().map(|l| l["body"].clone()).collect();
    assert_eq!(said, [json!("Before the new password")], "{}", show(&out));
}

#[tokio::test(flavor = "multi_thread")]
async fn a_key_of_the_owners_own_stays_theirs() {
    let home = Home::start("phrase-owners-key").await;
    home.account("owner").await;
    let out = home.run(&["identity", "owner"], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let app = element(&home, "owner").await;
    app.encryption().recovery().recover(std::fs::read_to_string(home.dir.join("owner")).unwrap().trim()).await.unwrap();
    let theirs = app.encryption().recovery().reset_key().await.unwrap();
    let identity = master(&home, "owner").await;
    let out = home.run(&["identity", "owner"], "").await;
    assert_eq!(out.status.code(), Some(4), "{}", show(&out));
    new_password(&home, "owner", "five new random words here").await;

    let out = home.run(&["new-phrase", "owner"], "").await;

    assert_eq!(out.status.code(), Some(4), "{}", show(&out));
    assert!(!home.dir.join("owner.old").exists());
    assert_eq!(master(&home, "owner").await, identity);
    // their key still opens their keys and the backup with the old messages' keys
    let app = element(&home, "owner").await;
    app.encryption().recovery().recover(&theirs).await.unwrap();
    assert!(app.encryption().backups().are_enabled().await);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_cut_after_the_switch_is_finished_by_the_next_run() {
    let home = Home::start("phrase-cut-after-switch").await;
    home.account("owner").await;
    let out = home.run(&["identity", "owner"], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let (old_password, old_recovery) = (std::fs::read(home.dir.join("owner")).unwrap(), recovery(&home, "owner"));
    new_password(&home, "owner", "five new random words here").await;
    let out = home.run(&["new-phrase", "owner"], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let new_recovery = recovery(&home, "owner");
    // what a cut between the server's switch and the files leaves
    std::fs::write(home.dir.join("owner.recovery"), &old_recovery).unwrap();
    std::fs::write(home.dir.join("owner.old"), &old_password).unwrap();

    let out = home.run(&["new-phrase", "owner"], "").await;

    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert_eq!(recovery(&home, "owner"), new_recovery);
    assert!(!home.dir.join("owner.old").exists());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_run_cut_off_anywhere_is_finished_by_the_next() {
    let home = Home::start("phrase-cut").await;
    for (n, after) in [100u64, 300, 600, 1000, 1500, 2200].into_iter().enumerate() {
        let (owner, phone) = (format!("owner{n}"), home.keys(&format!("phone{n}")));
        home.account(&owner).await;
        let out = home.run(&["identity", &owner], "").await;
        assert_eq!(out.status.code(), Some(0), "{}", show(&out));
        new_password(&home, &owner, "five new random words here").await;
        let mut cut = home.command(&["new-phrase", &owner]).spawn().unwrap();
        tokio::time::sleep(Duration::from_millis(after)).await;
        cut.start_kill().unwrap();
        cut.wait().await.unwrap();

        let out = home.run(&["new-phrase", &owner], "").await;

        assert_eq!(out.status.code(), Some(0), "cut after {after} ms: {}", show(&out));
        // Reason: without the recovery file, only the new password can let a phone in
        std::fs::remove_file(home.dir.join(format!("{owner}.recovery"))).unwrap();
        let out = home.run(&["identity", &owner, "--keys", phone.to_str().unwrap()], "").await;
        assert_eq!(out.status.code(), Some(0), "cut after {after} ms, a phone: {}", show(&out));
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn a_new_password_before_the_homes_keys_locks_nothing() {
    let home = Home::start("phrase-before-identity").await;
    home.account("no-keys").await;
    home.account("only-in-an-app").await;
    element(&home, "only-in-an-app").await;
    assert!(master(&home, "only-in-an-app").await.is_some());
    for owner in ["no-keys", "only-in-an-app"] {
        new_password(&home, owner, "five new random words here").await;

        let out = home.run(&["new-phrase", owner], "").await;

        assert_eq!(out.status.code(), Some(0), "{owner}: {}", show(&out));
        assert!(!home.dir.join(format!("{owner}.old")).exists());
        let out = home.run(&["identity", owner], "").await;
        assert_eq!(out.status.code(), Some(0), "{owner}: {}", show(&out));
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn identity_before_new_phrase_opens_with_the_old_password() {
    let home = Home::start("phrase-identity-first").await;
    home.account("owner").await;
    let out = home.run(&["identity", "owner"], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let identity = master(&home, "owner").await;
    new_password(&home, "owner", "five new random words here").await;
    std::fs::remove_file(home.dir.join("owner.recovery")).unwrap();
    let phone = home.keys("phone");

    let out = home.run(&["identity", "owner", "--keys", phone.to_str().unwrap()], "").await;

    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert_eq!(master(&home, "owner").await, identity);
}
