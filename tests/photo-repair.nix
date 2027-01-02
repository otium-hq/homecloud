# A power cut in the middle of a big import leaves no photo without its picture for good: what Immich's queue lost, the
# nightly repair gives it again, metadata first and the pictures after, and so it does with a picture the disk lost.
{ pkgs, lib, ... }:
let
  cfg = import ../cfg.nix;
  # Reason: different and big, so Immich takes each as a new photo and is still busy with them when the power goes
  photos = pkgs.runCommand "photos" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
    mkdir $out
    for i in $(seq 1 60); do magick -seed "$i" -size 2400x1800 plasma:fractal "$out/$i.jpg"; done
  '';
in
{
  name = "photo-repair";

  nodes.home = {
    imports = [ ../server/owner-accounts.nix ];
    systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
    virtualisation = { memorySize = 8192; cores = 4; diskSize = 30720; };
    environment.systemPackages = [ pkgs.jq ]; # for the test's own questions
  };

  testScript = ''
    import json
    import shlex

    API = "http://127.0.0.1:${toString cfg.immich.port}/api"
    TAKEN = "-F fileCreatedAt=2026-12-24T09:00:00Z -F fileModifiedAt=2026-12-24T09:00:00Z"

    def owner() -> str:
        """The owner's sign-in, as curl's options"""
        body = json.dumps({"email": "ada@example.org", "password": home.succeed("cat /var/lib/otium/immich/ada").strip()})
        return "-H 'Authorization: Bearer " + json.loads(home.succeed(f"curl -sS --fail --json '{body}' {API}/auth/login"))["accessToken"] + "'"

    def settled(auth: str) -> None:
        """What's left in Immich's queue is done"""
        home.wait_until_succeeds(
            f"curl -sS --fail {auth} {API}/queues | jq -e 'all(.[]; .statistics | .active + .waiting + .delayed == 0)'", timeout=900,
        )

    def without_picture(auth: str, photos: list[str]) -> list[str]:
        return [p for p in photos if home.execute(f"curl -sS --fail {auth} -o /dev/null {API}/assets/{p}/thumbnail")[0] != 0]

    home.start()
    home.wait_for_unit("owner-accounts.service", timeout=900)

    with subtest("the power goes in the middle of an import, and some photos are left without their picture"):
        auth = owner()
        sent = home.succeed(
            f"ls ${photos} | xargs -P 8 -I % curl -sS --fail {auth} -F assetData=@${photos}/% {TAKEN} {API}/assets | jq -r .id"
        )
        photos = sent.split()  # jq, since two answers can come in one line
        assert len(photos) == 60, sent
        # Reason: the phone has Immich's answer, so the photos are on its disk. What the cut takes is Immich's queue
        home.succeed("sync")
        home.crash()
        home.start()
        home.wait_for_unit("owner-accounts.service", timeout=900)
        auth = owner()
        settled(auth)
        left = without_picture(auth, photos)
        assert left, "the cut came too late: nothing to repair"

    with subtest("the nightly repair gives every one of them its picture"):
        home.succeed("systemctl start photo-repair.service")
        settled(auth)
        assert without_picture(auth, photos) == [], f"still without a picture: {without_picture(auth, photos)}"

    with subtest("a picture Immich has on record but the disk lost comes back too"):
        # Reason: Immich notes a picture as made before the disk surely has it, so a cut can take the file and leave the note
        lost = photos[0]
        query = f"select path from asset_file where \"assetId\" = '{lost}' and type = 'thumbnail'"
        path = home.succeed(f"runuser -u postgres -- psql -tA immich -c {shlex.quote(query)}").strip()
        home.succeed(f"rm /var/lib/immich{path}")  # Immich's /data
        assert without_picture(auth, photos) == [lost], without_picture(auth, photos)
        home.succeed("systemctl start photo-repair.service")
        settled(auth)
        assert without_picture(auth, photos) == [], f"still without a picture: {without_picture(auth, photos)}"
  '';
}
