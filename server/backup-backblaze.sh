# The home's own storage at Backblaze (backblaze.com/apidocs), made with the owner's master key. That key can do anything
# with their account, so it's only used here, and kept nowhere. This goes in front of backup.sh (backup.nix).
backblaze() { # a call's address, a line of curl's settings that signs in, what to send; the answer
  local answer
  # Reason: the sign-in on stdin, because every program on the server can read another one's arguments
  answer=$(curl -sS --max-time 30 --write-out '\n%{http_code}' --config - "$1" ${3:+--json "$3"} <<< "$2" 2> "$log") ||
    no "the storage service doesn't answer"
  case ${answer##*$'\n'} in
    200) echo "${answer%$'\n'*}" ;;
    401) no "the storage service refused the key" ;;
    *) no "Backblaze says: $(jq -r .message <<< "${answer%$'\n'*}" 2> /dev/null || echo "error ${answer##*$'\n'}")" ;;
  esac
}

make_storage() { # with the master key in id and secret; afterwards its address is in url, and its own key in id and secret
  local account api signed_in bucket
  account=$(backblaze https://api.backblazeb2.com/b2api/v4/b2_authorize_account "user = \"$id:$secret\"")
  jq -e '.apiInfo.storageApi.allowed.capabilities | contains(["writeBuckets", "writeKeys"])' <<< "$account" > /dev/null ||
    no "that key can't make a storage; it has to be the master key"
  api=$(jq -r .apiInfo.storageApi.apiUrl <<< "$account")/b2api/v4
  signed_in="header = \"Authorization: $(jq -r .authorizationToken <<< "$account")\""
  # Reason: a bucket's name is taken for everybody at Backblaze, and it needn't say whose it is
  bucket=$(backblaze "$api/b2_create_bucket" "$signed_in" "$(jq --arg name "otium-$(openssl rand -hex 10)" '{accountId, bucketName: $name,
    bucketType: "allPrivate", lifecycleRules: [{fileNamePrefix: "", daysFromHidingToDeleting: 30, daysFromUploadingToHiding: null}]}' <<< "$account")")
  # Reason: no deleteFiles, so whatever is deleted with this key is only hidden, for the 30 days above. readBuckets only
  # looks: restic asks which region to sign for
  secret=$(backblaze "$api/b2_create_key" "$signed_in" "$(jq '{accountId, keyName: .bucketName, bucketIds: [.bucketId],
    capabilities: ["listBuckets", "readBuckets", "listFiles", "readFiles", "writeFiles"]}' <<< "$bucket")")
  id=$(jq -r .applicationKeyId <<< "$secret")
  secret=$(jq -r .applicationKey <<< "$secret")
  url=$(jq -r .apiInfo.storageApi.s3ApiUrl <<< "$account")/$(jq -r .bucketName <<< "$bucket")
}
