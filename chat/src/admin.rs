//! Synapse's admin API, with the admin login the home's script keeps in D/otium-server.auth.
use matrix_sdk::reqwest::{self, Method};
use serde_json::{Value, json};

use crate::{Args, Result};

/// One of the user's devices
pub struct Known {
    pub id: String,
    pub name: String,
    /// When it last made a request, in ms; Synapse keeps this to within two minutes
    pub last_seen: Option<u64>,
}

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

    /// One kind of the user's account data, read with their token
    pub async fn account_data(&self, token: &str, user: &str, kind: &str) -> Result<Option<Value>> {
        self.find(token, &format!("/_matrix/client/v3/user/{user}/account_data/{kind}")).await
    }

    /// The key backup in use, the newest the server has, read with the user's token
    pub async fn backup(&self, token: &str) -> Result<Option<Value>> {
        self.find(token, "/_matrix/client/v3/room_keys/version").await
    }

    /// None only if Synapse says that there is none
    async fn find(&self, token: &str, path: &str) -> Result<Option<Value>> {
        match self.send(Some(token), Method::GET, path, None).await? {
            (404, text) if serde_json::from_str::<Value>(&text).is_ok_and(|e| e["errcode"] == "M_NOT_FOUND") => Ok(None),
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

    pub async fn devices(&self, user: &str) -> Result<Vec<Known>> {
        let answer = self.call(None, Method::GET, &format!("/_synapse/admin/v2/users/{user}/devices"), None).await?;
        let devices = answer["devices"].as_array().ok_or("no devices")?;
        Ok(devices.iter().map(|d| Known {
            id: d["device_id"].as_str().unwrap_or_default().to_owned(),
            name: d["display_name"].as_str().unwrap_or_default().to_owned(),
            last_seen: d["last_seen_ts"].as_u64(),
        }).collect())
    }

    /// A password login as a new device with this name: (token, device ID). Only the login: the device's keys are
    /// up to whoever takes the token
    pub async fn login(&self, user: &str, password: &str, name: &str) -> Result<(String, String)> {
        let body = json!({ "type": "m.login.password", "identifier": { "type": "m.id.user", "user": user },
            "password": password, "initial_device_display_name": name });
        let res = self.http.post(format!("{}/_matrix/client/v3/login", self.url))
            .header("Content-Type", "application/json").body(body.to_string()).send().await?;
        let (status, text) = (res.status().as_u16(), res.text().await?);
        if status != 200 {
            return Err(format!("login: {status} {text}").into());
        }
        let answer: Value = serde_json::from_str(&text)?;
        let field = |key: &str| answer[key].as_str().map(str::to_owned).ok_or(format!("login: no {key}"));
        Ok((field("access_token")?, field("device_id")?))
    }

    pub async fn remove_device(&self, user: &str, id: &str) -> Result<()> {
        self.call(None, Method::DELETE, &format!("/_synapse/admin/v2/users/{user}/devices/{id}"), None).await?;
        Ok(())
    }
}
