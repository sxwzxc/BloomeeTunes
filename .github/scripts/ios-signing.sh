#!/usr/bin/env bash
set -euo pipefail
umask 077

fail() { printf '%s\n' "$1" >&2; exit 1; }

[[ ${RUNNER_TEMP:-} == /* && ${GITHUB_RUN_ID:-} =~ ^[0-9]+$ && ${GITHUB_RUN_ATTEMPT:-} =~ ^[0-9]+$ ]] ||
  fail 'Expected a GitHub Actions macOS runner.'
state="$RUNNER_TEMP/bloomee-ios-signing-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
keychain="$state/signing.keychain-db"
config=ios/Flutter/CI-Signing.xcconfig
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"

change_search_list() {
  python3 - "$state/original-keychains" "$@" <<'PY'
import shlex
import subprocess
import sys
from pathlib import Path

existing = shlex.split(Path(sys.argv[1]).read_text())
subprocess.run(["security", "list-keychains", "-d", "user", "-s", *sys.argv[2:], *existing], check=True)
PY
}

prepare() {
  case "${IOS_EXPORT_METHOD:-}" in
    release-testing|debugging|app-store-connect) ;;
    *) fail 'Select a supported IPA export method.' ;;
  esac
  [[ ${IOS_BUNDLE_ID:-} =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]] || fail 'Invalid bundle_id.'
  [[ -n ${IOS_CERTIFICATE_BASE64:-} ]] || fail 'Set IOS_CERTIFICATE_BASE64 in Actions secrets.'
  [[ -n ${IOS_CERTIFICATE_PASSWORD+x} && -n $IOS_CERTIFICATE_PASSWORD ]] || fail 'Set IOS_CERTIFICATE_PASSWORD in Actions secrets.'
  [[ -n ${IOS_PROVISIONING_PROFILE_BASE64:-} ]] || fail 'Set IOS_PROVISIONING_PROFILE_BASE64 in Actions secrets.'
  [[ ! -e "$config" && ! -L "$config" ]] || fail 'A CI-Signing.xcconfig already exists; refusing to overwrite it.'
  mkdir "$state"

  printf '%s' "$IOS_CERTIFICATE_BASE64" | base64 -D > "$state/certificate.p12"
  printf '%s' "$IOS_PROVISIONING_PROFILE_BASE64" | base64 -D > "$state/profile.mobileprovision"
  security cms -D -i "$state/profile.mobileprovision" > "$state/profile.plist"

  local password uuid profile
  password=$(openssl rand -hex 24)
  security list-keychains -d user > "$state/keychains-before"
  mv "$state/keychains-before" "$state/original-keychains"
  security create-keychain -p "$password" "$keychain"
  security set-keychain-settings -lut 7200 "$keychain"
  security unlock-keychain -p "$password" "$keychain"
  security import "$state/certificate.p12" -k "$keychain" -P "$IOS_CERTIFICATE_PASSWORD" \
    -T /usr/bin/codesign -T /usr/bin/security
  rm -f -- "$state/certificate.p12"
  security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" > /dev/null
  security find-identity -v -p codesigning "$keychain" > "$state/identities"

  uuid=$(python3 - "$state" <<'PY'
import datetime
import hashlib
import os
import plistlib
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
bundle = os.environ["IOS_BUNDLE_ID"]
method = os.environ["IOS_EXPORT_METHOD"]
profile = plistlib.loads((root / "profile.plist").read_bytes())
entitlements = profile.get("Entitlements", {})
if "iOS" not in profile.get("Platform", []) or entitlements.get("application-identifier", "").partition(".")[2] != bundle:
    sys.exit("The provisioning profile must be for the exact iOS bundle_id selected in the workflow.")
expiration = profile.get("ExpirationDate")
if not expiration or expiration.replace(tzinfo=datetime.timezone.utc) <= datetime.datetime.now(datetime.timezone.utc):
    sys.exit("The iOS provisioning profile has expired or is missing an expiration date.")
teams = profile.get("TeamIdentifier", [])
uuid = profile.get("UUID", "")
if (len(teams) != 1 or not re.fullmatch(r"[A-Z0-9]{10}", teams[0])
        or not re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", uuid)):
    sys.exit("The provisioning profile has an invalid team ID or UUID.")
team = teams[0]
devices = bool(profile.get("ProvisionedDevices"))
development = bool(entitlements.get("get-task-allow"))
if profile.get("ProvisionsAllDevices") or (devices, development) != {
    "debugging": (True, True), "release-testing": (True, False), "app-store-connect": (False, False),
}[method]:
    sys.exit("The provisioning profile type does not match ipa_export.")
allowed = {hashlib.sha1(cert).hexdigest().upper() for cert in profile.get("DeveloperCertificates", [])}
installed = re.findall(r'^\s*\d+\) ([0-9A-Fa-f]{40})\s', (root / "identities").read_text(), re.MULTILINE)
identity = next((value.upper() for value in installed if value.upper() in allowed), None)
if not identity:
    sys.exit("The .p12 must contain a valid certificate and private key authorized by the provisioning profile.")

(root / "ExportOptions.plist").write_bytes(plistlib.dumps({
    "method": method,
    "destination": "export",
    "teamID": team,
    "signingStyle": "manual",
    "signingCertificate": identity,
    "provisioningProfiles": {bundle: uuid},
    "manageAppVersionAndBuildNumber": False,
}))
(root / "CI-Signing.xcconfig").write_text(
    f"BLOOMEE_IOS_BUNDLE_ID = {bundle}\n"
    "CODE_SIGN_STYLE = Manual\n"
    f"DEVELOPMENT_TEAM = {team}\n"
    f"CODE_SIGN_IDENTITY[sdk=iphoneos*] = {identity}\n"
    f"PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*] = {uuid}\n",
    encoding="ascii",
)
print(uuid)
PY
  )

  mkdir -p "$profiles"
  profile="$profiles/$uuid.mobileprovision"
  if [[ -e "$profile" || -L "$profile" ]]; then
    cmp -s "$state/profile.mobileprovision" "$profile" || fail 'The runner already has a different profile with this UUID.'
  else
    printf '%s\n' "$profile" > "$state/installed-profile"
    cp "$state/profile.mobileprovision" "$profile"
  fi
  change_search_list "$keychain"
  # Link only our generated config; a pre-existing local config is never replaced.
  ln -s "$state/CI-Signing.xcconfig" "$config"
}

cleanup() {
  [[ -d "$state" ]] || return 0
  local result=0 profile
  if [[ -L "$config" && $(readlink "$config") == "$state/CI-Signing.xcconfig" ]]; then
    rm -f -- "$config" || result=1
  fi
  if [[ -f "$state/installed-profile" ]]; then
    IFS= read -r profile < "$state/installed-profile"
    rm -f -- "$profile" || result=1
  fi
  if [[ -f "$keychain" ]]; then
    security delete-keychain "$keychain" || result=1
  fi
  if [[ -f "$state/original-keychains" ]]; then
    change_search_list || result=1
  fi
  rm -rf -- "$state" || result=1
  return "$result"
}

case "${1:-}" in
  prepare) prepare ;;
  cleanup) cleanup ;;
  *) fail 'Usage: ios-signing.sh prepare|cleanup' ;;
esac
