# The reasons and app names our scripts put into a message, in Spanish. What another program says itself stays as it is.
spanish_day() { # a file, for the day it was last changed. Reason: 3/1 is another day in the US than in Spain
  local months=(enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre)
  echo "$(date -r "$1" +%-d) de ${months[$(date -r "$1" +%-m) - 1]}"
}

in_spanish() { # a reason, or a list of apps
  case $1 in
    "it never ran") echo "la copia no se ha ejecutado" ;;
    "its drive wasn't plugged in") echo "su disco no estaba conectado" ;;
    "its drive was unplugged halfway") echo "su disco se desconectó a medias" ;;
    "the storage service refused the key") echo "el servicio de almacenamiento rechazó la clave" ;;
    "the storage service has no bucket with that name") echo "el servicio de almacenamiento no tiene ningún bucket con ese nombre" ;;
    "the backup's storage is full") echo "el almacenamiento de la copia está lleno" ;;
    "part of the backup is damaged") echo "una parte de la copia está dañada" ;;
    "this home lives on another server now"*) echo "esta casa funciona ahora en otro servidor, así que este ya no hace copias; apágalo" ;;
    "a backup is running there"*) echo "ya hay una copia en marcha" ;;
    "the password doesn't open that backup") echo "la contraseña no abre esa copia" ;;
    "the storage service doesn't answer") echo "el servicio de almacenamiento no responde" ;;
    "there's no backup there") echo "ahí no hay ninguna copia" ;;
    "it couldn't copy: "*) echo "no pudo copiar: $(in_spanish "${1#*: }")" ;;
    "the new release couldn't be downloaded") echo "no se pudo descargar la versión nueva" ;;
    "its apps couldn't be checked") echo "no se pudieron comprobar sus aplicaciones" ;;
    "less than 20 GB is free on its drive") echo "quedan menos de 20 GB libres en su disco" ;;
    "the new release couldn't be prepared") echo "no se pudo preparar la versión nueva" ;;
    "restic says: "*) echo "$1" ;;
    *)
      sed -e 's/notifications/notificaciones/; s/documents/documentos/; s/calendar/calendario/; s/health/salud/; s/agents/asistentes/' \
        -e 's/sign-up/alta de teléfonos/; s/passwords (they kept changing)/contraseñas (cambiaban sin parar)/' <<< "$1"
      ;;
  esac
}
