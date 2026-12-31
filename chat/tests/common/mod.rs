//! A home for one test: a real Synapse (cfg.nix's image) in Docker, and the accounts' files in D as the home's
//! script lays them out: D/LOGIN is the password, D/otium-server.auth the admin's header. `run` calls otium-chat
//! the way the home does.
#![allow(dead_code)]
pub mod chat;
pub mod owner;
#[cfg(feature = "phone")] pub mod phone;

use std::path::{Path, PathBuf};
use std::process::{Output, Stdio};

use matrix_sdk::reqwest;
use serde_json::{Value, json};
use testcontainers::bollard::models::PortBinding;
use testcontainers::core::{ExecCommand, IntoContainerPort, Mount, WaitFor};
use testcontainers::runners::AsyncRunner;
use testcontainers::{ContainerAsync, GenericImage, ImageExt};
use tokio::io::AsyncWriteExt;
use tokio::process::Command;

pub const DOMAIN: &str = "example.org";
pub const ADMIN: &str = "otium-server";
const CONFIG: &str = r#"server_name: example.org
report_stats: false
# the home's Synapse names its public address, which its own programs must not follow
public_baseurl: https://matrix.example.org/
listeners:
  - { port: 8008, type: http, tls: false, bind_addresses: ["0.0.0.0"], resources: [{ names: [client] }] }
database: { name: sqlite3, args: { database: /tmp/homeserver.db } }
media_store_path: /tmp/media_store
signing_key_path: /tmp/signing.key
registration_shared_secret: test-only
enable_registration: false
federation_domain_whitelist: []
trusted_key_servers: []
# the home's numbers (server/synapse.nix): its own logins all come from one address
rc_login:
  address: { per_second: 1, burst_count: 20 }
  account: { per_second: 1, burst_count: 20 }
"#;

pub struct Home {
    pub synapse: ContainerAsync<GenericImage>,
    pub url: String,
    /// D, the accounts' files
    pub dir: PathBuf,
    root: PathBuf,
    http: reqwest::Client,
}

/// cfg.nix's Synapse (name, tag@digest), so the tests always run the home's version
fn synapse() -> (String, String) {
    let cfg = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../cfg.nix")).unwrap();
    let entry = &cfg[cfg.find("synapse = {").expect("cfg.nix has no synapse")..];
    let value = |key: &str| entry.split(&format!("{key} = \"")).nth(1).unwrap().split('"').next().unwrap().to_owned();
    (value("imageName"), format!("{}@{}", value("finalImageTag"), value("imageDigest")))
}

impl Drop for Home {
    fn drop(&mut self) {
        // Reason: each test's files would pile up in CI's reused target folder
        let _ = std::fs::remove_dir_all(&self.root);
    }
}

impl Home {
    /// Starts Synapse and makes the admin account the home's script uses.
    pub async fn start(name: &str) -> Home {
        let root = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!("{name}-{}", std::process::id()));
        let dir = root.join("matrix");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(root.join("homeserver.yaml"), CONFIG).unwrap();
        let (image, tag) = synapse();
        let synapse = GenericImage::new(image, tag)
            .with_exposed_port(8008.tcp())
            .with_wait_for(WaitFor::message_on_stderr("Synapse now listening on TCP port 8008"))
            .with_mount(Mount::bind_mount(root.join("homeserver.yaml").to_str().unwrap(), "/config/homeserver.yaml"))
            .with_env_var("SYNAPSE_CONFIG_PATH", "/config/homeserver.yaml")
            // Reason: CI runs on the tower, whose public address Docker's published ports would answer on
            .with_host_config_modifier(|host| {
                let local = PortBinding { host_ip: Some("127.0.0.1".into()), host_port: Some(String::new()) };
                host.publish_all_ports = Some(false);
                host.port_bindings = Some([("8008/tcp".to_owned(), Some(vec![local]))].into());
            })
            .start()
            .await
            .unwrap();
        let url = format!("http://127.0.0.1:{}", synapse.get_host_port_ipv4(8008).await.unwrap());
        let home = Home { synapse, url, dir, root, http: reqwest::Client::new() };
        home.register(ADMIN, true).await;
        let token = home.login(ADMIN).await;
        std::fs::write(home.dir.join(format!("{ADMIN}.auth")), format!("Authorization: Bearer {token}\n")).unwrap();
        home
    }

    /// Makes an account whose password is in D/LOGIN.
    pub async fn account(&self, login: &str) {
        self.register(login, false).await;
    }

    async fn register(&self, login: &str, admin: bool) {
        let password = format!("{login}-password-{}", std::process::id());
        std::fs::write(self.dir.join(login), &password).unwrap();
        let kind = if admin { "--admin" } else { "--no-admin" };
        let cmd = ["register_new_matrix_user", "-u", login, "-p", &password, kind, "-c", "/config/homeserver.yaml",
            "http://localhost:8008"];
        let mut done = self.synapse.exec(ExecCommand::new(cmd)).await.unwrap();
        let out = String::from_utf8_lossy(&done.stderr_to_vec().await.unwrap()).to_string();
        assert_eq!(done.exit_code().await.unwrap(), Some(0), "{out}");
    }

    /// A password login, as an app makes it: a device of its own.
    pub async fn login(&self, login: &str) -> String {
        let password = std::fs::read_to_string(self.dir.join(login)).unwrap();
        let body = json!({ "type": "m.login.password", "identifier": { "type": "m.id.user", "user": login }, "password": password });
        self.call(None, reqwest::Method::POST, "/_matrix/client/v3/login", Some(body)).await["access_token"]
            .as_str().unwrap().to_owned()
    }

    pub fn user(&self, login: &str) -> String {
        format!("@{login}:{DOMAIN}")
    }

    /// One client-server or admin call; panics unless Synapse answers 2xx.
    pub async fn call(&self, token: Option<&str>, method: reqwest::Method, path: &str, body: Option<Value>) -> Value {
        let mut req = self.http.request(method, format!("{}{path}", self.url));
        if let Some(token) = token {
            req = req.bearer_auth(token);
        }
        if let Some(body) = body {
            req = req.header("Content-Type", "application/json").body(body.to_string());
        }
        let res = req.send().await.unwrap();
        let status = res.status();
        let text = res.text().await.unwrap();
        assert!(status.is_success(), "{path}: {status} {text}");
        serde_json::from_str(&text).unwrap_or(Value::Null)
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

    /// A key folder for a lasting device.
    pub fn keys(&self, name: &str) -> PathBuf {
        self.root.join("keys").join(name)
    }

    /// Runs otium-chat with D and this Synapse, stdin as given.
    pub async fn run(&self, args: &[&str], stdin: &str) -> Output {
        let mut child = self.command(args).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped())
            .spawn().unwrap();
        child.stdin.take().unwrap().write_all(stdin.as_bytes()).await.unwrap();
        child.wait_with_output().await.unwrap()
    }

    pub fn command(&self, args: &[&str]) -> Command {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_otium-chat"));
        cmd.args(args).args(["--dir", self.dir.to_str().unwrap(), "--homeserver", &self.url]).env("DOMAIN", DOMAIN);
        cmd.kill_on_drop(true);
        cmd
    }
}

/// Exit status and the output, for assert messages.
pub fn show(out: &Output) -> String {
    format!("exit {:?}\nstdout: {}\nstderr: {}", out.status.code(), String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr))
}

/// `read`'s JSON lines.
pub fn lines(out: &Output) -> Vec<Value> {
    String::from_utf8_lossy(&out.stdout).lines().map(|l| serde_json::from_str(l).unwrap()).collect()
}
