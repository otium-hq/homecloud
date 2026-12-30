# first_words WORDS LANGUAGE hello|say|said    Mercury's greeting, or its first conversation (BOOTSTRAP.md) from before or after
#                                              the home sent that greeting. WORDS is the agents repo; any language but es is English
first_words() {
  local file=assistant.md
  if [[ $2 == es ]]; then file=assistant.es.md; fi
  jq -j --arg language "$2" --arg what "$3" --rawfile text "$1/bootstrap/$file" --slurpfile home /var/lib/otium/home.json '
    . as $words
    | ([$home[0].owner_name | splits("\\s+") | select(. != "")][0]) as $name
    | (if $language == "es" then .es else .en end)
    | (if $name then .hello | split("{name}") | join($name) else .hello_no_name end) as $hello
    | if $what == "hello" then $hello else
        $text | split("{step}") | join($words[$what])
        | split("{hello}") | join($hello | split("\n") | map("   > \(.)" | rtrimstr(" ")) | join("\n"))
      end' "$1/bootstrap/hello.json"
}
