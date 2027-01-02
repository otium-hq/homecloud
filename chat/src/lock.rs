//! A look at the account's keys without a device of its own: what locks its secret storage, and whether the master
//! key kept there is the one the server shows. Only a key that provably doesn't open counts as locked.
use matrix_sdk::encryption::vodozemac::Ed25519SecretKey;
use matrix_sdk::reqwest::Method;
use matrix_sdk::ruma::events::EventContentFromType;
use matrix_sdk::ruma::events::secret::request::SecretName;
use matrix_sdk::ruma::events::secret_storage::key::SecretStorageKeyEventContent;
use matrix_sdk_crypto::secret_storage::{AesHmacSha2EncryptedData, SecretStorageKey};
use serde_json::{Value, json};

use crate::admin::Admin;
use crate::{Args, Result, account};

pub struct Look {
    /// The server's cross-signing master key for the account
    pub master: Option<String>,
    /// The account has a recovery key, the home's or one of their own. Without one, its keys are only in the app that
    /// made them: Element X does that by itself when it finds none
    pub recovery: bool,
    /// The default key's description, and the master key it locks
    storage: Option<(SecretStorageKeyEventContent, AesHmacSha2EncryptedData)>,
}

pub async fn look(args: &Args) -> Result<Look> {
    let (admin, user) = (Admin::new(args)?, account::user(args)?);
    let token = admin.puppet(&user).await?;
    let body = json!({ "device_keys": { &user: [] } });
    let keys = admin.call(Some(&token), Method::POST, "/_matrix/client/v3/keys/query", Some(body)).await?;
    let master = keys["master_keys"][&user]["keys"].as_object().and_then(|k| k.values().next());
    let master = master.and_then(Value::as_str).map(str::to_owned);
    let default = admin.account_data(&token, &user, "m.secret_storage.default_key").await?;
    // Reason: a reset leaves the default key empty, since account data can't be deleted
    let Some(id) = default.as_ref().and_then(|d| d["key"].as_str()) else {
        return Ok(Look { master, recovery: false, storage: None });
    };
    let kind = format!("m.secret_storage.key.{id}");
    let key = admin.account_data(&token, &user, &kind).await?;
    let secret = admin.account_data(&token, &user, "m.cross_signing.master").await?;
    let secret = secret.map(|s| s["encrypted"][id].clone()).filter(|s| !s.is_null());
    let (Some(key), Some(secret)) = (key, secret) else {
        return Ok(Look { master, recovery: true, storage: None });
    };
    let key = SecretStorageKeyEventContent::from_parts(&kind, &serde_json::value::to_raw_value(&key)?)?;
    Ok(Look { master, recovery: true, storage: Some((key, serde_json::from_value(secret)?)) })
}

impl Look {
    /// The key `input` (phrase or recovery key) gives, if it opens the storage and the master key there is the
    /// server's; an owner's own key, or an identity reset elsewhere, gives None
    pub fn opens(&self, input: &str) -> Option<SecretStorageKey> {
        let (content, secret) = self.storage.as_ref()?;
        let key = SecretStorageKey::from_account_data(input, content.clone()).ok()?;
        let seed = key.decrypt(secret, &SecretName::CrossSigningMasterKey).ok()?;
        let public = Ed25519SecretKey::from_base64(std::str::from_utf8(&seed).ok()?).ok()?.public_key().to_base64();
        (self.master.as_ref() == Some(&public)).then_some(key)
    }
}
