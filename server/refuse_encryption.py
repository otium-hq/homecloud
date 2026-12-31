"""Synapse module: no room on this server can turn encryption on, because the agents can't read or write in one."""

from synapse.module_api import EventBase, ModuleApi, StateMap


class RefuseEncryption:
    """Rejects the event that would encrypt a room, at creation or later."""

    def __init__(self, _config: dict[str, str], api: ModuleApi) -> None:
        api.register_third_party_rules_callbacks(check_event_allowed=self.check_event_allowed)

    async def check_event_allowed(self, event: EventBase, _state: StateMap[EventBase]) -> tuple[bool, None]:
        """Allow every event but the one that turns encryption on."""
        return event.type != "m.room.encryption", None
