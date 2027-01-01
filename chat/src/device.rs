//! This program's device, named so the home can tell it from a person's. With --keys K it lasts ("OTIUM home"):
//! its keys and session stay in K. Without, it lives for one run ("OTIUM home, once") and is removed at the end.
use std::path::Path;

use matrix_sdk::Client;
use matrix_sdk::authentication::matrix::MatrixSession;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::encryption::{BackupDownloadStrategy, EncryptionSettings};
use matrix_sdk::ruma::DeviceId;
use matrix_sdk::ruma::api::error::ErrorKind;
use matrix_sdk::store::RoomLoadSettings;

use crate::admin::Admin;
use crate::{Args, Result, account};

pub const NAME: &str = "OTIUM home";
pub const ONCE: &str = "OTIUM home, once";
const SESSION: &str = "session.json";
const DEVICE_ID: &str = "device-id";

pub struct Device {
    pub client: Client,
    lasting: bool,
}

fn builder(args: &Args) -> matrix_sdk::ClientBuilder {
    let settings = EncryptionSettings {
        backup_download_strategy: BackupDownloadStrategy::AfterDecryptionFailure,
        ..Default::default()
    };
    // Reason: a login's answer names Synapse's public address, which a shut front door or a router without
    // loopback keeps the home's own programs from
    Client::builder().homeserver_url(&args.homeserver).respect_login_well_known(false)
        .with_encryption_settings(settings)
}

/// The device of the last run if K has one the server still knows, else a new one
pub async fn open(args: &Args) -> Result<Device> {
    let Some(keys) = &args.keys else {
        let client = builder(args).build().await?;
        sign_in(args, &client, &DeviceId::new(), false).await?;
        return Ok(Device { client, lasting: false });
    };
    std::fs::create_dir_all(keys)?;
    if let Some(client) = restore(args, keys).await? {
        return lasting(keys, client);
    }
    // Reason: a store of another device can't take a new one, so it goes before the new device starts
    clear(keys)?;
    let client = builder(args).sqlite_store(keys, None).build().await?;
    sign_in(args, &client, &DeviceId::new(), true).await?;
    let session = client.matrix_auth().session().ok_or("no session after signing in")?;
    account::write_safely(&keys.join(SESSION), &serde_json::to_string(&session)?)?;
    lasting(keys, client)
}

/// Removes K's lasting device, on the server and in K. Reason: a device the owner's identity can't sign stays
/// unsigned, and Element X holds back their messages while they have one
pub async fn forget(args: &Args) -> Result<()> {
    let Some(keys) = &args.keys else { unreachable!("parse wants --keys") };
    let Ok(text) = std::fs::read_to_string(keys.join(SESSION)) else { return Ok(()) };
    let session: MatrixSession = serde_json::from_str(&text)?;
    Admin::new(args)?.remove_device(&account::user(args)?, session.meta.device_id.as_str()).await?;
    clear(keys)
}

/// K without a device: its stores, session and id go
fn clear(keys: &Path) -> Result<()> {
    for entry in std::fs::read_dir(keys)? {
        let (entry, files) = (entry?, [SESSION, DEVICE_ID]);
        let name = entry.file_name().to_string_lossy().into_owned();
        if name.starts_with("matrix-sdk-") || files.contains(&name.as_str()) {
            std::fs::remove_file(entry.path())?;
        }
    }
    Ok(())
}

/// Writes the device's id to K/device-id. Reason: the home's script keeps this device by its id when a new password
/// signs out the rest; never by its name, which any device can take
fn lasting(keys: &Path, client: Client) -> Result<Device> {
    let id = format!("{}\n", client.device_id().ok_or("no device id")?);
    if std::fs::read_to_string(keys.join(DEVICE_ID)).ok().as_ref() != Some(&id) {
        account::write_safely(&keys.join(DEVICE_ID), &id)?;
    }
    Ok(Device { client, lasting: true })
}

async fn restore(args: &Args, keys: &Path) -> Result<Option<Client>> {
    let Ok(text) = std::fs::read_to_string(keys.join(SESSION)) else { return Ok(None) };
    let session: MatrixSession = serde_json::from_str(&text)?;
    let client = builder(args).sqlite_store(keys, None).build().await?;
    client.matrix_auth().restore_session(session, RoomLoadSettings::default()).await?;
    match client.whoami().await {
        Ok(_) => Ok(Some(client)),
        // Reason: signed out on the server, by a new password say: its keys are of no more use
        Err(e) if matches!(e.client_api_error_kind(), Some(ErrorKind::UnknownToken { .. })) => Ok(None),
        Err(e) => Err(e.into()),
    }
}

/// Signs in as a new device. It removes the one-run devices a cut left behind and, if it lasts, its old self
async fn sign_in(args: &Args, client: &Client, id: &DeviceId, lasting: bool) -> Result<()> {
    let user = account::user(args)?;
    let name = if lasting { NAME } else { ONCE };
    client.matrix_auth().login_username(&user, &account::password(args)?).device_id(id.as_str())
        .initial_device_display_name(name).send().await?;
    // Reason: a sync sends the device's keys up; others can't write to a device whose keys they don't have
    client.sync_once(SyncSettings::default()).await?;
    let admin = Admin::new(args)?;
    for other in admin.devices(&user).await? {
        if (other.name == ONCE || lasting && other.name == NAME) && other.id != id.as_str() {
            admin.remove_device(&user, &other.id).await?;
        }
    }
    Ok(())
}

impl Device {
    /// Removes a one-run device; a lasting one stays
    pub async fn close(self) -> Result<()> {
        if !self.lasting {
            self.client.matrix_auth().logout().await?;
        }
        Ok(())
    }
}
