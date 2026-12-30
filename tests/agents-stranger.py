with part("a stranger gets nothing"):
    home.succeed(f"{ACCOUNT} create eve Eve")
    eve = login("eve")
    room = call(eve, "POST", "createRoom", {"invite": ["@mercury:example.org"], "preset": "private_chat", "is_direct": True})["room_id"]
    say(eve, room, "words-from-eve")
    time.sleep(20)
    say(eve, room, "words-from-eve")
    ask("mercury", "still there", "still there")
    assert "words-from-eve" not in provider()
    senders = {m["sender"] for m in call(eve, "GET", f"rooms/{quote(room)}/messages?dir=b&limit=50")["chunk"] if m["type"] == "m.room.message"}
    assert senders == {"@eve:example.org"}, senders
