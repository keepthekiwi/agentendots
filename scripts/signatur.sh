#!/bin/bash
# Eigenes Zertifikat zum Signieren des Lesers für Chat und Cowork.
#
# macOS knüpft die Erlaubnis für die Bedienungshilfen an die Signatur eines Programms. Ohne festes Zertifikat ändert
# sich die Signatur mit jedem neuen Bauen, und die Erlaubnis müsste jedes Mal neu erteilt werden. Mit diesem
# Zertifikat bleibt sie bestehen.
#
#   scripts/signatur.sh einrichten   Zertifikat erzeugen und in den Anmelde-Schlüsselbund legen (falls noch keins da ist)
#   scripts/signatur.sh entfernen    Zertifikat und Schlüssel wieder löschen
#   scripts/signatur.sh zeigen       zeigen, ob es da ist
#
# Das Zertifikat ist selbst erstellt, gilt zehn Jahre und taugt nur zum Signieren von Programmen auf diesem Mac.
# Niemand sonst vertraut ihm. Der private Schlüssel liegt nur im Schlüsselbund; die Datei dazu wird sofort gelöscht.
set -euo pipefail
NAME="AgentenDots Signatur (lokal)"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

vorhanden() { security find-identity -p codesigning 2>/dev/null | grep -qF "\"$NAME\""; }

case "${1:-zeigen}" in
    einrichten)
        if vorhanden; then echo "Zertifikat \"$NAME\" ist schon da."; exit 0; fi
        TMP="$(mktemp -d "${TMPDIR:-/tmp}/agentendots-signatur.XXXXXX")"
        trap 'rm -rf "$TMP"' EXIT
        chmod 700 "$TMP"
        umask 077
        cat >"$TMP/conf" <<CONF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
CONF
        openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -days 3650 -config "$TMP/conf" 2>/dev/null
        # "-T /usr/bin/codesign": Nur das Signierwerkzeug von macOS darf den Schlüssel ohne Rückfrage benutzen.
        security import "$TMP/key.pem" -k "$KEYCHAIN" -T /usr/bin/codesign >/dev/null
        security import "$TMP/cert.pem" -k "$KEYCHAIN" >/dev/null
        vorhanden && echo "Zertifikat \"$NAME\" eingerichtet." || { echo "Einrichten fehlgeschlagen" >&2; exit 1; }
        ;;
    entfernen)
        if vorhanden; then
            security delete-identity -c "$NAME" "$KEYCHAIN" >/dev/null
            echo "Zertifikat \"$NAME\" und sein Schlüssel sind gelöscht."
        else
            echo "Kein Zertifikat \"$NAME\" vorhanden."
        fi
        ;;
    zeigen)
        vorhanden && echo "Zertifikat \"$NAME\" ist eingerichtet." || echo "Kein Zertifikat \"$NAME\" vorhanden. Der Leser wird ohne feste Signatur gebaut."
        ;;
    *) echo "Aufruf: $0 einrichten|entfernen|zeigen" >&2; exit 2 ;;
esac
