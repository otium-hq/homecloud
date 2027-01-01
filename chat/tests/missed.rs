//! `missed`: once the gateway with the new device is up, the agent asks once per chat of two for what came between
//! the cut and `--ready`, unless it answered that before the gateway's start or OpenClaw's plugin notes in `--taken`
//! that it took it, which can be seconds after `--ready`. What it was still answering is in begun.rs.
mod common;

use common::chat::{group, now_ms, say, unreadable};
use common::missed::{ENGLISH, asks, missed, send, take};
use common::owner::history;
use common::{Home, show};
use matrix_sdk::reqwest::Method;
use serde_json::json;

const ENGLISH_MORE: &str = "I was off and missed this and what came right after it. Please send it again.";

/// Mercury's read receipt on it, as OpenClaw sends one for each message it takes
async fn receipt(home: &Home, token: &str, room: &str, event: &str) {
    home.call(Some(token), Method::POST, &format!("/_matrix/client/v3/rooms/{room}/receipt/m.read/{event}"), Some(json!({}))).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn what_came_while_the_agent_was_off_is_asked_for_once_per_chat() {
    // Arrange: each chat of two shows one case
    let home = Home::start("missed-reply").await;
    let room = history(&home, "Hello").await;
    let keys = home.keys("mercury");
    home.account("venus").await;
    let three = group(&home, &["mercury", "owner", "venus"]).await;
    let mut chats = Vec::new();
    for _ in 0..4 {
        chats.push(home.room("mercury", "owner", true).await);
    }
    let [one, gap, took, read_before] = &chats[..] else { unreachable!() };
    let (mercury, owner) = (home.puppet("mercury").await, home.puppet("owner").await);
    let since = format!("{}\n", now_ms());
    std::fs::write(keys.join("off-since"), &since).unwrap();
    let taken = keys.join("taken");
    say(&home, "owner", "phone", &three, "To both of you").await;
    say(&home, "venus", "venus", &three, "From another agent").await;
    say(&home, "owner", "phone", &room, "Answered").await;
    say(&home, "mercury", "mercury", &room, "Reply").await;
    let missed_one = send(&home, &owner, &room, "Missed one").await;
    say(&home, "owner", "phone", &room, "Missed two").await;
    let broken = unreadable(&home, &owner, one, "nokey").await;
    let never_answered = send(&home, &owner, read_before, "Read, never answered").await;
    receipt(&home, &mercury, read_before, &never_answered).await;
    let started = now_ms().to_string();
    // Reason: what the agent says after the start answers what OpenClaw got live, never what it dropped
    say(&home, "owner", "phone", &room, "Live").await;
    say(&home, "mercury", "mercury", &room, "Live answer").await;
    let in_the_gap = send(&home, &owner, gap, "In the gap").await;
    take(&taken, &send(&home, &owner, gap, "Taken").await);
    say(&home, "mercury", "mercury", gap, "Answer").await;
    take(&taken, &send(&home, &owner, took, "Taken live").await);
    let ready = now_ms().to_string();
    say(&home, "owner", "phone", one, "After ready").await;

    // Act: a second run, as after a cut before off-since went, must not ask twice
    let out = missed(&home, &keys, &started, &ready).await;
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert!(!keys.join("off-since").exists(), "off-since goes once every chat is done");
    std::fs::write(keys.join("off-since"), &since).unwrap();
    let again = missed(&home, &keys, &started, &ready).await;

    // Assert
    assert_eq!(again.status.code(), Some(0), "{}", show(&again));
    let (one_ask, more) = (|id: &str| vec![(ENGLISH.to_owned(), id.to_owned())], |id: &str| vec![(ENGLISH_MORE.to_owned(), id.to_owned())]);
    assert_eq!(asks(&home, &room).await, more(&missed_one), "two missed, one answered live");
    assert_eq!(asks(&home, one).await, one_ask(&broken), "one it can't read, and one after ready");
    assert_eq!(asks(&home, gap).await, one_ask(&in_the_gap), "OpenClaw took the one after it");
    assert_eq!(asks(&home, read_before).await, one_ask(&never_answered), "a receipt, but nothing in --taken");
    assert_eq!(asks(&home, took).await, vec![], "OpenClaw took it");
    assert_eq!(asks(&home, &three).await, vec![], "a chat of three");
    assert_eq!(std::fs::read_to_string(keys.join("unread-since")).unwrap(), ready, "unread goes on from ready");
}

#[tokio::test(flavor = "multi_thread")]
async fn what_openclaw_takes_seconds_after_ready_isnt_asked_for() {
    // Arrange: OpenClaw started between these messages' sending and --ready, so it takes them, but only seconds after
    // missed has begun: the first, then the second. In the other chat it took nothing
    let home = Home::start("missed-watch").await;
    history(&home, "Hello").await;
    let keys = home.keys("mercury");
    let (late, dropped) = (home.room("mercury", "owner", true).await, home.room("mercury", "owner", true).await);
    let owner = home.puppet("owner").await;
    std::fs::write(keys.join("off-since"), format!("{}\n", now_ms())).unwrap();
    let started = now_ms().to_string();
    let (first, second) = (send(&home, &owner, &late, "First").await, send(&home, &owner, &late, "Second").await);
    let gone = send(&home, &owner, &dropped, "Dropped").await;
    let ready = now_ms().to_string();
    let taken = keys.join("taken");
    let openclaw = async {
        tokio::time::sleep(std::time::Duration::from_secs(8)).await;
        take(&taken, &first);
        tokio::time::sleep(std::time::Duration::from_secs(3)).await;
        take(&taken, &second);
    };

    // Act
    let (out, ()) = tokio::join!(missed(&home, &keys, &started, &ready), openclaw);

    // Assert
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert_eq!(asks(&home, &late).await, vec![], "OpenClaw took both, just late");
    assert_eq!(asks(&home, &dropped).await, vec![(ENGLISH.to_owned(), gone)], "nothing took it");
}

#[tokio::test(flavor = "multi_thread")]
async fn what_openclaw_takes_up_again_after_a_cut_isnt_asked_for_though_its_receipt_is_from_before() {
    // Arrange: cut 3 of the ten. OpenClaw had marked "On disk" read two seconds before the cut and takes it up again after
    // its start. Synapse drops its second receipt on the same message, so only the plugin's file says so. What came
    // behind it while the home was off, OpenClaw never saw
    let home = Home::start("missed-cut").await;
    history(&home, "Hello").await;
    let keys = home.keys("mercury");
    let room = home.room("mercury", "owner", true).await;
    let (mercury, owner) = (home.puppet("mercury").await, home.puppet("owner").await);
    std::fs::write(keys.join("off-since"), format!("{}\n", now_ms())).unwrap();
    let on_disk = send(&home, &owner, &room, "On disk").await;
    receipt(&home, &mercury, &room, &on_disk).await;
    let behind_it = send(&home, &owner, &room, "Behind it").await;
    let started = now_ms().to_string();
    receipt(&home, &mercury, &room, &on_disk).await;
    let taken = keys.join("taken");
    take(&taken, &on_disk);
    let ready = now_ms().to_string();

    // Act
    let out = missed(&home, &keys, &started, &ready).await;

    // Assert
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert_eq!(asks(&home, &room).await, vec![(ENGLISH.to_owned(), behind_it)], "it took up only the first");
}
