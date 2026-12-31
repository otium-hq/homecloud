//! The account's files in D, beside the password the home's script keeps there.
use std::fs;
use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};

use crate::{Args, Result};

/// D/LOGIN plus an ending, such as ".recovery"
pub fn path(args: &Args, ending: &str) -> PathBuf {
    args.dir.join(format!("{}{ending}", args.login))
}

/// A file's one line, without its newline; None if it's missing
pub fn read(args: &Args, ending: &str) -> Result<Option<String>> {
    match fs::read_to_string(path(args, ending)) {
        Ok(text) => Ok(Some(text.trim_end_matches('\n').to_owned())),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.into()),
    }
}

/// D/LOGIN: the account's password, which is also the phrase that locks its keys
pub fn password(args: &Args) -> Result<String> {
    read(args, "")?.ok_or_else(|| format!("{} is missing", path(args, "").display()).into())
}

/// Writes D/LOGIN plus an ending safely
pub fn write(args: &Args, ending: &str, text: &str) -> Result<()> {
    write_safely(&path(args, ending), &format!("{text}\n"))
}

/// Writes a file only its owner can read, so that a power cut leaves either the old one or the new one
pub fn write_safely(file: &Path, text: &str) -> Result<()> {
    let tmp = file.with_extension("tmp");
    let mut out = fs::OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&tmp)?;
    out.write_all(text.as_bytes())?;
    out.sync_all()?;
    fs::rename(&tmp, file)?;
    fs::File::open(file.parent().ok_or("no folder")?)?.sync_all()?;
    Ok(())
}

/// Removes D/LOGIN plus an ending, if it's there
pub fn remove(args: &Args, ending: &str) -> Result<()> {
    match fs::remove_file(path(args, ending)) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e.into()),
        _ => Ok(()),
    }
}

/// The full Matrix ID of LOGIN on this home
pub fn user(args: &Args) -> Result<String> {
    let domain = std::env::var("DOMAIN").map_err(|_| "DOMAIN isn't set")?;
    Ok(format!("@{}:{domain}", args.login))
}
