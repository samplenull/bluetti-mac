# Local macOS signing for development

Ad-hoc signatures identify a particular build, so rebuilding can invalidate the
authorization previously granted to the app. A persistent local code-signing
identity keeps its designated requirement stable across builds with the same
bundle identifier. Keychain and privacy permissions still follow macOS policy;
the first migration from ad-hoc signing may require authorization again.

No paid Apple Developer membership is needed for this local workflow.

## One-time setup

1. Open Keychain Access (Spotlight).
2. Choose Keychain Access → Certificate Assistant → Create a Certificate.
3. Name it **Local macOS Development**, select **Self Signed Root** as the
   identity type and **Code Signing** as the certificate type.
4. Enable **Let me override defaults** to set a longer validity period
   (for example, 3650 days). Use the login keychain and keep the other
   appropriate defaults. Keep the private key in your own keychain.
5. Check the identity in Terminal:

   ~~~bash
   security find-identity -v -p codesigning
   ~~~

   If the identity is not valid, inspect its certificate and private key in
   Keychain Access. If trust is required, restrict it to code signing rather
   than enabling trust for unrelated purposes.

6. Save its 40-character SHA-1 fingerprint (not a secret) in the common
   local configuration. This command selects the exact certificate name
   and refuses to select an ambiguous match:

   ~~~bash
   (
     set -euo pipefail
     identity="$(security find-identity -v -p codesigning |
       awk '/"Local macOS Development"$/ { print $2 }')"
     if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
       echo "Expected exactly one valid Local macOS Development identity." >&2
       exit 1
     fi
     config="${XDG_CONFIG_HOME:-$HOME/.config}/local-macos-signing"
     mkdir -p "$config"
     printf '%s\n' "$identity" > "$config/identity"
   )
   ~~~

The fingerprint is only an identifier; do not export or commit the private key.
If macOS asks to authorize codesign to use the private key, confirm only if
the request is expected.

## Everyday development

~~~bash
./scripts/build-app.sh
open "build/Bluetti Monitor.app"
~~~

The script uses the configured identity automatically for local builds.
The bundle identifier remains unchanged. On the first locally signed launch, grant Bluetooth access if prompted.
Starting with 1.3.1, Telegram credentials use a local owner-only plaintext
configuration file independently of the signature. A prior Keychain token may
require one last authorization for migration; see the README.

Quit the running app before replacing it. Verify the designated requirement
after two different builds:

~~~bash
codesign -d -r- "build/Bluetti Monitor.app"
codesign --verify --strict "build/Bluetti Monitor.app"
~~~

The designated requirement should stay the same. Bluetooth and other system
authorization must still be verified on the actual Mac; there is no guarantee
that every macOS permission will survive every kind of update.

The configuration is shared by convention and can be reused by other
projects that implement the same lookup, without sharing app bundle IDs or
Keychain items. Keep the same certificate/private key across builds.
Replacing or expiring the identity may require reauthorization.

## Distribution

~~~bash
UNIVERSAL=1 ./scripts/build-app.sh
~~~

Universal builds and explicit RELEASE=1 builds ignore the local certificate
and retain the existing ad-hoc distribution signature unless an explicit
SIGN_IDENTITY is supplied. The local certificate produces a separate
BluettiMonitor-<version>-local.zip archive. Do not publish that ZIP.
Developer ID signing and notarization remain a separate optional workflow.

References: [Apple Code Signing Tasks](https://developer.apple.com/library/archive/documentation/Security/Conceptual/CodeSigningGuide/Procedures/Procedures.html),
[TN3127: Inside Code Signing Requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/).
