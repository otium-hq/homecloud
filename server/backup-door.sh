# Runs as root for one request from the power button's page (signup/backup_page.py): a word, then a line per input. The
# answer is otium-backup's own. Storage keys and the sheet pass through here only, never as arguments or in the journal.
exec 2>&1
request=$(head -c 4096)
word=${request%%$'\n'*}
rest=${request#*$'\n'}

pressed() { # Reason: only root can start that unit, so a bug in the page isn't enough to read the sheet at any time
  systemctl is-active --quiet code-page.service || { echo "no: first press the power button on the server"; exit; }
}

case $word in
  status) otium-backup status ;;
  plan) otium-backup plan ;;
  sheet) pressed; otium-backup sheet ;;
  "use drive") pressed; otium-backup use drive ;;
  "use s3")
    pressed
    { read -r endpoint; read -r bucket; keys=$(cat); } <<< "$rest"
    otium-backup use s3 "$endpoint" "$bucket" <<< "$keys"
    ;;
  restore) pressed; otium-backup restore <<< "$rest" ;;
  spanish) in_spanish "$rest" ;; # an answer from here, for a page in Spanish
  *) echo "no: unknown request" ;;
esac || true # it said why
