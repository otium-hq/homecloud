//! The test phone, otium-chat-phone, driven over its stdin and stdout the way the VM test drives it.
use std::path::Path;
use std::process::Stdio;
use std::time::Duration;

use serde_json::Value;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::{Child, ChildStdin, Command};
use tokio::sync::mpsc;

use super::Home;

pub struct Phone {
    _child: Child,
    stdin: ChildStdin,
    lines: mpsc::UnboundedReceiver<Value>,
    /// Every line so far, for assert messages
    pub seen: Vec<Value>,
}

impl Phone {
    /// The owner's phone, with its store in `store`, talking to Synapse at `url`
    pub async fn start(home: &Home, login: &str, store: &Path, url: &str) -> Phone {
        let password = std::fs::read_to_string(home.dir.join(login)).unwrap();
        let mut child = Command::new(env!("CARGO_BIN_EXE_otium-chat-phone"))
            .args([login, "--homeserver", url, "--store", store.to_str().unwrap()])
            .env("PHONE_PASSWORD", password.trim()).env("DOMAIN", super::DOMAIN)
            .stdin(Stdio::piped()).stdout(Stdio::piped()).kill_on_drop(true).spawn().unwrap();
        let (stdin, stdout) = (child.stdin.take().unwrap(), child.stdout.take().unwrap());
        let (tx, lines) = mpsc::unbounded_channel();
        tokio::spawn(async move {
            let mut out = BufReader::new(stdout).lines();
            while let Ok(Some(line)) = out.next_line().await {
                let _ = tx.send(serde_json::from_str(&line).unwrap_or(Value::String(line)));
            }
        });
        Phone { _child: child, stdin, lines, seen: Vec::new() }
    }

    pub async fn write(&mut self, line: &str) {
        self.stdin.write_all(format!("{line}\n").as_bytes()).await.unwrap();
    }

    /// The next line that matches, within `secs`; panics with every line seen so far
    pub async fn wait(&mut self, secs: u64, what: impl Fn(&Value) -> bool) -> Value {
        let until = tokio::time::Instant::now() + Duration::from_secs(secs);
        loop {
            match tokio::time::timeout_at(until, self.lines.recv()).await {
                Ok(Some(line)) => {
                    self.seen.push(line.clone());
                    if what(&line) {
                        return line;
                    }
                }
                _ => panic!("no such line within {secs}s; seen: {:#?}", self.seen),
            }
        }
    }
}
