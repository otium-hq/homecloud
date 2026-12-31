//! `new-device`: after an unclean stop each agent gets a new device for OpenClaw. The old one goes, OpenClaw's
//! state for the account goes, K stays, and the time the old one was last seen is kept for `missed`.
mod common;

use std::path::Path;

use common::owner::reset_elsewhere;
use common::{Home, show};
use matrix_sdk::reqwest::Method;
use serde_json::{Value, json};

/// OpenClaw's own sign-in: a password login with the name agents.nix gives it
async fn openclaw(home: &Home, login: &str) -> String {
    let password = std::fs::read_to_string(home.dir.join(login)).unwrap();
    let body = json!({ "type": "m.login.password", "identifier": { "type": "m.id.user", "user": login },
        "password": password, "initial_device_display_name": "Home server" });
    let token = home.call(None, Method::POST, "/_matrix/client/v3/login", Some(body)).await;
    let token = token["access_token"].as_str().unwrap().to_owned();
    // Reason: a request with the token is what gives the device a last_seen
    home.call(Some(&token), Method::GET, "/_matrix/client/v3/account/whoami", None).await;
    token
}

/// The account's devices: (ID, name)
async fn devices(home: &Home, login: &str) -> Vec<(String, String)> {
    let path = format!("/_synapse/admin/v2/users/{}/devices", home.user(login));
    let devices = home.call(Some(&home.admin_token()), Method::GET, &path, None).await;
    let mut devices: Vec<_> = devices["devices"].as_array().unwrap().iter()
        .map(|d| (d["device_id"].as_str().unwrap().to_owned(), d["display_name"].as_str().unwrap_or_default().to_owned()))
        .collect();
    devices.sort();
    devices
}

/// OpenClaw's state folder as the plugin lays it out for one account: account, server and user, token hash
fn openclaw_state(state: &Path, login: &str) {
    let folder = state.join("matrix/accounts").join(login).join("127.0.0.1_8008__mercury_example.org/0123456789abcdef");
    std::fs::create_dir_all(folder.join("state")).unwrap();
    std::fs::write(folder.join("state/openclaw.sqlite"), "crypto and sync").unwrap();
    std::fs::write(folder.join("crypto-idb-snapshot.json.owner.poisoned"), "generation").unwrap();
}

fn now_ms() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_millis() as u64
}

#[tokio::test(flavor = "multi_thread")]
async fn an_agent_gets_a_new_device_and_forgets_the_old_one() {
    // Arrange
    let home = Home::start("repair-new-device").await;
    home.account("mercury").await;
    let keys = home.keys("mercury");
    let out = home.run(&["identity", "mercury", "--keys", keys.to_str().unwrap()], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let before = now_ms();
    let old = openclaw(&home, "mercury").await;
    let state = home.dir.parent().unwrap().join("openclaw");
    openclaw_state(&state, "mercury");
    openclaw_state(&state, "venus");
    let kept = devices(&home, "mercury").await.into_iter().filter(|(_, name)| name == "OTIUM home").collect::<Vec<_>>();

    // Act
    let out = home.run(&["new-device", "mercury", "--keys", keys.to_str().unwrap(), "--state", state.to_str().unwrap()], "").await;

    // Assert
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let device: Value = serde_json::from_str(&std::fs::read_to_string(keys.join("openclaw-device.json")).unwrap()).unwrap();
    let token = device["accessToken"].as_str().unwrap();
    let me = home.call(Some(token), Method::GET, "/_matrix/client/v3/account/whoami", None).await;
    assert_eq!(me["device_id"], device["deviceId"]);
    let mut expected = kept.clone();
    expected.push((device["deviceId"].as_str().unwrap().to_owned(), "Home server".to_owned()));
    expected.sort();
    assert_eq!(devices(&home, "mercury").await, expected, "only K and the new device are left");
    let path = format!("/_matrix/client/v3/account/whoami");
    let res = matrix_sdk::reqwest::Client::new().get(format!("{}{path}", home.url)).bearer_auth(&old).send().await.unwrap();
    assert_eq!(res.status().as_u16(), 401, "the old device's token is dead");
    assert!(!state.join("matrix/accounts/mercury").exists(), "OpenClaw's state for mercury is gone");
    assert!(state.join("matrix/accounts/venus").exists(), "another agent's state stays");
    let off: u64 = std::fs::read_to_string(keys.join("off-since")).unwrap().trim().parse().unwrap();
    assert!((before - 1000..=now_ms()).contains(&off), "off-since {off} is when the old device was last seen");
}

/// Mercury with K, an OpenClaw device and its state: (K, S)
async fn agent(home: &Home) -> (std::path::PathBuf, std::path::PathBuf) {
    home.account("mercury").await;
    let keys = home.keys("mercury");
    let out = home.run(&["identity", "mercury", "--keys", keys.to_str().unwrap()], "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    openclaw(home, "mercury").await;
    let state = home.dir.parent().unwrap().join("openclaw");
    openclaw_state(&state, "mercury");
    (keys, state)
}

#[tokio::test(flavor = "multi_thread")]
async fn keys_the_home_cant_open_change_nothing_and_exit_4() {
    // Arrange
    let home = Home::start("repair-locked").await;
    let (keys, state) = agent(&home).await;
    reset_elsewhere(&home, "mercury").await;
    let before = devices(&home, "mercury").await;

    // Act
    let out = home.run(&["new-device", "mercury", "--keys", keys.to_str().unwrap(), "--state", state.to_str().unwrap()], "").await;

    // Assert
    assert_eq!(out.status.code(), Some(4), "{}", show(&out));
    assert_eq!(devices(&home, "mercury").await, before);
    assert!(state.join("matrix/accounts/mercury").exists());
    assert!(!keys.join("openclaw-device.json").exists() && !keys.join("off-since").exists());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_server_not_up_yet_is_a_retry_never_locked() {
    // Arrange: after a power cut everything starts at once, Synapse too
    let home = Home::start("repair-not-up").await;
    let (keys, state) = agent(&home).await;

    home.synapse.stop().await.unwrap();

    // Act
    let out = home.run(&["new-device", "mercury", "--keys", keys.to_str().unwrap(), "--state", state.to_str().unwrap()], "").await;

    // Assert
    assert_eq!(out.status.code(), Some(1), "{}", show(&out));
}

#[tokio::test(flavor = "multi_thread")]
async fn a_run_cut_off_anywhere_is_finished_by_the_next() {
    // Arrange
    let home = Home::start("repair-cut").await;
    let (keys, state) = agent(&home).await;
    let seen = now_ms();
    let args = ["new-device", "mercury", "--keys", keys.to_str().unwrap(), "--state", state.to_str().unwrap()];

    // Act: cuts at different points, then a run left alone
    for ms in [100, 300, 500, 800, 1200, 1800] {
        let mut child = home.command(&args).spawn().unwrap();
        tokio::time::sleep(std::time::Duration::from_millis(ms)).await;
        child.kill().await.unwrap();
    }
    let out = home.run(&args, "").await;

    // Assert
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let device: Value = serde_json::from_str(&std::fs::read_to_string(keys.join("openclaw-device.json")).unwrap()).unwrap();
    let names: Vec<_> = devices(&home, "mercury").await.into_iter().map(|(id, name)| (id == device["deviceId"], name)).collect();
    assert_eq!(names.len(), 2, "{names:?}");
    assert!(names.contains(&(true, "Home server".into())) && names.contains(&(false, "OTIUM home".into())), "{names:?}");
    let off: u64 = std::fs::read_to_string(keys.join("off-since")).unwrap().trim().parse().unwrap();
    assert!(off <= seen, "off-since {off} is the old device's, not a new one's from a cut run");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_second_cut_before_missed_keeps_the_first_time() {
    // Arrange: a repair, then the gateway uses the new device, then the power goes again before `missed` ran
    let home = Home::start("repair-second-cut").await;
    let (keys, state) = agent(&home).await;
    let args = ["new-device", "mercury", "--keys", keys.to_str().unwrap(), "--state", state.to_str().unwrap()];
    let out = home.run(&args, "").await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    let first = std::fs::read_to_string(keys.join("off-since")).unwrap();
    tokio::time::sleep(std::time::Duration::from_millis(1100)).await;
    let device: Value = serde_json::from_str(&std::fs::read_to_string(keys.join("openclaw-device.json")).unwrap()).unwrap();
    home.call(device["accessToken"].as_str(), Method::GET, "/_matrix/client/v3/account/whoami", None).await;

    // Act
    let out = home.run(&args, "").await;

    // Assert
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert_eq!(std::fs::read_to_string(keys.join("off-since")).unwrap(), first);
}
