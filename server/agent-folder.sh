# agent_folder ID WORDS    makes an agent's folder the first time: its name, its first conversation, and for Mercury the name
#                          the order came with and what mercury-hello plans. All of it is the owner's from then on.
agent_folder() {
  local folder=/var/lib/openclaw/state/workspace-$1 name
  [[ ! -e $folder ]] || return 0
  rm -rf "$folder.new"
  mkdir -p "$folder.new/skills" # docker would make it root's, and the agent couldn't add its own
  if [[ -e $2/workspaces/$1/IDENTITY.md ]]; then cat "$2/workspaces/$1/IDENTITY.md" > "$folder.new/IDENTITY.md"; fi
  if [[ -e $2/bootstrap/$1.md ]]; then cat "$2/bootstrap/$1.md" > "$folder.new/BOOTSTRAP.md"; fi
  if [[ $1 == assistant ]]; then
    name=$(jq -r .owner_name /var/lib/otium/home.json)
    printf '# USER.md\n\n- Name: %s\n%s\n' "$name" "$(jq -r .still_to_come "$2/bootstrap/intro.json")" > "$folder.new/USER.md"
  fi
  chown -R 1000:1000 "$folder.new" # the image runs as node
  sync
  mv "$folder.new" "$folder"
}
