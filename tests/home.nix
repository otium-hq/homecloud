# A good otium-home.json, with a fresh SSH key.
{ runCommand, jq, openssh }:
runCommand "otium-home.json" { nativeBuildInputs = [ jq openssh ]; } ''
  ssh-keygen -q -t ed25519 -N "" -C "" -f key
  jq -n --rawfile key key '{
    domain: "example.org", owner_name: "Ada Lovelace", owner_login: "ada", enrol_token: "secret-0123456789abcdef0123456789", ddns_password: "ddns-secret",
    router_ssh_key: $key, wifi_ssid: "OTIUM-7K2M", wifi_password: "wifi-secret", time_zone: "America/Chicago"
  }' > $out
''
