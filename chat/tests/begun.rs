//! `missed`, for what OpenClaw was still answering when it stopped. Its plugin notes each message as it begins, and the
//! home keeps those notes over the start (`--begun`). After a clean stop OpenClaw goes on with all of it. After a power
//! cut it goes on with what a helper works on, and refuses the rest without a word to the owner.
mod common;

use common::chat::{now_ms, say};
use common::missed::{ENGLISH, asks, goes_on, helper, missed, remind, send, take};
use common::owner::history;
use common::{Home, show};

#[tokio::test(flavor = "multi_thread")]
async fn after_a_clean_stop_nothing_is_asked_for() {
    // Arrange: OpenClaw keeps its device, so nobody wrote off-since
    let home = Home::start("missed-stop").await;
    let room = history(&home, "Hello").await;
    let keys = home.keys("mercury");
    let owner = home.puppet("owner").await;
    take(&keys.join("begun"), &send(&home, &owner, &room, "Cut short").await);
    send(&home, &owner, &room, "Not begun yet").await;
    let now = now_ms().to_string();

    // Act
    let out = missed(&home, &keys, &now, &now).await;

    // Assert
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert_eq!(asks(&home, &room).await, vec![]);
    assert!(!keys.join("unread-since").exists(), "the device is the same, so nobody writes for an old one");
}

#[tokio::test(flavor = "multi_thread")]
async fn after_a_power_cut_only_what_openclaw_doesnt_go_on_with_is_asked_for() {
    // Arrange: each chat shows one case. Nobody can write in the past here, so the agent was last seen in an hour
    let home = Home::start("missed-work").await;
    history(&home, "Hello").await;
    let keys = home.keys("mercury");
    let owner = home.puppet("owner").await;
    let mut chats = Vec::new();
    for _ in 0..5 {
        chats.push(home.room("mercury", "owner", true).await);
    }
    let [cut_short, answered, again, handed_over, old] = &chats[..] else { unreachable!() };
    let (begun, taken) = (keys.join("begun"), keys.join("taken"));
    let work = send(&home, &owner, cut_short, "Hours of work").await;
    let twice = send(&home, &owner, again, "Begun again").await;
    let passed_on = send(&home, &owner, handed_over, "For a helper").await;
    for event in [&work, &twice, &passed_on, &send(&home, &owner, answered, "Answered").await] {
        take(&begun, event);
    }
    helper(&begun, &passed_on);
    say(&home, "mercury", "mercury", answered, "Answer").await;
    take(&taken, &twice);
    send(&home, &owner, old, "Never begun").await;
    std::fs::write(keys.join("off-since"), format!("{}\n", now_ms() + 3_600_000)).unwrap();
    let now = now_ms().to_string();

    // Act
    let out = missed(&home, &keys, &now, &now).await;

    // Assert
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert_eq!(asks(&home, cut_short).await, vec![(ENGLISH.to_owned(), work)]);
    for (room, why) in [(answered, "answered"), (again, "OpenClaw began it again"), (handed_over, "a helper is at it"), (old, "from before the agent went off")] {
        assert_eq!(asks(&home, room).await, vec![], "{why}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn when_openclaw_goes_on_only_what_came_while_it_was_off_is_asked_for() {
    // Arrange: now and then it stops cleanly and still ends with 143, which the home takes for a power cut. The last one
    // came within the two minutes before off-since, and its helper goes on too
    let home = Home::start("missed-goes-on").await;
    let room = history(&home, "Hello").await;
    let keys = home.keys("mercury");
    let owner = home.puppet("owner").await;
    let passed_on = home.room("mercury", "owner", true).await;
    take(&keys.join("begun"), &send(&home, &owner, &room, "Cut short").await);
    let for_a_helper = send(&home, &owner, &passed_on, "For a helper").await;
    take(&keys.join("begun"), &for_a_helper);
    helper(&keys.join("begun"), &for_a_helper);
    std::fs::write(keys.join("off-since"), format!("{}\n", now_ms())).unwrap();
    let while_off = send(&home, &owner, &room, "While it was off").await;
    let now = now_ms().to_string();
    let taken = keys.join("taken");
    let openclaw = async {
        tokio::time::sleep(std::time::Duration::from_secs(8)).await;
        goes_on(&taken);
    };

    // Act
    let (out, ()) = tokio::join!(missed(&home, &keys, &now, &now), openclaw);

    // Assert
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert_eq!(asks(&home, &room).await, vec![(ENGLISH.to_owned(), while_off)], "it goes on with the one before");
    assert_eq!(asks(&home, &passed_on).await, vec![], "a helper is at it");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_reminder_is_no_answer() {
    // Arrange: each chat shows one case. In all of them a reminder came after the owner's message, and then the power failed
    let home = Home::start("missed-reminder").await;
    history(&home, "Hello").await;
    let keys = home.keys("mercury");
    let owner = home.puppet("owner").await;
    let mut chats = Vec::new();
    for _ in 0..3 {
        chats.push(home.room("mercury", "owner", true).await);
    }
    let [waiting, before, after] = &chats[..] else { unreachable!() };
    let begun = keys.join("begun");
    let waits = send(&home, &owner, waiting, "Written during the reminder").await;
    for event in [&waits, &send(&home, &owner, before, "Answered before").await, &send(&home, &owner, after, "Answered after").await] {
        take(&begun, event);
    }
    say(&home, "mercury", "mercury", before, "Answer").await;
    for room in &chats {
        remind(&home, room, &begun).await;
    }
    say(&home, "mercury", "mercury", after, "Answer").await;
    std::fs::write(keys.join("off-since"), format!("{}\n", now_ms() + 3_600_000)).unwrap();
    let now = now_ms().to_string();

    // Act
    let out = missed(&home, &keys, &now, &now).await;

    // Assert
    assert_eq!(out.status.code(), Some(0), "{}", show(&out));
    assert_eq!(asks(&home, waiting).await, vec![(ENGLISH.to_owned(), waits)]);
    assert_eq!(asks(&home, before).await, vec![], "answered before the reminder");
    assert_eq!(asks(&home, after).await, vec![], "answered after the reminder");
}
