//! The account's identity, key backup and secret storage, locked with its phrase D/LOGIN. D/LOGIN.recovery keeps
//! the same key as a recovery key, for when D/LOGIN has moved on without the storage.
use matrix_sdk::encryption::CrossSigningResetAuthType;
use matrix_sdk::ruma::api::client::uiaa::{MatrixUserIdentifier, UserIdentifier};
use matrix_sdk_crypto::secret_storage::SecretStorageKey;

use crate::device::{self, Device};
use crate::lock::{self, Look};
use crate::{Args, Locked, Result, account, talk};

/// Set up began and isn't done: the next run starts it over
const BEGUN: &str = ".identity-begun";

/// Opens the identity, or sets it up where there's none yet or nobody has a recovery key for it. With --keys, K's device
/// joins it.
pub async fn identity(args: &Args) -> Result<()> {
    if args.start_over {
        return set_up(args).await;
    }
    let look = lock::look(args).await?;
    // Reason: what opens comes before the mark, so a run cut off after set up only clears the mark
    match look.master.is_some().then(|| unlock(args, &look)) {
        Some(Ok(input)) => {
            account::remove(args, BEGUN)?;
            let other_backup = look.opens(&input).is_some_and(|key| look.other_backup(&key));
            if args.keys.is_some() || other_backup {
                let device = device::open(args).await?;
                if other_backup {
                    // Reason: this deletes every backup. The home's had seconds to live and is empty, and the app sends its keys again
                    device.client.encryption().recovery().recover_and_fix_backup(&input).await?;
                }
                join(&device, &input).await?;
                // Reason: what came for K while it wasn't running goes into the backup, for the account's next device
                talk::catch_up(&device).await?;
                talk::done(device).await?;
            }
            Ok(())
        }
        Some(Err(e)) if !e.is::<Locked>() || (look.recovery && account::read(args, BEGUN)?.is_none()) => {
            if e.is::<Locked>() {
                device::forget(args).await?;
            }
            Err(e)
        }
        _ => set_up(args).await,
    }
}

/// Locks the storage with D/LOGIN where D/LOGIN.old or the recovery key opened it. Never a new identity.
pub async fn new_phrase(args: &Args) -> Result<()> {
    let phrase = account::password(args)?;
    let mut look = lock::look(args).await?;
    if look.opens(&phrase).is_none() {
        let old = [account::read(args, ".old")?, account::read(args, ".recovery")?].into_iter().flatten();
        let Some(old) = old.into_iter().find(|old| look.opens(old).is_some()) else {
            account::remove(args, ".old")?;
            // Reason: nothing set up yet, a set up cut off, or keys without a recovery key: identity sets it up with the
            // new password anyway
            let unset = look.master.is_none() || !look.recovery || account::read(args, BEGUN)?.is_some();
            return if unset { Ok(()) } else { Err(Locked.into()) };
        };
        let device = device::open(args).await?;
        device.client.encryption().recovery().recover_and_reset(&old).with_passphrase(&phrase).await?;
        device.close().await?;
        look = lock::look(args).await?;
    }
    keep_recovery(args, &look.opens(&phrase).ok_or("the new password doesn't open the keys")?)?;
    account::remove(args, ".old")
}

/// D/LOGIN.recovery opens the account's keys, brought up to date from D/LOGIN or D/LOGIN.old if needed. Locked
/// only when Synapse answered and nothing the home has opens them, or there are none yet
pub async fn recovery(args: &Args) -> Result<()> {
    let look = lock::look(args).await?;
    if look.master.is_none() {
        return Err(Locked.into());
    }
    let input = unlock(args, &look)?;
    keep_recovery(args, &look.opens(&input).ok_or("the keys opened, then didn't")?)
}

/// A device ready to write and read: it has joined the identity, if the account has one
pub async fn ready(args: &Args) -> Result<Device> {
    let device = device::open(args).await?;
    if !joined(&device).await {
        let look = lock::look(args).await?;
        if look.master.is_some() {
            join(&device, &unlock(args, &look)?).await?;
        }
    }
    Ok(device)
}

/// What opens the storage: D/LOGIN, then D/LOGIN.old (a new-phrase not yet through), then the recovery key. A
/// D/LOGIN that opens keeps D/LOGIN.recovery up to date.
fn unlock(args: &Args, look: &Look) -> Result<String> {
    let phrase = account::password(args)?;
    if let Some(key) = look.opens(&phrase) {
        keep_recovery(args, &key)?;
        return Ok(phrase);
    }
    let others = [account::read(args, ".old")?, account::read(args, ".recovery")?].into_iter().flatten();
    others.into_iter().find(|other| look.opens(other).is_some()).ok_or_else(|| Locked.into())
}

fn keep_recovery(args: &Args, key: &SecretStorageKey) -> Result<()> {
    let recovery = key.to_base58();
    if account::read(args, ".recovery")?.as_ref() != Some(&recovery) {
        account::write(args, ".recovery", &recovery)?;
    }
    Ok(())
}

async fn joined(device: &Device) -> bool {
    let encryption = device.client.encryption();
    encryption.cross_signing_status().await.is_some_and(|s| s.is_complete()) && encryption.backups().are_enabled().await
}

/// The device takes the identity's keys and the backup's from the storage, which also verifies it
async fn join(device: &Device, input: &str) -> Result<()> {
    if !joined(device).await {
        device.client.encryption().recovery().recover(input).await?;
    }
    Ok(())
}

/// A new identity, backup and storage locked with D/LOGIN. The mark goes first, so a run cut off anywhere leaves
/// it, and the next run starts over rather than taking a half-made identity for the owner's.
async fn set_up(args: &Args) -> Result<()> {
    account::write(args, BEGUN, "")?;
    let device = device::open(args).await?;
    let phrase = account::password(args)?;
    let recovery = device.client.encryption().recovery();
    if let Some(handle) = recovery.reset_identity().await? {
        let CrossSigningResetAuthType::Uiaa(uiaa) = handle.auth_type() else { return Err("no password sign-in".into()) };
        let who = UserIdentifier::Matrix(MatrixUserIdentifier::new(account::user(args)?));
        handle.reset(uiaa.as_password_auth_data(who, phrase.clone())).await?;
    }
    let key = recovery.enable().with_passphrase(&phrase).await?;
    account::write(args, ".recovery", &key)?;
    // Reason: an app that started meanwhile can have put a backup of its own on top (Look::other_backup)
    recovery.recover_and_fix_backup(&phrase).await?;
    account::remove(args, BEGUN)?;
    device.close().await
}
