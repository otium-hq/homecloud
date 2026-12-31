//! Synapse's API as the home's script and the tests call it: logins, chats, and the admin's calls.
use std::time::Duration;

use matrix_sdk::reqwest;
use serde_json::{Value, json};

use super::{ADMIN, Home};

impl Home {
    /// A password login, as an app makes it: a device of its own.
    pub async fn login(&self, login: &str) -> String {
        let password = std::fs::read_to_string(self.dir.join(login)).unwrap();
        let body = json!({ "type": "m.login.password", "identifier": { "type": "m.id.user", "user": login }, "password": password });
        self.call(None, reqwest::Method::POST, "/_matrix/client/v3/login", Some(body)).await["access_token"]
            .as_str().unwrap().to_owned()
    }

    /// One client-server or admin call. Waits out Synapse's rate limit as an app does, then panics unless Synapse
    /// answers 2xx.
    pub async fn call(&self, token: Option<&str>, method: reqwest::Method, path: &str, body: Option<Value>) -> Value {
        loop {
            let mut req = self.http.request(method.clone(), format!("{}{path}", self.url));
            if let Some(token) = token {
                req = req.bearer_auth(token);
            }
            if let Some(body) = &body {
                req = req.header("Content-Type", "application/json").body(body.to_string());
            }
            let res = req.send().await.unwrap();
            let (status, text) = (res.status(), res.text().await.unwrap());
            let answer = serde_json::from_str(&text).unwrap_or(Value::Null);
            if status == reqwest::StatusCode::TOO_MANY_REQUESTS {
                tokio::time::sleep(Duration::from_millis(answer["retry_after_ms"].as_u64().unwrap_or(1000))).await;
                continue;
            }
            assert!(status.is_success(), "{path}: {status} {text}");
            return answer;
        }
    }

    /// The admin's token, from the file the home's script keeps.
    pub fn admin_token(&self) -> String {
        let auth = std::fs::read_to_string(self.dir.join(format!("{ADMIN}.auth"))).unwrap();
        auth.trim().trim_start_matches("Authorization: Bearer ").to_owned()
    }

    /// Acts as someone for five minutes without a device of theirs, as the home's script does.
    pub async fn puppet(&self, login: &str) -> String {
        let path = format!("/_synapse/admin/v1/users/{}/login", self.user(login));
        let until = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_millis() + 300_000;
        let admin = self.admin_token();
        let token = self.call(Some(&admin), reqwest::Method::POST, &path, Some(json!({ "valid_until_ms": until }))).await;
        token["access_token"].as_str().unwrap().to_owned()
    }

    /// A chat between two accounts, made by `from` as the home's script does; encrypted from the start or not.
    pub async fn room(&self, from: &str, to: &str, encrypted: bool) -> String {
        let token = self.puppet(from).await;
        let mut body = json!({ "preset": "trusted_private_chat", "is_direct": true, "invite": [self.user(to)] });
        if encrypted {
            body["initial_state"] =
                json!([{ "type": "m.room.encryption", "state_key": "", "content": { "algorithm": "m.megolm.v1.aes-sha2" } }]);
        }
        let room = self.call(Some(&token), reqwest::Method::POST, "/_matrix/client/v3/createRoom", Some(body)).await;
        let room = room["room_id"].as_str().unwrap().to_owned();
        let joiner = self.puppet(to).await;
        self.call(Some(&joiner), reqwest::Method::POST, &format!("/_matrix/client/v3/join/{room}"), Some(json!({}))).await;
        room
    }
}
