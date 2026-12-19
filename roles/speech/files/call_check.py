"""Streams the 8 kHz mu-law check clip to the Deepgram-style /v1/listen endpoint the way the
voice-call plugin does (20 ms frames, its query parameters) and prints the final transcript."""

import asyncio
import json
import sys
from pathlib import Path

import websockets

URL = (
    "ws://127.0.0.1:8000/v1/listen?model=nova-3&encoding=mulaw&sample_rate=8000&channels=1"
    "&interim_results=true&endpointing=800&utterance_end_ms=1000&language=en"
)
FRAME = 160  # 20 ms of 8 kHz mu-law


async def main(clip: Path) -> None:
    audio = clip.read_bytes()
    finals: list[str] = []
    async with websockets.connect(URL) as ws:

        async def send() -> None:
            for i in range(0, len(audio), FRAME):
                await ws.send(audio[i : i + FRAME])
                await asyncio.sleep(0.02)
            await ws.send(json.dumps({"type": "CloseStream"}))

        sender = asyncio.create_task(send())
        async for raw in ws:
            msg = json.loads(raw)
            if msg.get("type") == "Results" and msg.get("is_final"):
                finals.append(msg["channel"]["alternatives"][0]["transcript"])
        await sender
    print(" ".join(t for t in finals if t))


asyncio.run(main(Path(sys.argv[1])))
