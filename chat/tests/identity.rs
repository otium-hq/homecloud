//! `identity`: the account's keys are locked with its password D/LOGIN, a new device opens them with nothing else,
//! a second run changes nothing, keys that are only in an app are started over, and a run cut off anywhere is finished
//! by the next. phrase.rs has the keys that the owner locked themselves, which stay.
mod common;

use std::time::Duration;

use common::owner::{backup, element, history, master, reset_elsewhere, verified};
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
    let app = element(&home, "early").await;
    home.account("reset").await;
    let out = home.run(&["identity", "reset"], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    reset_elsewhere(&home, "reset").await;

    for owner in ["early", "reset"] {
        let theirs = master(&home, owner).await;

        let out = home.run(&["identity", owner], "").await;

        assert_eq!(out.status.code(), Some(0), "{owner}: {}", show(&out));
        assert_ne!(master(&home, owner).await, theirs, "{owner}");
        // sign-up waits for the first file, and for the second one to be gone
        assert!(home.dir.join(format!("{owner}.recovery")).exists() && !home.dir.join(format!("{owner}.identity-begun")).exists());
    }
    // the app that was signed in all along opens the new keys with the password, and is confirmed
    app.sync_once(SyncSettings::default()).await.unwrap();
    let password = std::fs::read_to_string(home.dir.join("early")).unwrap();
    app.encryption().recovery().recover(password.trim()).await.unwrap();
    assert_eq!(verified(&home, "early").await, [app.device_id().unwrap().as_str()]);
    assert!(app.encryption().backups().are_enabled().await);
}

#[tokio::test(flavor = "multi_thread")]
async fn apps_that_are_online_meanwhile_end_up_with_the_homes_keys() {
    // Arrange: one app is online all the time, and another starts in the middle, when there may be no backup for a moment
    let home = Home::start("identity-online").await;
    for (n, after) in [0u64, 300, 600, 900, 1200, 1600].into_iter().enumerate() {
        let owner = format!("owner{n}");
        home.account(&owner).await;
        let online = element(&home, &owner).await;
        let starts = async {
            tokio::time::sleep(Duration::from_millis(after)).await;
            element(&home, &owner).await
        };
        // as the home's start does, which tries again after a failure
        let keys = async {
            loop {
                let out = home.run(&["identity", &owner], "").await;
                if out.status.code() != Some(1) { break out }
            }
        };

        // Act
        let (out, started) = tokio::select! {
            end = online.sync(SyncSettings::default()) => panic!("the app went offline: {end:?}"),
            done = async { tokio::join!(keys, starts) } => done,
        };

        // Assert
        assert_eq!(out.status.code(), Some(0), "app after {after} ms: {}", show(&out));
        let now = async || (master(&home, &owner).await, backup(&home, &owner).await);
        let before = now().await;
        let out = home.run(&["identity", &owner], "").await;
        assert_eq!(out.status.code(), Some(0), "app after {after} ms, next run: {}", show(&out));
        assert_eq!(now().await, before, "app after {after} ms: the next run changes nothing");
        let password = std::fs::read_to_string(home.dir.join(&owner)).unwrap();
        for (which, app) in [("online", &online), ("started", &started)] {
            app.sync_once(SyncSettings::default()).await.unwrap();
            let opened = app.encryption().recovery().recover(password.trim()).await;
            assert!(opened.is_ok(), "the {which} app after {after} ms: {opened:?}");
            assert!(app.encryption().backups().are_enabled().await, "app after {after} ms: the password opens the backup");
        }
        assert_eq!(verified(&home, &owner).await.len(), 2, "app after {after} ms");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn a_backup_an_app_put_on_top_of_the_homes_is_put_right() {
    // Arrange: an app that saw no backup makes one, and on a slow line it gets there after the home's
    let home = Home::start("identity-on-top").await;
    home.account("owner").await;
    assert_eq!(home.run(&["identity", "owner"], "").await.status.code(), Some(0));
    let app = element(&home, "owner").await;
    app.encryption().backups().create().await.unwrap();

    // Act
    let out = home.run(&["identity", "owner"], "").await;

    // Assert
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let password = std::fs::read_to_string(home.dir.join("owner")).unwrap();
    let phone = element(&home, "owner").await;
    phone.encryption().recovery().recover(password.trim()).await.unwrap();
    assert!(phone.encryption().backups().are_enabled().await, "the password opens the backup");
    let before = backup(&home, "owner").await;
    assert_eq!(home.run(&["identity", "owner"], "").await.status.code(), Some(0));
    assert_eq!(backup(&home, "owner").await, before, "the next run changes nothing");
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
            element(&home, &owner).await;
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
