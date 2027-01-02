//! Keys are started over only where Synapse clearly says that there's no recovery key. With any other answer `identity`
//! tries again later and changes nothing. A made-up Synapse gives the answers here.
use std::io::{Read, Write};
use std::net::TcpListener;
use std::process::Command;

/// Answers every request on its own connection: the recovery key's with `answer`, the rest as for an owner with keys
fn synapse(answer: (u16, &'static str)) -> String {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let (mut stream, mut buffer) = (stream.unwrap(), [0; 4096]);
            let read = stream.read(&mut buffer).unwrap();
            let request = String::from_utf8_lossy(&buffer[..read]).into_owned();
            let (status, body) = match request.split(' ').nth(1).unwrap() {
                path if path.ends_with("/login") => (200, r#"{"access_token":"t"}"#),
                path if path.ends_with("/keys/query") => (200, r#"{"master_keys":{"@owner:example.org":{"keys":{"ed25519:a":"a"}}}}"#),
                _ => answer,
            };
            write!(stream, "HTTP/1.1 {status} x\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}", body.len()).unwrap();
        }
    });
    url
}

#[test]
fn an_unclear_answer_never_starts_over() {
    // Arrange
    let dir = std::path::Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!("unsure-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("owner"), "password").unwrap();
    std::fs::write(dir.join("otium-server.auth"), "Authorization: Bearer t").unwrap();
    for answer in [(500, r#"{"errcode":"M_UNKNOWN"}"#), (404, r#"{"errcode":"M_UNRECOGNIZED"}"#), (404, "not from Synapse"), (200, "cut o")] {
        // Act
        let out = Command::new(env!("CARGO_BIN_EXE_otium-chat")).args(["identity", "owner", "--dir", dir.to_str().unwrap()])
            .args(["--homeserver", &synapse(answer)]).env("DOMAIN", "example.org").output().unwrap();

        // Assert
        assert_eq!(out.status.code(), Some(1), "{answer:?}: {}", String::from_utf8_lossy(&out.stderr));
        assert!(!dir.join("owner.identity-begun").exists(), "{answer:?}");
    }
    std::fs::remove_dir_all(&dir).unwrap();
}
