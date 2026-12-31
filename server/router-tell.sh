# Tells the owner how an update of the router went, from the notes that ../router/update.sh leaves
notes=/var/lib/otium/router-update.json
asked=/var/lib/otium/router-asked # the owner asked for this one (agent-door.sh)
told=/var/lib/otium/router-told   # what they heard already: "IMAGE ENDING" per line

if [[ -e /run/otium-update-router ]]; then exit; fi # it's still at it
read -r image ended <<< "$(jq -r '.last // empty | "\(.to) \(.ended)"' $notes)"
if [[ $ended == trying ]]; then exit; fi # claim.sh finds out the end
if [[ -e $asked ]]; then
  # Reason: notes from before the question mean that the update didn't get as far as the router
  if [[ ! $notes -nt $asked ]]; then ended="not ready"; fi
else
  # After a normal night they hear only what matters to them, and once for each image
  case $ended in "went back" | "settings lost" | unclear) ;; *) exit 0 ;; esac
  if grep -qxF "$image $ended" $told 2> /dev/null; then exit; fi
fi

case $ended in
  updated)
    english="Your router is up to date. Wi-Fi and internet work."
    spanish="Tu router está actualizado. El wifi e internet funcionan."
    ;;
  "went back")
    english="An update of your router didn't work. It's as it was before."
    spanish="Una actualización de tu router no ha funcionado. Está como antes."
    ;;
  "settings lost")
    english="Your router forgot what you changed on it yourself. If your devices don't connect, use the Wi-Fi name and password on the label."
    spanish="Tu router ha olvidado lo que cambiaste en él. Si tus dispositivos no se conectan, usa el nombre y la contraseña del wifi que están en la etiqueta."
    ;;
  unclear)
    english="Your home couldn't see how an update of your router ended. If Wi-Fi and internet work, there's nothing to do."
    spanish="Tu casa no ha podido ver cómo ha terminado una actualización de tu router. Si el wifi e internet funcionan, no tienes que hacer nada."
    ;;
  "no internet")
    english="Your router wasn't updated, because there was no internet. Nothing changed."
    spanish="Tu router no se ha actualizado, porque no había internet. No ha cambiado nada."
    ;;
  *)
    english="Your router couldn't be updated. Nothing changed."
    spanish="No se ha podido actualizar tu router. No ha cambiado nada."
    ;;
esac
otium-matrix-account notice "$(jq -r .owner_login /var/lib/otium/home.json)" "router-$(date +%s)" "$english" "$spanish"
echo "$image $ended" >> $told
rm -f $asked
