//! `identity`: the account's keys are locked with its password D/LOGIN, a new device opens them with nothing else,
//! a second run changes nothing, keys that are only in an app are started over, and a run cut off anywhere is finished
//! by the next. phrase.rs has the keys that the owner locked themselves, which stay.
mod common;

use std::time::Duration;

use common::owner::{element_makes_keys, history, master, reset_elsewhere, verified};
use common::{Home, lines, show};
use matrix_sdk::config::SyncSettings;
use matrix_sdk::reqwest::Method;
use serde_json::{Value, json};

/// The account's devices this program made, lasting ones and one-run ones
async fn own_devices(home: &Home, login: &str) -> usize {
    let path = format!("/_synapse/admin/v2/users/{}/devices", home.user(login));
    let devices = home.call(Some(&home.admin_token()), Method::GET, &path, None).await;
    devices["devices"].as_array().unwrap().iter()
        .filter(|d| d["display_name"].as_str().unwrap_or_default().starts_with("OTIUM home")).count()
}

/// Every file in D, with its time and size, as the backup compares them
fn files(home: &Home) -> Vec<(String, std::time::SystemTime, u64)> {
    let mut files: Vec<_> = std::fs::read_dir(&home.dir).unwrap().map(|e| e.unwrap()).map(|e| {
        let meta = e.metadata().unwrap();
        (e.file_name().to_string_lossy().into_owned(), meta.modified().unwrap(), meta.len())
    }).collect();
    files.sort();
    files
}

/// Signs in to Synapse's log
async fn sign_ins(home: &Home) -> usize {
    let log = home.synapse.stderr_to_vec().await.unwrap();
    String::from_utf8_lossy(&log).matches("POST /_matrix/client/v3/login").count()
}

#[tokio::test(flavor = "multi_thread")]
async fn a_new_phone_reads_old_messages_with_the_password_alone() {
    let home = Home::start("identity-new-phone").await;
    let room = history(&home, "Before the new phone").await;
    let new_phone = home.keys("new-phone");

    let out = home.run(&["read", "owner", &room, "--keys", new_phone.to_str().unwrap()], "").await;

    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let said: Vec<_> = lines(&out).into_iter().map(|l| (l["sender"].clone(), l["body"].clone())).collect();
    assert_eq!(said, [(json!(home.user("mercury")), json!("Before the new phone"))], "{}", show(&out));
    assert!(std::fs::read_to_string(home.dir.join("owner.recovery")).unwrap().trim().len() > 40);
    // the one-run device is gone, and the new phone took the old one's place: one lasting device per account
    assert_eq!(own_devices(&home, "owner").await, 1);
    let session: Value = serde_json::from_str(&std::fs::read_to_string(new_phone.join("session.json")).unwrap()).unwrap();
    assert_eq!(verified(&home, "owner").await, [session["device_id"].as_str().unwrap()]);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_second_run_signs_in_nowhere_and_changes_nothing() {
    let home = Home::start("identity-again").await;
    home.account("owner").await;
    let out = home.run(&["identity", "owner"], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let (before, logins, kept) = (master(&home, "owner").await, sign_ins(&home).await, files(&home));

    let out = home.run(&["identity", "owner"], "").await;

    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert!(before.is_some());
    assert_eq!((master(&home, "owner").await, sign_ins(&home).await), (before, logins));
    assert_eq!(own_devices(&home, "owner").await, 0);
    // Reason: the backup takes a file with a new time for a changed password, and starts over
    assert_eq!(files(&home), kept);
}

#[tokio::test(flavor = "multi_thread")]
async fn keys_nobody_has_a_recovery_key_for_are_started_over() {
    // Arrange: one owner's app was there before the home's keys, the other owner reset theirs in the app
    let home = Home::start("identity-only-in-an-app").await;
    home.account("early").await;
    let app = element_makes_keys(&home, "early").await;
    home.account("reset").await;
    let out = home.run(&["identity", "reset"], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    reset_elsewhere(&home, "reset").await;

    for owner in ["early", "reset"] {
        let theirs = master(&home, owner).await;

        let out = home.run(&["identity", owner], "").await;

        assert_eq!(out.status.code(), Some(0), "{owner}: {}", show(&out));
        assert_ne!(master(&home, owner).await, theirs, "{owner}");
    }
    // the app that was signed in all along opens the new keys with the password, and is confirmed
    app.sync_once(SyncSettings::default()).await.unwrap();
    let password = std::fs::read_to_string(home.dir.join("early")).unwrap();
    app.encryption().recovery().recover(password.trim()).await.unwrap();
    assert_eq!(verified(&home, "early").await, [app.device_id().unwrap().as_str()]);
    assert!(app.encryption().backups().are_enabled().await);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_run_cut_off_anywhere_is_finished_by_the_next() {
    let home = Home::start("identity-cut").await;
    // each cut once for an account without keys, and once for one whose keys are only in an app
    let cuts = [100u64, 300, 500, 800, 1200, 1800, 2600].into_iter().flat_map(|after| [(after, false), (after, true)]);
    for (n, (after, app)) in cuts.enumerate() {
        let (owner, phone) = (format!("owner{n}"), home.keys(&format!("phone{n}")));
        home.account(&owner).await;
        if app {
            element_makes_keys(&home, &owner).await;
        }
        let mut cut = home.command(&["identity", &owner]).spawn().unwrap();
        tokio::time::sleep(Duration::from_millis(after)).await;
        cut.start_kill().unwrap();
        cut.wait().await.unwrap();

        let out = home.run(&["identity", &owner], "").await;

        assert_eq!(out.status.code(), Some(0), "cut after {after} ms, app {app}: {}", show(&out));
        let out = home.run(&["identity", &owner, "--keys", phone.to_str().unwrap()], "").await;
        assert_eq!(out.status.code(), Some(0), "cut after {after} ms, app {app}, a phone: {}", show(&out));
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn a_run_cut_off_after_set_up_only_clears_its_mark() {
    let home = Home::start("identity-cut-at-the-end").await;
    home.account("owner").await;
    let out = home.run(&["identity", "owner"], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let before = master(&home, "owner").await;
    // what a cut between the last step and clearing the mark leaves
    std::fs::write(home.dir.join("owner.identity-begun"), "\n").unwrap();

    let out = home.run(&["identity", "owner"], "").await;

    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert_eq!(master(&home, "owner").await, before);
    assert!(!home.dir.join("owner.identity-begun").exists());
}
