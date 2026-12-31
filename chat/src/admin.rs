//! Synapse's admin API, with the admin login the home's script keeps in D/otium-server.auth.
use matrix_sdk::reqwest::{self, Method};
use serde_json::{Value, json};

use crate::{Args, Result};

pub struct Admin {
    http: reqwest::Client,
    url: String,
    token: String,
}

impl Admin {
    pub fn new(args: &Args) -> Result<Admin> {
        let file = args.dir.join("otium-server.auth");
        let header = std::fs::read_to_string(&file).map_err(|e| format!("{}: {e}", file.display()))?;
        let token = header.trim().strip_prefix("Authorization: Bearer ").ok_or("no admin token")?.to_owned();
        Ok(Admin { http: reqwest::Client::new(), url: args.homeserver.clone(), token })
    }

    async fn send(&self, token: Option<&str>, method: Method, path: &str, body: Option<Value>) -> Result<(u16, String)> {
        let mut req = self.http.request(method, format!("{}{path}", self.url)).bearer_auth(token.unwrap_or(&self.token));
        if let Some(body) = body {
            req = req.header("Content-Type", "application/json").body(body.to_string());
        }
        let res = req.send().await?;
        Ok((res.status().as_u16(), res.text().await?))
    }

    /// One call with this token or another's; an answer that isn't 2xx is an error
    pub async fn call(&self, token: Option<&str>, method: Method, path: &str, body: Option<Value>) -> Result<Value> {
        let (status, text) = self.send(token, method, path, body).await?;
        if !(200..300).contains(&status) {
            return Err(format!("{path}: {status} {text}").into());
        }
        Ok(serde_json::from_str(&text).unwrap_or(Value::Null))
    }

    /// One kind of the user's account data, read with their token; None if they have none
    pub async fn account_data(&self, token: &str, user: &str, kind: &str) -> Result<Option<Value>> {
        let path = format!("/_matrix/client/v3/user/{user}/account_data/{kind}");
        match self.send(Some(token), Method::GET, &path, None).await? {
            (404, _) => Ok(None),
            (200, text) => Ok(Some(serde_json::from_str(&text)?)),
            (status, text) => Err(format!("{path}: {status} {text}").into()),
        }
    }

    /// A token that acts as the user for five minutes, without a device of theirs
    pub async fn puppet(&self, user: &str) -> Result<String> {
        let until = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH)?.as_millis() + 300_000;
        let path = format!("/_synapse/admin/v1/users/{user}/login");
        let answer = self.call(None, Method::POST, &path, Some(json!({ "valid_until_ms": until }))).await?;
        Ok(answer["access_token"].as_str().ok_or("no access_token")?.to_owned())
    }

    /// The user's devices: (ID, name)
    pub async fn devices(&self, user: &str) -> Result<Vec<(String, String)>> {
        let answer = self.call(None, Method::GET, &format!("/_synapse/admin/v2/users/{user}/devices"), None).await?;
        let devices = answer["devices"].as_array().ok_or("no devices")?;
        Ok(devices.iter().map(|d| (d["device_id"].as_str().unwrap_or_default().to_owned(),
            d["display_name"].as_str().unwrap_or_default().to_owned())).collect())
    }

    pub async fn remove_device(&self, user: &str, id: &str) -> Result<()> {
        self.call(None, Method::DELETE, &format!("/_synapse/admin/v2/users/{user}/devices/{id}"), None).await?;
        Ok(())
    }
}
