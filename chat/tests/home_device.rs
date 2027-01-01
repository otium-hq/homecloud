//! The home's own device for a person ("OTIUM home"): what an agent writes while no phone is signed in reaches the
//! next phone, and however its runs are cut, the account has that one device, verified, its id in K/device-id. Once
//! the home can't sign the owner's, `forget` takes it; an agent's keeps what it knew through `--start-over`.
mod common;

use std::time::Duration;

use common::chat::{fresh, opens, say};
use common::owner::{element, history, reset_elsewhere, verified};
use common::{Home, lines, show};
use matrix_sdk::reqwest::Method;

async fn run(home: &Home, args: &[&str]) -> std::process::Output {
    let out = home.run(args, "").await;
    assert_eq!(out.status.code(), Some(0), "{args:?}: {}", show(&out));
    out
}

/// The account's devices named as this program's lasting device
async fn home_devices(home: &Home, login: &str) -> Vec<String> {
    let path = format!("/_synapse/admin/v2/users/{}/devices", home.user(login));
    let devices = home.call(Some(&home.admin_token()), Method::GET, &path, None).await;
    devices["devices"].as_array().unwrap().iter().filter(|d| d["display_name"] == "OTIUM home")
        .map(|d| d["device_id"].as_str().unwrap().to_owned()).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn what_an_agent_writes_while_no_phone_is_signed_in_reaches_the_next_one() {
    // Arrange: two owners, only one with the home's device from sign-up; both lose their phone, Mercury writes
    let home = Home::start("home-device").await;
    let mercury = home.keys("mercury");
    let mercury = mercury.to_str().unwrap();
    home.account("mercury").await;
    run(&home, &["identity", "mercury", "--keys", mercury]).await;
    let kept = home.keys("kept-home");
    let mut rooms = Vec::new();
    for owner in ["kept", "bare"] {
        home.account(owner).await;
        run(&home, &["identity", owner]).await;
        if owner == "kept" {
            run(&home, &["identity", owner, "--keys", kept.to_str().unwrap()]).await;
        }
        let room = home.room("mercury", owner, true).await;
        element(&home, owner).await.matrix_auth().logout().await.unwrap();
        say(&home, "mercury", "mercury", &room, "While you had no phone").await;
        let said = lines(&run(&home, &["read", "mercury", &room, "--keys", mercury]).await);
        rooms.push((owner, room, said.last().unwrap()["event_id"].as_str().unwrap().to_owned()));
    }

    // Act: the home's run after the new password
    run(&home, &["identity", "kept", "--keys", kept.to_str().unwrap()]).await;

    // Assert: the new phone reads it from the backup; without the home's device nobody ever got its key
    let mut read = Vec::new();
    for (owner, room, event) in &rooms {
        read.push((*owner, opens(&fresh(&home, owner).await, room, event).await));
    }
    assert_eq!(read, [("kept", true), ("bare", false)]);
}

#[tokio::test(flavor = "multi_thread")]
async fn however_its_runs_are_cut_the_account_keeps_one_home_device() {
    let home = Home::start("home-device-cut").await;
    home.account("owner").await;
    run(&home, &["identity", "owner"]).await;
    let keys = home.keys("owner-home");
    let args = ["identity", "owner", "--keys", keys.to_str().unwrap()];
    run(&home, &args).await;
    for after in [300u64, 1200, 1800, 2200, 2600, 3000, 3400] {
        // Arrange: K gone, as after a restore, and a run cut off
        std::fs::remove_dir_all(&keys).unwrap();
        let mut cut = home.command(&args).spawn().unwrap();
        tokio::time::sleep(Duration::from_millis(after)).await;
        cut.start_kill().unwrap();
        cut.wait().await.unwrap();

        // Act
        run(&home, &args).await;

        // Assert
        let id = std::fs::read_to_string(keys.join("device-id")).unwrap();
        assert_eq!(home_devices(&home, "owner").await, [id.trim()], "cut after {after} ms");
        assert_eq!(verified(&home, "owner").await, [id.trim()], "cut after {after} ms");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn once_the_owner_resets_their_identity_elsewhere_forget_takes_the_home_device() {
    // Arrange: the home's device, then the owner's own new identity with their own recovery key, which the home can't open
    let home = Home::start("home-device-reset").await;
    home.account("owner").await;
    run(&home, &["identity", "owner"]).await;
    let keys = home.keys("owner-home");
    let args = ["identity", "owner", "--keys", keys.to_str().unwrap()];
    run(&home, &args).await;
    reset_elsewhere(&home, "owner").await.encryption().recovery().enable().await.unwrap();

    // Act: this start, the script's answer to its exit 4, and the next start
    let first = home.run(&args, "").await;
    run(&home, &["forget", "owner", "--keys", keys.to_str().unwrap()]).await;
    let outs = [first, home.run(&args, "").await];

    // Assert: locked, and no unsigned device of theirs is left to hold back their phone's messages
    for out in &outs {
        assert_eq!(out.status.code(), Some(4), "{}", show(out));
    }
    assert_eq!(home_devices(&home, "owner").await, Vec::<String>::new());
    assert!(!keys.join("device-id").exists());
}

#[tokio::test(flavor = "multi_thread")]
async fn an_agent_started_over_keeps_what_its_home_device_knew() {
    // Arrange: Mercury's home device knows an old message's key; then its identity is reset elsewhere and locked
    let home = Home::start("home-device-agent").await;
    let room = history(&home, "Before the reset").await;
    let said = lines(&run(&home, &["read", "owner", &room, "--keys", home.keys("phone").to_str().unwrap()]).await);
    let event = said.last().unwrap()["event_id"].as_str().unwrap().to_owned();
    reset_elsewhere(&home, "mercury").await.encryption().recovery().enable().await.unwrap();
    let keys = home.keys("mercury");
    let args = ["identity", "mercury", "--keys", keys.to_str().unwrap()];

    // Act: as the home's script does it after exit 4
    assert_eq!(home.run(&args, "").await.status.code(), Some(4));
    run(&home, &[&args[..], &["--start-over"]].concat()).await;
    run(&home, &args).await;

    // Assert: the new backup has what the home device knew
    assert!(opens(&fresh(&home, "mercury").await, &room, &event).await);
}
