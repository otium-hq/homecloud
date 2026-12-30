# Runs as root for one request from the mail page (signup/mail_page.py): status, disconnect, or connect with the address, the
# user name, the password and the server, a line each. Answers with the address that's connected now, or nothing.
mailbox=/var/lib/otium/mail/mailbox # what the connector starts with (mail-mcp.nix)
umask 077
IFS= read -r word || true
case $word in
  connect)
    IFS= read -r address
    IFS= read -r user
    IFS= read -r secret
    IFS= read -r host || true # the last line has no end
    [[ $address == *@* && -n $user && -n $secret && $host =~ ^[a-z0-9][a-z0-9.-]*$ ]]
    mkdir -p "${mailbox%/*}"
    printf 'MCP_EMAIL_SERVER_%s\n' "EMAIL_ADDRESS=$address" "USER_NAME=$user" "PASSWORD=$secret" "IMAP_HOST=$host" > $mailbox.new
    sync $mailbox.new
    mv $mailbox.new $mailbox
    ;;
  disconnect) rm -f $mailbox ;;
esac
sed -n s/^MCP_EMAIL_SERVER_EMAIL_ADDRESS=//p $mailbox 2> /dev/null || true
