//! otium-chat-phone: a test phone that syncs and sends the way Element X does: matrix-sdk-ui's sync service with
//! sliding sync and offline mode, and every send queue back on 500 ms after the sync runs again (element-x-android's
//! SendQueues). For the tests that cut the server or shut its front door; never part of the home.
//!
//! usage: otium-chat-phone LOGIN --homeserver URL --store DIR [--ca FILE], the password in PHONE_PASSWORD
//!   stdin, a line each: ROOM TEXT, into the room's send queue. The end of stdin doesn't end it.
//!   stdout, a JSON line each: {"kind":"ready","device"} once signed in and verified with the password;
//!   {"kind":"queued"|"sent"|"send-error","room","txn"} for its own, "sent" with the event_id;
//!   {"kind":"message","room","event_id","sender","ts","body","in_reply_to"}, or "undecryptable": true instead of
//!   the body, printed again once it opens.
// Reason: matrix-sdk's futures nest deeper than the default; matrix-sdk and matrix-sdk-ui set the same
#![recursion_limit = "256"]

mod show;

use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use matrix_sdk::authentication::matrix::MatrixSession;
use matrix_sdk::ruma::events::room::message::RoomMessageEventContent;
use matrix_sdk::ruma::RoomId;
use matrix_sdk::send_queue::RoomSendQueueUpdate;
use matrix_sdk::store::RoomLoadSettings;
use matrix_sdk::{Client, Room};
use matrix_sdk_crypto::CollectStrategy;
use matrix_sdk_ui::sync_service::{State, SyncService};
use serde_json::json;
use tokio::sync::broadcast::error::RecvError;

pub type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;

/// element-x-android's SEND_QUEUES_RETRY_DELAY_MILLIS
const REQUEUE_AFTER: Duration = Duration::from_millis(500);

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
    let mut builder = Client::builder().homeserver_url(&args.homeserver).respect_login_well_known(false)
        .sqlite_store(&args.store, None)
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

/// element-x-android's SendQueues: every queue back on once the sync state or a stopped queue has been quiet for
/// 500 ms, if the sync runs
async fn requeue(client: Client, sync: Arc<SyncService>) {
    let (mut state, mut errors) = (sync.state(), client.send_queue().subscribe_errors());
    let mut pending = true;
    loop {
        let changed = tokio::time::timeout(REQUEUE_AFTER, async {
            tokio::select! {
                s = state.next() => s.is_some(),
                e = errors.recv() => !matches!(e, Err(RecvError::Closed)),
            }
        });
        match changed.await {
            Ok(true) => pending = true,
            Ok(false) => return,
            Err(_) if pending && matches!(state.get(), State::Running) => {
                client.send_queue().set_enabled(true).await;
                pending = false;
            }
            Err(_) => {}
        }
    }
}

async fn report_queue(client: Client) {
    let mut updates = client.send_queue().subscribe();
    loop {
        let update = match updates.recv().await {
            Ok(update) => update,
            Err(RecvError::Lagged(_)) => continue,
            Err(RecvError::Closed) => return,
        };
        let room = update.room_id.to_string();
        let line = match update.update {
            RoomSendQueueUpdate::NewLocalEvent(echo) => json!({ "kind": "queued", "room": room, "txn": echo.transaction_id }),
            RoomSendQueueUpdate::SentEvent { transaction_id, event_id } =>
                json!({ "kind": "sent", "room": room, "txn": transaction_id, "event_id": event_id }),
            RoomSendQueueUpdate::SendError { transaction_id, is_recoverable, .. } =>
                json!({ "kind": "send-error", "room": room, "txn": transaction_id, "recoverable": is_recoverable }),
            _ => continue,
        };
        println!("{line}");
    }
}

/// Stdin's lines into their rooms' send queues; the end of stdin ends only this
fn read_stdin(client: Client) {
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<String>();
    std::thread::spawn(move || std::io::stdin().lines().map_while(std::io::Result::ok).try_for_each(|l| tx.send(l)));
    tokio::spawn(async move {
        while let Some(line) = rx.recv().await {
            if let Err(e) = send(&client, &line).await {
                eprintln!("{line}: {e}");
            }
        }
    });
}

async fn send(client: &Client, line: &str) -> Result<()> {
    let (room, text) = line.split_once(' ').ok_or("expected ROOM TEXT")?;
    let room = known(client, &RoomId::parse(room)?).await?;
    room.send_queue().send(RoomMessageEventContent::text_plain(text).into()).await?;
    Ok(())
}

/// The room once the sync has brought it
async fn known(client: &Client, id: &RoomId) -> Result<Room> {
    for _ in 0..60 {
        if let Some(room) = client.get_room(id) {
            return Ok(room);
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
    Err(format!("not in {id}").into())
}

#[tokio::main]
async fn main() -> Result<()> {
    let args = parse()?;
    let password = std::env::var("PHONE_PASSWORD").map_err(|_| "PHONE_PASSWORD isn't set")?;
    std::fs::create_dir_all(&args.store)?;
    let client = sign_in(&args, &password).await?;
    let sync = Arc::new(SyncService::builder(client.clone()).with_share_pos(true).with_offline_mode().build().await?);
    sync.start().await;
    tokio::spawn(requeue(client.clone(), sync.clone()));
    tokio::spawn(report_queue(client.clone()));
    verify(&client, &password).await?;
    println!("{}", json!({ "kind": "ready", "device": client.device_id() }));
    read_stdin(client.clone());
    show::watch(client, sync).await
}
