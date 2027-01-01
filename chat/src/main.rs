//! otium-chat: the home's own Matrix client, for whatever needs encryption keys (readme.md). The home's script
//! keeps accounts, passwords, pictures and rooms; this program keeps the keys, and writes and reads.
//!
//! usage: otium-chat COMMAND LOGIN ... [--keys K] [--dir D] [--homeserver URL]
//!   identity LOGIN [--start-over]        the account's identity and key backup, locked with D/LOGIN
//!   new-phrase LOGIN                     locks them with D/LOGIN where D/LOGIN.old locked them
//!   say LOGIN ROOM                       stdin into the room
//!   notice LOGIN ROOM ID ENGLISH SPANISH once per ID, in the owner's language (--language-file F)
//!   read LOGIN ROOM [--limit N]          the room's last messages, one JSON line each
//!   new-device LOGIN --keys K --state S  after an unclean stop: a new device for OpenClaw, in K/openclaw-device.json
//!   missed LOGIN --keys K --started MS --ready MS --taken F --begun F   once the gateway is up after an unclean stop:
//!                                        asks again for what it didn't take or was answering, and doesn't go on with
//!   unread LOGIN --keys K   on a timer, for a week after: K's keys into the backup, and asks for what nobody can read
//!   forget LOGIN --keys K   a person's identity exit 4: K's device goes, on the server and in K. Never for an agent,
//!                           whose K carries its keys into the new backup after --start-over
//! --keys K keeps this device's keys in K; without it, the device lasts for this run only.
//! Exit: 0 done, 1 failed (try again), 2 wrong use, 4 the keys are locked with something the home doesn't have.
mod account;
mod admin;
mod device;
mod keys;
mod lock;
mod repair;
mod talk;
mod unread;

use std::path::PathBuf;
use std::process::ExitCode;
use std::time::Duration;

/// Some callers give up at 60 s, so this ends first, cleanly
const DEADLINE: Duration = Duration::from_secs(50);
const HOMESERVER: &str = "http://127.0.0.1:8008";
const DIR: &str = "/var/lib/otium/matrix";
/// Sign-up keeps what the newest phone speaks here; before the first phone there's none, and it's English
const LANGUAGE: &str = "/var/lib/signup/language";

pub type Error = Box<dyn std::error::Error + Send + Sync>;
pub type Result<T> = std::result::Result<T, Error>;

/// The keys are there, but nothing the home has opens them: exit 4
#[derive(Debug)]
pub struct Locked;

impl std::fmt::Display for Locked {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("the keys are locked with something the home doesn't have")
    }
}

impl std::error::Error for Locked {}

/// What the command line says.
pub struct Args {
    pub command: String,
    pub login: String,
    /// The command's own words after LOGIN
    pub words: Vec<String>,
    pub keys: Option<PathBuf>,
    pub dir: PathBuf,
    /// OpenClaw's state folder
    pub state: Option<PathBuf>,
    pub homeserver: String,
    pub start_over: bool,
    pub limit: usize,
    /// When the gateway started, in ms
    pub started: Option<u64>,
    /// When the gateway first answered, in ms
    pub ready: Option<u64>,
    /// Where OpenClaw notes each message it takes since its start, and whether it goes on with earlier ones
    pub taken: Option<PathBuf>,
    /// Those notes from before its start
    pub begun: Option<PathBuf>,
    pub language: PathBuf,
}

fn parse(mut args: impl Iterator<Item = String>) -> std::result::Result<Args, String> {
    let mut words = Vec::new();
    let (mut keys, mut dir, mut homeserver, mut start_over, mut limit) = (None, DIR.into(), HOMESERVER.into(), false, 20);
    let (mut language, mut state) = (PathBuf::from(LANGUAGE), None);
    let (mut started, mut ready, mut taken, mut begun) = (None, None, None, None);
    while let Some(arg) = args.next() {
        let mut value = || args.next().ok_or(format!("{arg} needs a value"));
        match arg.as_str() {
            "--keys" => keys = Some(PathBuf::from(value()?)),
            "--dir" => dir = PathBuf::from(value()?),
            "--state" => state = Some(PathBuf::from(value()?)),
            "--homeserver" => homeserver = value()?,
            "--limit" => limit = value()?.parse().map_err(|_| "--limit needs a number")?,
            "--language-file" => language = PathBuf::from(value()?),
            "--started" => started = Some(value()?.parse().map_err(|_| "--started needs ms")?),
            "--ready" => ready = Some(value()?.parse().map_err(|_| "--ready needs ms")?),
            "--taken" => taken = Some(PathBuf::from(value()?)),
            "--begun" => begun = Some(PathBuf::from(value()?)),
            "--start-over" => start_over = true,
            _ if arg.starts_with("--") => return Err(format!("unknown option {arg}")),
            _ => words.push(arg),
        }
    }
    if words.len() < 2 {
        return Err("usage: otium-chat COMMAND LOGIN ...".into());
    }
    let command = words.remove(0);
    let login = words.remove(0);
    let wanted = match command.as_str() {
        "identity" | "new-phrase" | "new-device" | "missed" | "unread" | "forget" => 0,
        "say" | "read" => 1,
        "notice" => 4,
        _ => return Err(format!("unknown command {command}")),
    };
    if words.len() != wanted {
        return Err(format!("{command} takes {wanted} words after LOGIN"));
    }
    if command == "new-device" && (keys.is_none() || state.is_none()) {
        return Err("new-device needs --keys and --state".into());
    }
    if command == "missed" && (keys.is_none() || started.is_none() || ready.is_none() || taken.is_none() || begun.is_none()) {
        return Err("missed needs --keys, --started, --ready, --taken and --begun".into());
    }
    if (command == "unread" || command == "forget") && keys.is_none() {
        return Err(format!("{command} needs --keys"));
    }
    Ok(Args { command, login, words, keys, dir, state, homeserver, start_over, limit, started, ready, taken, begun, language })
}

async fn run(args: Args) -> Result<()> {
    // Reason: one at a time per account, so two runs never share a device or send the same notice twice. No
    // blocking lock: the runtime waits for a thread stuck on it before it exits, past the deadline. Never emptied
    // either: the backup takes a file with a new time in D for a changed password
    let lock = std::fs::OpenOptions::new().write(true).create(true).truncate(false)
        .open(args.dir.join(format!("{}.lock", args.login)))?;
    loop {
        match lock.try_lock() {
            Ok(()) => break,
            Err(std::fs::TryLockError::WouldBlock) => tokio::time::sleep(Duration::from_millis(200)).await,
            Err(std::fs::TryLockError::Error(e)) => return Err(e.into()),
        }
    }
    match args.command.as_str() {
        "identity" => keys::identity(&args).await,
        "new-phrase" => keys::new_phrase(&args).await,
        "say" => talk::say(&args).await,
        "notice" => talk::notice(&args).await,
        "new-device" => repair::new_device(&args).await,
        "missed" => repair::missed(&args).await,
        "unread" => unread::unread(&args).await,
        "forget" => device::forget(&args).await,
        _ => talk::read(&args).await,
    }
}

#[tokio::main]
async fn main() -> ExitCode {
    let args = match parse(std::env::args().skip(1)) {
        Ok(args) => args,
        Err(e) => {
            eprintln!("{e}");
            return ExitCode::from(2);
        }
    };
    match tokio::time::timeout(DEADLINE, run(args)).await {
        Ok(Ok(())) => ExitCode::SUCCESS,
        Ok(Err(e)) if e.is::<Locked>() => {
            eprintln!("{e}");
            ExitCode::from(4)
        }
        Ok(Err(e)) => {
            eprintln!("failed: {e}");
            ExitCode::FAILURE
        }
        Err(_) => {
            eprintln!("failed: gave up after {}s", DEADLINE.as_secs());
            ExitCode::FAILURE
        }
    }
}
