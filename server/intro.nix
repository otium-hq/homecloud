# bootstrap/intro.json with only the offers that work in a home: the ones mercury-hello plans, and Mercury's note about them.
{ runCommand, jq, words, offers }:
runCommand "intro.json" { nativeBuildInputs = [ jq ]; } ''
  jq --argjson offers ${"'" + builtins.toJSON offers + "'"} '.jobs |= map(select(.name | IN($offers[]))) | (.jobs | map(.name) | join(", ")) as $names
    | .still_to_come |= if $names == "" then "" else gsub("{jobs}"; $names) end' ${words}/bootstrap/intro.json > $out
''
