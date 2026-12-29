# The Python client inside wger's MCP server, with the words our wger adds: a reading from a cuff, scale or watch, and what they
# measure. Without them one such reading makes a whole list unreadable. The build stops here once the client knows them itself.
{ fetchurl, runCommand, unzip }:
runCommand "wger-client-words" { nativeBuildInputs = [ unzip ]; } ''
  unzip -j ${fetchurl {
    # Reason: the client that MCP server 2.7.1 has inside. A new MCP server needs the one it comes with
    url = "https://files.pythonhosted.org/packages/fc/17/a94deccff1f58296f87dc5ee27daecfca60ef24c30a709d4aa9beda6a8de/wger_api_client-2.7.1-py3-none-any.whl";
    hash = "sha256-1kTmSmtXWn03uEyiTkqV863/4bQYfNlaK+XDtHQzMrs=";
  }} '*/source_enum.py' '*/metric_type_enum.py' '*/dynamic_type_enum.py' -d $out
  add() { # FILE KNOWN NEW…    each new word goes in before a known one, in the type and in the list
    local file=$out/$1 known=$2 word
    for word in "''${@:3}"; do
      if grep -q "\"$word\"" "$file"; then echo "$1 has $word now"; exit 1; fi
      substituteInPlace "$file" --replace-fail "\"$known\"" "\"$word\", \"$known\""
    done
  }
  add source_enum.py google device
  add metric_type_enum.py height hrv skeletal_muscle visceral_fat
  add dynamic_type_enum.py BMI BODY_WATER BONE_MASS PROTEIN
''
