def flip(path: str) -> None:
    """Damage one file in the home's backup and nothing else. A second time repairs it. The node storage needs the sheet in /tmp/sheet."""
    def restic(words: str) -> str:
        return storage.succeed(f"set -a; . /tmp/sheet; HOME=/root restic --no-lock {words}")
    backup = json.loads(restic("snapshots --path /var/lib/otium-copy --latest 1 --json"))[-1]["id"]
    folder, name = path.rsplit("/", 1)
    blob = next(node["content"][0] for node in json.loads(restic(f"cat tree {backup}:{folder}"))["nodes"] if node["name"] == name)
    packs = [pack for index in restic("list index").split() for pack in json.loads(restic(f"cat index {index}"))["packs"]]
    pack, at = next((pack["id"], piece["offset"] + 20) for pack in packs for piece in pack["blobs"] if piece["id"] == blob)
    file = f"/var/lib/s3/homes/data/{pack[:2]}/{pack}"
    byte = int(storage.succeed(f"od -An -tu1 -j{at} -N1 {file}"))
    storage.succeed(f"printf '\\{byte ^ 255:03o}' | dd of={file} bs=1 seek={at} conv=notrunc")
