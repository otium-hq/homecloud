# agent_folder ID WORDS INTRO    makes an agent's folder the first time: its name, its first conversation, and for Mercury the name
#                                the order came with and what mercury-hello plans. All of it is the owner's from then on, but for
#                                a first conversation that's still to come: that one gets each release's words.
agent_folder() {
  local folder=/var/lib/openclaw/state/workspace-$1 name
  if [[ -e $folder ]]; then
    # Reason: the agent deletes the file when the conversation is over. Mercury's comes from mercury-hello. Written over, not
    # replaced: a power cut in between would leave none, as if it were over
    if [[ $1 != assistant && -e $folder/BOOTSTRAP.md && -e $2/bootstrap/$1.md ]]; then cat "$2/bootstrap/$1.md" > "$folder/BOOTSTRAP.md"; fi
    return
  fi
  rm -rf "$folder.new"
  mkdir -p "$folder.new/skills" # docker would make it root's, and the agent couldn't add its own
  if [[ -e $2/workspaces/$1/IDENTITY.md ]]; then cat "$2/workspaces/$1/IDENTITY.md" > "$folder.new/IDENTITY.md"; fi
  if [[ $1 == assistant ]]; then
    name=$(jq -r .owner_name /var/lib/otium/home.json)
    first_words "$2" en "$name" say > "$folder.new/BOOTSTRAP.md" # mercury-hello writes it again once a phone brings the language
    printf '# USER.md\n\n- Name: %s\n%s\n' "$name" "$(jq -r .still_to_come "$3")" > "$folder.new/USER.md"
  elif [[ -e $2/bootstrap/$1.md ]]; then
    cat "$2/bootstrap/$1.md" > "$folder.new/BOOTSTRAP.md"
  fi
  chown -R 1000:1000 "$folder.new" # the image runs as node
  sync
  mv "$folder.new" "$folder"
}
