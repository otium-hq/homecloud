# A phone signs up on the home's domain, its sign-ins open what a stranger can't, and all of it holds over a reboot.
{ pkgs, ... }:
let
  port = (import ../cfg.nix).signup.port;
  lan = import ./lan.nix { inherit pkgs; sites = [ "ntfy" "signup" ]; };
in
{
  name = "signup";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/signup.nix ];
      virtualisation = { memorySize = 2048; diskSize = 4096; };
    };
  };

  testScript = ''
    import json

    CURL = "curl -sS --cacert /tmp/ca.pem"
    TOKEN = json.load(open("${pkgs.callPackage ./home.nix { }}"))["enrol_token"]

    def post(path: str, body: dict[str, str]) -> tuple[int, str]:
        out = phone.succeed(
            f"{CURL} -w '\n%{{http_code}}' --json '{json.dumps(body)}' https://signup.example.org/{path}"
        )
        reply, code = out.rsplit("\n", 1)
        return int(code), reply

    def read_topic(login: str) -> str:
        return phone.succeed(
            f"{CURL} {login} -o /tmp/topic -w '%{{http_code}}' 'https://ntfy.example.org/upCheck/json?poll=1'"
        )

    start_all()
    ${lan.ca}
    READY = f"{CURL} --fail https://ntfy.example.org/v1/health && {CURL} https://signup.example.org"
    home.wait_for_open_port(${toString port})
    phone.wait_until_succeeds(READY, timeout=90)
    mine = {"token": TOKEN, "phone_key": "p" * 32}

    with subtest("the phone signs up, and another phone can't"):
        code, reply = post("enrol", mine)
        assert code == 200, reply
        sign_ins = json.loads(reply)
        assert post("enrol", {"token": TOKEN, "phone_key": "o" * 32})[0] == 409
        assert post("enrol", {"token": "x" * 32, "phone_key": "o" * 32})[0] == 403

    with subtest("its ntfy sign-in reads pushes, and a stranger can only send them"):
        assert sign_ins["ntfy_url"] == "https://ntfy.example.org"
        phone.succeed(f"{CURL} --fail -d hello 'https://ntfy.example.org/upCheck?up=1'")
        login = f"-u {sign_ins['ntfy_user']}:{sign_ins['ntfy_password']}"
        assert read_topic(login) == "200"
        assert "hello" in phone.succeed("cat /tmp/topic")
        assert read_topic("") == "403"

    with subtest("sign-up can't read the home's other secrets"):
        home.fail("runuser -u signup -- cat /var/lib/otium/home.json")

    with subtest("a reboot keeps the claim and the phone's sign-ins, and done closes sign-up"):
        home.shutdown()
        home.start()
        home.wait_for_open_port(${toString port})
        phone.wait_until_succeeds(READY, timeout=90)
        code, reply = post("enrol", mine)
        assert (code, json.loads(reply)) == (200, sign_ins), reply
        assert read_topic(login) == "200"
        assert post("done", {"phone_key": "p" * 32})[0] == 204
        assert post("enrol", mine) == (200, "{}")
  '';
}
