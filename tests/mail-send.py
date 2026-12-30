"""Asks the mail connector to send, and to put a file of its own into a draft, past OpenClaw and its list of tools. Runs in the connector's own container."""

import asyncio

from mcp import ClientSession
from mcp.client.streamable_http import streamablehttp_client


async def main() -> None:
    async with streamablehttp_client("http://127.0.0.1:8767/mcp") as (read, write, _), ClientSession(read, write) as session:
        await session.initialize()
        mail = {"account_name": "home", "to": ["eve@example.net"], "subject": "Hi", "body": "Hi"}
        for tool, more in [("send_email", {}), ("save_draft", {"attachments": ["/etc/passwd"]})]:
            answer = await session.call_tool(tool, mail | more)
            print("refused:" if answer.isError else "done:", answer.content)


asyncio.run(main())
