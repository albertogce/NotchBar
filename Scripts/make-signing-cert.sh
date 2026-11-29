#!/usr/bin/env bash
# Fabrica una identidad de firma propia y estable, «NotchBar Signing», en el llavero de inicio de
# sesión. Sustituye a la firma *ad-hoc* a efectos de permisos: con ad-hoc el cdhash cambia en cada
# build y macOS retira Accesibilidad en cada actualización; con certificado, el requisito designado
# del binario es el ancla del certificado, así que los permisos TCC sobreviven a las versiones.
#
# Se ejecuta una sola vez por Mac, por el usuario (puede pedir la contraseña del llavero al importar
# y al confiar). No necesita sudo ni cuenta de desarrollador: la app sigue sin notariar y Gatekeeper
# avisará la primera vez en cada equipo igual que antes.
set -euo pipefail

CN="NotchBar Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if security find-certificate -c "$CN" "$KEYCHAIN" >/dev/null 2>&1; then
  # Re-ejecución: el certificado ya vale (regenerarlo invalidaría los permisos concedidos con la
  # firma anterior), así que solo se vuelve a aplicar la confianza, que es lo que puede haber
  # fallado la primera vez.
  security find-certificate -c "$CN" -p "$KEYCHAIN" > "$WORK/cert.pem"
  security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK/cert.pem"
  echo "El certificado ya existía: confianza re-aplicada. Compruébalo con:"
  echo "  security find-identity -p codesigning | grep \"$CN\"   (debe salir sin CSSMERR_TP_NOT_TRUSTED)"
  exit 0
fi

# X509 autofirmado con los tres excesos que exige codesign: uso digitalSignature, EKU codeSigning
# y CA:FALSE. Diez años de validez para que ninguna actualización se quede fuera.
openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" \
  -subj "/CN=$CN/O=dev.notchbar/C=ES" \
  -addext "basicConstraints=critical,CA:FALSE" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=codeSigning"

# La contraseña del p12 es efímera: solo vive entre el export y el import de este script.
openssl pkcs12 -export -out "$WORK/notchbar-signing.p12" \
  -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -passout pass:notchbar

# `-T /usr/bin/codesign`: la clave privada queda accesible solo para codesign, sin prompts por firma.
security import "$WORK/notchbar-signing.p12" -k "$KEYCHAIN" -P notchbar -T /usr/bin/codesign

# Confianza en el dominio de usuario (sin `-d`, que sería el store del sistema y pediría sudo).
# `trustRoot` es el único resultado válido para el store de usuario: `trustAsRoot` lo rechaza
# SecTrustSettingsSetTrustSettings con «One or more parameters… not valid» (medido en campo).
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK/cert.pem"

echo "Listo. Compruébalo con:"
echo "  security find-identity -p codesigning | grep \"$CN\""
echo "A partir de ahora build.sh y package.sh firman con «$CN» automáticamente."
