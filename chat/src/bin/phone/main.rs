//! otium-chat-phone: a test phone that syncs and sends the way Element X does: matrix-sdk-ui's sync service with
//! sliding sync and offline mode, and every send queue back on 500 ms after the sync runs again (element-x-android's
//! SendQueues). For the tests that cut the server or shut its front door; never part of the home.
//!
//! usage: otium-chat-phone LOGIN --homeserver URL --store DIR [--ca FILE], the password in PHONE_PASSWORD
//!   stdin, a line each: ROOM TEXT, into the room's send queue, or --no-key ROOM TEXT, a message whose key nobody
//!   gets. !shut takes it offline ({"kind":"shut"}): no sync, and the queue keeps what's written. !open MS brings it
//!   back: the queue sends at once, the sync starts MS after it's through ({"kind":"syncing"}). !file ROOM NAME TEXT
//!   sends a text file at once, around the queue. The end of stdin doesn't end it.
//!   stdout, a JSON line each: {"kind":"ready","device"} once signed in and verified with the password;
//!   {"kind":"queued"|"sent"|"send-error","room","txn"} for its own, "sent" with the event_id;
//!   {"kind":"message","room","event_id","sender","ts","body","in_reply_to"}, or "undecryptable": true instead of
//!   the body, printed again once it opens.
// Reason: matrix-sdk's futures nest deeper than the default; matrix-sdk and matrix-sdk-ui set the same
#![recursion_limit = "256"]

mod queue;
mod show;

use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use matrix_sdk::Client;
use matrix_sdk::authentication::matrix::MatrixSession;
use matrix_sdk::encryption::{BackupDownloadStrategy, EncryptionSettings};
use matrix_sdk::store::RoomLoadSettings;
use matrix_sdk_crypto::CollectStrategy;
use matrix_sdk_ui::sync_service::SyncService;
use serde_json::json;

pub type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;

struct Args {
    login: String,
    homeserver: String,
    store: PathBuf,
    ca: Option<PathBuf>,
}

fn parse() -> Result<Args> {
    let mut words = std::env::args().skip(1);
    let login = words.next().ok_or("usage: otium-chat-phone LOGIN --homeserver URL --store DIR [--ca FILE]")?;
    let (mut homeserver, mut store, mut ca) = (None, None, None);
    while let Some(flag) = words.next() {
        let value = words.next().ok_or(format!("{flag} needs a value"))?;
        match flag.as_str() {
            "--homeserver" => homeserver = Some(value),
            "--store" => store = Some(PathBuf::from(value)),
            "--ca" => ca = Some(PathBuf::from(value)),
            _ => return Err(format!("unknown option {flag}").into()),
        }
    }
    Ok(Args { login, homeserver: homeserver.ok_or("needs --homeserver")?, store: store.ok_or("needs --store")?, ca })
}

/// The phone's last session from its store, or a new sign-in
async fn sign_in(args: &Args, password: &str) -> Result<Client> {
    // Reason: what matrix-sdk-ffi's client builder gives Element X
    let settings = EncryptionSettings { backup_download_strategy: BackupDownloadStrategy::AfterDecryptionFailure,
        ..Default::default() };
    let mut builder = Client::builder().homeserver_url(&args.homeserver).respect_login_well_known(false)
        .sqlite_store(&args.store, None).with_encryption_settings(settings)
        // Reason: Element X's default while its "only signed devices" flag is off
        .with_room_key_recipient_strategy(CollectStrategy::ErrorOnVerifiedUserProblem);
    if let Some(ca) = &args.ca {
        builder = builder.add_root_certificates(vec![matrix_sdk::reqwest::Certificate::from_pem(&std::fs::read(ca)?)?]);
    }
    let client = builder.build().await?;
    let file = args.store.join("session.json");
    if let Ok(text) = std::fs::read_to_string(&file) {
        let session: MatrixSession = serde_json::from_str(&text)?;
        client.matrix_auth().restore_session(session, RoomLoadSettings::default()).await?;
    } else {
        client.matrix_auth().login_username(&args.login, password).initial_device_display_name("Element X").send().await?;
        std::fs::write(&file, serde_json::to_string(&client.matrix_auth().session().ok_or("no session")?)?)?;
    }
    Ok(client)
}

/// The owner opens their keys with the home's password, which also verifies the phone
async fn verify(client: &Client, password: &str) -> Result<()> {
    client.encryption().wait_for_e2ee_initialization_tasks().await;
    for _ in 0..30 {
        if client.encryption().cross_signing_status().await.is_some_and(|s| s.is_complete()) {
            return Ok(());
        }
        // Reason: right after sign-in the sync may not have sent the device's keys up yet
        if let Err(e) = client.encryption().recovery().recover(password).await {
            eprintln!("recover: {e}");
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
    Err("the password didn't open the keys".into())
}

#[tokio::main]
async fn main() -> Result<()> {
    let args = parse()?;
    let password = std::env::var("PHONE_PASSWORD").map_err(|_| "PHONE_PASSWORD isn't set")?;
    std::fs::create_dir_all(&args.store)?;
    let client = sign_in(&args, &password).await?;
    let sync = Arc::new(SyncService::builder(client.clone()).with_share_pos(true).with_offline_mode().build().await?);
    sync.start().await;
    tokio::spawn(queue::requeue(client.clone(), sync.clone()));
    tokio::spawn(queue::report(client.clone()));
    verify(&client, &password).await?;
    println!("{}", json!({ "kind": "ready", "device": client.device_id() }));
    queue::read_stdin(client.clone(), sync.clone());
    show::watch(client, sync).await
}
