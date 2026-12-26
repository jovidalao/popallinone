#!/bin/zsh
# One-time maintainer setup: checks the Developer ID certificate and the notarization key, then stores them as
# secrets of the `release` environment on GitHub (used by .github/workflows/release.yml). Nothing is written to disk.
set -euo pipefail

REPO="${1:-jovidalao/popallinone}"

newest() { ls -t ${~1} 2>/dev/null | head -1 || true; }
ask_file() { # label, default
    local answer
    read -r "answer?$1${2:+ [$2]}: "
    answer="${answer:-$2}"
    answer="${answer/#\~/$HOME}"
    [[ -f "$answer" ]] || { echo "✗ File not found: $answer" >&2; exit 1; }
    REPLY="$answer"
}

gh auth status >/dev/null || { echo "✗ Run 'gh auth login' first." >&2; exit 1; }

echo "1/3 Developer ID Application certificate (.p12 exported from Keychain Access)"
ask_file "    .p12 file" "$(newest "$HOME/Downloads/*.p12")"; P12="$REPLY"
read -rs "P12_PASSWORD?    Password you chose when exporting: "; echo
export P12_PASSWORD
SUBJECT="$(/usr/bin/openssl pkcs12 -in "$P12" -passin env:P12_PASSWORD -nokeys -clcerts 2>/dev/null | /usr/bin/openssl x509 -noout -subject 2>/dev/null)" \
    || { echo "✗ Wrong password, or not a .p12 file." >&2; exit 1; }
[[ "$SUBJECT" == *"Developer ID Application"* ]] || { echo "✗ This is not a Developer ID Application certificate: $SUBJECT" >&2; exit 1; }
/usr/bin/openssl pkcs12 -in "$P12" -passin env:P12_PASSWORD -nocerts -nodes 2>/dev/null | grep -q "PRIVATE KEY" \
    || { echo "✗ The .p12 has no private key. Export the certificate together with its key." >&2; exit 1; }
echo "    ✓ $SUBJECT"

echo "2/3 App Store Connect API key (used only for notarization)"
ask_file "    AuthKey_XXXX.p8 file" "$(newest "$HOME/Downloads/AuthKey_*.p8")"; P8="$REPLY"
KEY_ID="${${P8:t:r}#AuthKey_}"
read -r "answer?    Key ID [$KEY_ID]: "; KEY_ID="${answer:-$KEY_ID}"
read -r "ISSUER_ID?    Issuer ID (UUID shown above the key list): "
xcrun notarytool history --key "$P8" --key-id "$KEY_ID" --issuer "$ISSUER_ID" >/dev/null \
    || { echo "✗ Apple rejected this key. Check the Key ID and the Issuer ID." >&2; exit 1; }
echo "    ✓ Apple accepted the key"

echo "3/3 Saving to GitHub ($REPO, environment: release)"
base64 -i "$P12" | gh secret set DEVELOPER_ID_P12_BASE64 --repo "$REPO" --env release
print -rn -- "$P12_PASSWORD" | gh secret set DEVELOPER_ID_P12_PASSWORD --repo "$REPO" --env release
base64 -i "$P8" | gh secret set NOTARY_KEY_P8_BASE64 --repo "$REPO" --env release
print -rn -- "$KEY_ID" | gh secret set NOTARY_KEY_ID --repo "$REPO" --env release
print -rn -- "$ISSUER_ID" | gh secret set NOTARY_ISSUER_ID --repo "$REPO" --env release

echo "✓ Done. Move the .p12 and .p8 files to a safe backup and remove them from Downloads."
