# Which release a home takes, from one signed file. Throwaway keys; the real ones never leave the build host.
for key in ours stranger; do ssh-keygen -q -t ed25519 -N "" -C "" -f $key; done
# The owner's spare, made as they make it, then brought back from its one private line
bash "$SPARE_KEY" > made
mkdir spare
sed -n 3p made | tr -d ' ' | bash "$SPARE_KEY" use spare
{ echo "otium-release $(cat ours.pub)"; echo "otium-release $(sed -n 8p made)"; } > trusted
[[ $(nix key convert-secret-to-public < spare/cache) == "$(sed -n 7p made | tr -d ' ')" ]] || { echo "Nix's half of the spare is wrong"; exit 1; }
echo "ok: the spare key comes back from its private line"

file='{"release": 43, "system": "/nix/store/s43", "percent": 10, "expires": "2027-01-20",
  "stops": [{"release": 40, "system": "/nix/store/s40"}, {"release": 20, "system": "/nix/store/s20"}]}'

publish() { # the file, the key it's signed with
  echo "$1" > release.json
  rm -f release.json.sig
  ssh-keygen -q -Y sign -f "$2" -n otium-release release.json
}

expect() { # what, the answer, then: own release, bucket, failed releases
  local got
  got=$(NOW=${NOW:-2027-01-05} otium-update-choice release.json trusted "${@:3}" 2> why) || { echo "$1: it broke: $(cat why)"; exit 1; }
  if [[ $got != "$2" ]]; then echo "$1: expected '$2', got '$got' ($(cat why))"; exit 1; fi
  echo "ok: $1"
}

publish "$file" ours
expect "a home in the stage takes the new release" "43 /nix/store/s43" 42 9
expect "one outside it waits" "" 42 10
expect "one that has it stays" "" 43 0
expect "an older file never takes it back" "" 44 0
expect "off for a year: the first stop" "20 /nix/store/s20" 15 9
expect "then the next" "40 /nix/store/s40" 20 9
expect "then the new release" "43 /nix/store/s43" 40 9
expect "a stop doesn't wait for the stage" "40 /nix/store/s40" 35 99
expect "a release that failed here isn't tried again" "" 42 9 43
expect "a failed stop isn't skipped" "" 35 9 40

publish "${file/\"release\": 40, \"system\": \"\/nix\/store\/s40/\"release\": 41, \"system\": \"\/nix\/store\/s41}" ours
expect "a fixed stop in its place gets that home moving" "41 /nix/store/s41" 35 9 40

publish "${file/\"percent\": 10/\"percent\": 0}" ours
expect "percent 0 stops the new release" "" 42 0
expect "but not the stops" "40 /nix/store/s40" 35 0

publish "$file" spare/release
expect "the spare key counts too" "43 /nix/store/s43" 42 9
NOW=2027-01-20 expect "good through its last day" "43 /nix/store/s43" 42 9
NOW=2027-01-21 expect "an expired file means no update" "" 42 9

publish "$file" stranger
expect "a stranger's signature is refused" "" 42 9
publish "$file" ours
sed -i 's/"percent": 10/"percent": 100/' release.json
expect "so is a changed file" "" 42 50
rm release.json.sig
expect "and one without a signature" "" 42 9
