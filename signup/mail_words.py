"""What the mail page says (mail_page.py), in English and Spanish."""

ADDRESS = """<h1>{title}</h1><p>{message}</p><form method="post" action="/mail/address">
<label>{address_label} <input type="email" name="address" value="{address}" autocomplete="email" required></label><button>{next}</button></form>"""
CONNECT = """<h1>{title}</h1><p><strong>{message}</strong></p><p>{steps}</p><form method="post" action="/mail/connect">
<input type="hidden" name="address" value="{address}">{server_field}
<label>{secret_label} <input type="password" name="secret" autocomplete="off" required></label><button>{connect}</button></form>
<p>{strangers}</p><p><a href="/mail">{other_address}</a></p>"""
SERVER_FIELD = """<label>{server_label} <input name="server" value="{server}" autocapitalize="off" required></label>"""
NOT_YET = """<h1>{title}</h1><p>{microsoft}</p><p><a href="/mail">{other_address}</a></p>"""
CONNECTED = """<h1>{title}</h1><p>{connected}</p><p>{strangers}</p>
<form method="post" action="/mail/disconnect"><button>{disconnect}</button></form><p>{disconnect_means}</p>"""

ENGLISH = {
    "language": "en", "title": "Your mail", "address_label": "Your mail address", "next": "Next", "connect": "Connect",
    "hello": "Mercury can read your mail, find things in it and write drafts. It can't send or delete anything.",
    "no_address": "That doesn't look like a mail address.",
    "secret_label": "Password for {address}", "app_secret_label": "App password", "other_address": "Use another address",
    "strangers": "Anyone can write to you, also someone who tries to trick Mercury. So read a draft before you send it.",
    "connected": "Mercury can read {address}.", "disconnect": "Disconnect",
    "disconnect_means": "Your home forgets this mailbox and its password. Your mail stays where it is.",
    "refused": "{address} didn't take that password.",
    "refused_other": "{address} didn't take that password. Your provider may want an app password, or have IMAP switched off.",
    "down": "The mail server doesn't answer. Try again in a few minutes.",
    "offline": "Your home can't reach the internet right now. Try again in a few minutes.",
    "unsaved": "Your home couldn't save it. Try again.",
    "server_label": "Mail server (IMAP)",
    "google": 'Google gives an app a password of its own. <a href="https://myaccount.google.com/apppasswords" target="_blank">Make one here</a> '
              "and type its 16 letters below. If you can't find it: it needs 2-Step Verification, and it doesn't exist for most work and "
              "school accounts, with Advanced Protection, or when 2-Step Verification only uses security keys.",
    "icloud": 'Apple gives an app a password of its own. <a href="https://account.apple.com/account/manage" target="_blank">Sign in here</a>, open '
              "App-Specific Passwords, make one and type it below. It needs two-factor authentication. "
              "If your address has your own domain, use your @icloud.com address instead.",
    "microsoft": "Outlook, Hotmail, Live and Microsoft 365 don't work here.",
    "": "",
    "unknown": "Your home couldn't find the server for {address}. If the address is right, look in your provider's help for its IMAP server.",
}
SPANISH = {
    "language": "es", "title": "Tu correo", "address_label": "Tu dirección de correo", "next": "Siguiente", "connect": "Conectar",
    "hello": "Mercury puede leer tu correo, buscar en él y escribir borradores. No puede enviar ni borrar nada.",
    "no_address": "Eso no parece una dirección de correo.",
    "secret_label": "Contraseña de {address}", "app_secret_label": "Contraseña de aplicación", "other_address": "Usar otra dirección",
    "strangers": "Cualquiera puede escribirte, también alguien que intente engañar a Mercury. Por eso, lee cada borrador antes de enviarlo.",
    "connected": "Mercury puede leer {address}.", "disconnect": "Desconectar",
    "disconnect_means": "Tu casa olvida este buzón y su contraseña. Tu correo se queda donde está.",
    "refused": "{address} no aceptó esa contraseña.",
    "refused_other": "{address} no aceptó esa contraseña. Puede que tu proveedor pida una contraseña de aplicación o tenga IMAP desactivado.",
    "down": "El servidor de correo no responde. Inténtalo de nuevo en unos minutos.",
    "offline": "Tu casa no tiene conexión a internet ahora mismo. Inténtalo de nuevo en unos minutos.",
    "unsaved": "Tu casa no pudo guardarla. Inténtalo de nuevo.",
    "server_label": "Servidor de correo (IMAP)",
    "google": 'Google da a cada aplicación su propia contraseña. <a href="https://myaccount.google.com/apppasswords" target="_blank">Crea una aquí</a> '
              "y escribe abajo sus 16 letras. Si no la encuentras: necesita la verificación en dos pasos, y no existe para la mayoría de las "
              "cuentas de trabajo o escuela, con Protección Avanzada, ni si la verificación en dos pasos solo usa llaves de seguridad.",
    "icloud": 'Apple da a cada aplicación su propia contraseña. <a href="https://account.apple.com/account/manage" target="_blank">Inicia sesión aquí</a>, '
              "abre Contraseñas para apps, crea una y escríbela abajo. Necesita la autenticación de dos factores. "
              "Si tu dirección tiene tu propio dominio, usa tu dirección @icloud.com.",
    "microsoft": "Outlook, Hotmail, Live y Microsoft 365 no funcionan aquí.",
    "": "",
    "unknown": "Tu casa no encontró el servidor de {address}. Si la dirección es correcta, busca en la ayuda de tu proveedor su servidor IMAP.",
}
