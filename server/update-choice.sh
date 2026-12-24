# otium-update-choice FILE TRUSTED RELEASE BUCKET [FAILED...]
# Prints the release this home takes next and its system; prints nothing if there's none, and says why on stderr.
#   FILE     release.json, its signature beside it as FILE.sig
#   TRUSTED  the public keys that may sign it (ssh-keygen's allowed_signers)
#   RELEASE  what runs now;  BUCKET  0-99, fixed for each home;  FAILED  releases that didn't work here
file=$1 trusted=$2 release=$3 bucket=$4
shift 4

if ! ssh-keygen -q -Y verify -f "$trusted" -I otium-release -n otium-release -s "$file.sig" < "$file" > /dev/null 2>&1; then
  echo "no update: the release file isn't signed by us" >&2
  exit
fi
if [[ ${NOW:-$(date -u +%F)} > $(jq -r .expires "$file") ]]; then
  echo "no update: the release file is too old" >&2
  exit
fi

# Reason: a stop is a release that an app's data can't skip. So it comes before the newest one, in order and whatever the
# stage; and when it failed here, the home waits for a fixed one instead of going past it
jq -r --argjson release "$release" --argjson bucket "$bucket" '
  ([.stops[] | select(.release > $release)] | min_by(.release)) // (select(.release > $release and $bucket < .percent))
  | select(.release | IN($ARGS.positional[]) | not)
  | "\(.release) \(.system)"
' "$file" --jsonargs "$@"
