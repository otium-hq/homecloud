//! `identity`: the account's keys are locked with its password D/LOGIN, a new device opens them with nothing else,
//! a second run changes nothing, an identity the home can't open is never replaced, and a run cut off anywhere is
//! finished by the next.
mod common;

use std::time::Duration;

use common::{Home, lines, show};
use matrix_sdk::encryption::CrossSigningResetAuthType;
use matrix_sdk::reqwest::Method;
use matrix_sdk::ruma::api::client::uiaa::{MatrixUserIdentifier, UserIdentifier};
use serde_json::json;

/// The account's cross-signing master key on the server, if it has one
async fn master(home: &Home, login: &str) -> Option<String> {
    let token = home.puppet(login).await;
    let body = json!({ "device_keys": { home.user(login): [] } });
    let keys = home.call(Some(&token), Method::POST, "/_matrix/client/v3/keys/query", Some(body)).await;
    keys["master_keys"][home.user(login)]["keys"].as_object().map(|k| format!("{k:?}"))
}

/// The account's devices this program made, lasting ones and one-run ones
async fn own_devices(home: &Home, login: &str) -> usize {
    let path = format!("/_synapse/admin/v2/users/{}/devices", home.user(login));
    let devices = home.call(Some(&home.admin_token()), Method::GET, &path, None).await;
    devices["devices"].as_array().unwrap().iter()
        .filter(|d| d["display_name"].as_str().unwrap_or_default().starts_with("OTIUM home")).count()
}

/// Signs in to Synapse's log
async fn sign_ins(home: &Home) -> usize {
    let log = home.synapse.stderr_to_vec().await.unwrap();
    String::from_utf8_lossy(&log).matches("POST /_matrix/client/v3/login").count()
}

/// The owner on another device, as Element X would be
async fn element(home: &Home, login: &str) -> matrix_sdk::Client {
    let client = matrix_sdk::Client::builder().homeserver_url(&home.url).build().await.unwrap();
    let password = std::fs::read_to_string(home.dir.join(login)).unwrap();
    client.matrix_auth().login_username(login, &password).initial_device_display_name("Element X").send().await.unwrap();
    client
}

#[tokio::test(flavor = "multi_thread")]
async fn a_new_phone_reads_old_messages_with_the_password_alone() {
    let home = Home::start("identity-new-phone").await;
    home.account("owner").await;
    home.account("mercury").await;
    let room = home.room("mercury", "owner", true).await;
    let (mercury, phone, new_phone) = (home.keys("mercury"), home.keys("phone"), home.keys("new-phone"));

    for args in [vec!["identity", "owner"], vec!["identity", "mercury", "--keys", mercury.to_str().unwrap()],
        vec!["identity", "owner", "--keys", phone.to_str().unwrap()]] {
        let out = home.run(&args, "").await;
        assert_eq!(out.status.code(), Some(0), "{args:?}: {}", show(&out));
    }
    let out = home.run(&["say", "mercury", &room, "--keys", mercury.to_str().unwrap()], "Before the new phone").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    // Reason: the phone takes the message's key and puts it in the owner's backup, as Element does
    let out = home.run(&["read", "owner", &room, "--keys", phone.to_str().unwrap()], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));

    let out = home.run(&["read", "owner", &room, "--keys", new_phone.to_str().unwrap()], "").await;

    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let said: Vec<_> = lines(&out).into_iter().map(|l| (l["sender"].clone(), l["body"].clone())).collect();
    assert_eq!(said, [(json!(home.user("mercury")), json!("Before the new phone"))], "{}", show(&out));
    assert!(std::fs::read_to_string(home.dir.join("owner.recovery")).unwrap().trim().len() > 40);
    // the one-run device is gone, and the new phone took the old one's place: one lasting device per account
    assert_eq!(own_devices(&home, "owner").await, 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_second_run_signs_in_nowhere_and_changes_nothing() {
    let home = Home::start("identity-again").await;
    home.account("owner").await;
    let out = home.run(&["identity", "owner"], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let (before, logins) = (master(&home, "owner").await, sign_ins(&home).await);

    let out = home.run(&["identity", "owner"], "").await;

    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert!(before.is_some());
    assert_eq!((master(&home, "owner").await, sign_ins(&home).await), (before, logins));
    assert_eq!(own_devices(&home, "owner").await, 0);
}

#[tokio::test(flavor = "multi_thread")]
async fn an_identity_the_owner_reset_elsewhere_is_left_alone() {
    let home = Home::start("identity-reset-elsewhere").await;
    home.account("owner").await;
    let out = home.run(&["identity", "owner"], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let phone = element(&home, "owner").await;
    let handle = phone.encryption().recovery().reset_identity().await.unwrap().unwrap();
    let CrossSigningResetAuthType::Uiaa(uiaa) = handle.auth_type() else { panic!("no password step") };
    let who = UserIdentifier::Matrix(MatrixUserIdentifier::new("owner".to_owned()));
    let password = std::fs::read_to_string(home.dir.join("owner")).unwrap();
    handle.reset(uiaa.as_password_auth_data(who, password)).await.unwrap();
    let theirs = master(&home, "owner").await;

    let out = home.run(&["identity", "owner"], "").await;

    assert_eq!(out.status.code(), Some(4), "{}", show(&out));
    assert_eq!(master(&home, "owner").await, theirs);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_run_cut_off_anywhere_is_finished_by_the_next() {
    let home = Home::start("identity-cut").await;
    for (n, after) in [100u64, 300, 500, 800, 1200, 1800, 2600].into_iter().enumerate() {
        let (owner, phone) = (format!("owner{n}"), home.keys(&format!("phone{n}")));
        home.account(&owner).await;
        let mut cut = home.command(&["identity", &owner]).spawn().unwrap();
        tokio::time::sleep(Duration::from_millis(after)).await;
        cut.start_kill().unwrap();
        cut.wait().await.unwrap();

        let out = home.run(&["identity", &owner], "").await;

        assert_eq!(out.status.code(), Some(0), "cut after {after} ms: {}", show(&out));
        let out = home.run(&["identity", &owner, "--keys", phone.to_str().unwrap()], "").await;
        assert_eq!(out.status.code(), Some(0), "cut after {after} ms, a phone: {}", show(&out));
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
