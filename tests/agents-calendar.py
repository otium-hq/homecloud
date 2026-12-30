# The part of tests/agents.nix about Mercury and the owner's calendar. It comes after a lost phone was signed out, so the
# calendar's password has changed since the connector first started.
with part("Mercury makes, moves and cancels an appointment in the owner's calendar"):
    def calendar() -> str:
        """What the owner's phone would get."""
        return home.succeed(f"curl -sS --fail -u ada:$(cat /var/lib/otium/radicale/ada) {CALENDAR}")

    home.wait_until_succeeds(f"curl -s --fail {CONNECTOR}/health", timeout=120)
    listed = re.search(r'http://[^"\s\\]+/ada/calendar/?', use("mercury", "calendar__list_calendars"))
    assert listed, "no calendar"
    where = {"calendarUrl": listed[0]}
    dentist = {"start": "2027-07-06T10:00:00", "end": "2027-07-06T11:00:00"}  # as the owner said it
    use("mercury", "calendar__create_event", **where, summary="Dentist", **dentist)
    assert "SUMMARY:Dentist" in calendar(), calendar()
    assert re.search("DTSTART(;TZID=America/Chicago:20270706T100000|:20270706T150000Z)", calendar()), calendar()
    uid = re.search(r"UID:(\S+)", calendar())[1]
    use("mercury", "calendar__update_event", **where, uid=uid, start="2027-07-07T15:00:00-05:00", end="2027-07-07T16:00:00-05:00")
    assert re.search("DTSTART(;TZID=America/Chicago:20270707T150000|:20270707T200000Z)", calendar()), calendar()
    use("mercury", "calendar__delete_event", **where, uid=uid)
    assert "Dentist" not in calendar(), calendar()

with part("an appointment that repeats keeps its day and its hour, also in the evening and when the clocks change"):
    use("mercury", "calendar__create_event", **where, summary="Choir", start="2027-03-01T19:00:00-06:00", end="2027-03-01T20:00:00-06:00",
        recurrenceRule={"freq": "WEEKLY", "byday": ["MO"], "count": 10})
    # Reason: Monday evening here is Tuesday in UTC, so without the zone it moves to Sunday
    assert "TZID=America/Chicago:20270301T190000" in calendar() and "BEGIN:VTIMEZONE" in calendar(), calendar()
    spring = use("mercury", "calendar__list_events", start="2027-03-15", end="2027-03-15")
    assert "Choir" in spring and "Monday" in spring and "2027-03-15T19:00" in spring, spring  # in summer time by now

with part("a time with an offset that's wrong on that date is refused, not booked an hour off"):
    refused = use("mercury", "calendar__create_event", **where, summary="Picnic", start="2027-06-05T12:00:00-06:00", end="2027-06-05T13:00:00-06:00")
    assert "-05:00" in refused and "Picnic" not in calendar(), refused
