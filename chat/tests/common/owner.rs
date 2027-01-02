//! The owner's side: their own app, a new password from the home, and a chat with history to read.
use matrix_sdk::config::SyncSettings;
use matrix_sdk::encryption::{CrossSigningResetAuthType, EncryptionSettings};
use matrix_sdk::reqwest::Method;
use matrix_sdk::ruma::api::client::uiaa::{MatrixUserIdentifier, UserIdentifier};
use serde_json::json;

use super::{Home, show};

/// The account's cross-signing master key on the server, if it has one
pub async fn master(home: &Home, login: &str) -> Option<String> {
    let token = home.puppet(login).await;
    let body = json!({ "device_keys": { home.user(login): [] } });
    let keys = home.call(Some(&token), Method::POST, "/_matrix/client/v3/keys/query", Some(body)).await;
    keys["master_keys"][home.user(login)]["keys"].as_object().map(|k| format!("{k:?}"))
}

/// The account's devices that its identity has signed, which the owner's app shows as verified
pub async fn verified(home: &Home, login: &str) -> Vec<String> {
    let (token, user) = (home.puppet(login).await, home.user(login));
    let body = json!({ "device_keys": { &user: [] } });
    let keys = home.call(Some(&token), Method::POST, "/_matrix/client/v3/keys/query", Some(body)).await;
    let Some(signer) = keys["self_signing_keys"][&user]["keys"].as_object().and_then(|k| k.keys().next().cloned())
    else { return vec![] };
    let devices = keys["device_keys"][&user].as_object().unwrap();
    devices.iter().filter(|(_, d)| d["signatures"][&user].get(&signer).is_some()).map(|(id, _)| id.clone()).collect()
}

/// The owner on another device, as Element X would be
pub async fn element(home: &Home, login: &str) -> matrix_sdk::Client {
    let builder = matrix_sdk::Client::builder().homeserver_url(&home.url).respect_login_well_known(false);
    let client = builder.build().await.unwrap();
    let password = std::fs::read_to_string(home.dir.join(login)).unwrap();
    client.matrix_auth().login_username(login, password.trim()).initial_device_display_name("Element X").send().await.unwrap();
    client.sync_once(SyncSettings::default()).await.unwrap();
    client
}

/// The owner signs in with Element X before the home has made their keys. Its settings make it set up an identity and a
/// backup of its own right away, and no recovery key
pub async fn element_makes_keys(home: &Home, login: &str) -> matrix_sdk::Client {
    let own = EncryptionSettings { auto_enable_cross_signing: true, auto_enable_backups: true, ..Default::default() };
    let builder = matrix_sdk::Client::builder().homeserver_url(&home.url).respect_login_well_known(false);
    let client = builder.with_encryption_settings(own).build().await.unwrap();
    let password = std::fs::read_to_string(home.dir.join(login)).unwrap();
    client.matrix_auth().login_username(login, password.trim()).initial_device_display_name("Element X").send().await.unwrap();
    client.encryption().wait_for_e2ee_initialization_tasks().await;
    client.sync_once(SyncSettings::default()).await.unwrap();
    assert!(master(home, login).await.is_some() && client.encryption().backups().are_enabled().await);
    client
}

/// The owner resets their identity in their app, as Element X offers when they've lost their key
pub async fn reset_elsewhere(home: &Home, login: &str) {
    let app = element(home, login).await;
    let handle = app.encryption().recovery().reset_identity().await.unwrap().unwrap();
    let CrossSigningResetAuthType::Uiaa(uiaa) = handle.auth_type() else { panic!("no password step") };
    let who = UserIdentifier::Matrix(MatrixUserIdentifier::new(home.user(login)));
    let password = std::fs::read_to_string(home.dir.join(login)).unwrap();
    handle.reset(uiaa.as_password_auth_data(who, password.trim().to_owned())).await.unwrap();
}

/// A new password the way the home's script gives one: the old one kept in D/LOGIN.old, then the server's
/// switch, which signs out every device, then D/LOGIN
pub async fn new_password(home: &Home, login: &str, password: &str) {
    std::fs::copy(home.dir.join(login), home.dir.join(format!("{login}.old"))).unwrap();
    let path = format!("/_synapse/admin/v1/reset_password/{}", home.user(login));
    let body = json!({ "new_password": password, "logout_devices": true });
    home.call(Some(&home.admin_token()), Method::POST, &path, Some(body)).await;
    std::fs::write(home.dir.join(login), format!("{password}\n")).unwrap();
}

/// Mercury and the owner in an encrypted chat with one message, which the owner's phone has read, so its key is in
/// the owner's backup. Returns the room.
pub async fn history(home: &Home, said: &str) -> String {
    home.account("owner").await;
    home.account("mercury").await;
    let room = home.room("mercury", "owner", true).await;
    let (mercury, phone) = (home.keys("mercury"), home.keys("phone"));
    for args in [vec!["identity", "owner"], vec!["identity", "mercury", "--keys", mercury.to_str().unwrap()],
        vec!["identity", "owner", "--keys", phone.to_str().unwrap()],
        vec!["say", "mercury", &room, "--keys", mercury.to_str().unwrap()],
        vec!["read", "owner", &room, "--keys", phone.to_str().unwrap()]] {
        let out = home.run(&args, said).await;
        assert_eq!(out.status.code(), Some(0), "{args:?}: {}", show(&out));
    }
    room
}
