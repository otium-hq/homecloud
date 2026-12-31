# Runs as root for one request from the backup page (signup/backup_page.py): a word, then a line per input. The
# answer is otium-backup's own. Storage keys and the sheet pass through here only, never as arguments or in the journal.
exec 2>&1
request=$(head -c 4096)
word=${request%%$'\n'*}
rest=${request#*$'\n'}

case $word in
  status) otium-backup status ;;
  plan) otium-backup plan ;;
  sheet) otium-backup sheet ;;
  "use drive") otium-backup use drive ;;
  "use backblaze") otium-backup use backblaze <<< "$rest" ;;
  "use s3")
    { read -r endpoint; read -r bucket; keys=$(cat); } <<< "$rest"
    otium-backup use s3 "$endpoint" "$bucket" <<< "$keys"
    ;;
  restore) otium-backup restore <<< "$rest" ;;
  spanish) in_spanish "$rest" ;; # an answer from here, for a page in Spanish
  *) echo "no: unknown request" ;;
esac || true # it said why
