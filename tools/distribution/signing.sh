#!/bin/bash
# Sourced by the three preview build entry points. Never downgrade a requested
# release to ad hoc signing, including when a CI variable expands to "".
case ${GUREUM_SIGNING-adhoc} in
  adhoc)
    if [[ -n ${GUREUM_SIGN_IDENTITY+x}${GUREUM_TEAM_ID+x}${GUREUM_PREVIOUS_IMK+x} ]]; then
      echo "Release signing inputs require GUREUM_SIGNING=developer-id." >&2
      exit 2
    fi
    ;;
  developer-id)
    if [[ ! ${GUREUM_SIGN_IDENTITY-} =~ ^[A-Fa-f0-9]{40}$ ||
          ! ${GUREUM_TEAM_ID-} =~ ^[A-Z0-9]{10}$ ]]; then
      echo "Set GUREUM_SIGN_IDENTITY to a 40-hex fingerprint and GUREUM_TEAM_ID to a 10-character Apple team ID." >&2
      exit 2
    fi
    if [[ ${GUREUM_PREVIOUS_IMK+x} && ( $GUREUM_PREVIOUS_IMK != /* || ! -d $GUREUM_PREVIOUS_IMK ) ]]; then
      echo "GUREUM_PREVIOUS_IMK must name the absolute path of a previously released input method." >&2
      exit 2
    fi
    ;;
  *) echo "GUREUM_SIGNING must be adhoc or developer-id." >&2; exit 2 ;;
esac

gureum_sign_code() {
  if [[ ${GUREUM_SIGNING-adhoc} == developer-id ]]; then
    /usr/bin/codesign --force --sign "$GUREUM_SIGN_IDENTITY" --options runtime --timestamp "$1"
  else
    /usr/bin/codesign --force --sign - --timestamp=none "$1"
  fi
}

gureum_verify_code() {
  local requirement='true'
  if [[ ${GUREUM_SIGNING-adhoc} == developer-id ]]; then
    # Apple TN3127: the Developer ID issuer, Application leaf and team must
    # match. An identifier on its own also matches ad hoc signatures.
    requirement="anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$GUREUM_TEAM_ID\""
  fi
  if [[ -n ${2-} ]]; then requirement="$requirement and identifier \"$2\""; fi
  /usr/bin/codesign --verify --deep --strict "-R=$requirement" "$1"
}

gureum_verify_imk() {
  local imk=$1
  gureum_verify_code "$imk" org.youknowone.inputmethod.Gureum.preview || return 1
  gureum_verify_code "$imk/Contents/Helpers/GureumSettings.app" org.youknowone.Gureum.preview.settings || return 1
  gureum_verify_code "$imk/Contents/Helpers/GureumFocus" || return 1
  gureum_verify_code "$imk/Contents/Frameworks/Hangul.framework"
}

# Match the installer's bidirectional identity preflight without running either
# app or inspecting TCC data.
gureum_matches_requirement() {
  local requirement
  requirement=$(/usr/bin/codesign -d -r- "$1" | /usr/bin/sed -n -E 's/^(# )?designated => //p') || return 1
  [[ -n "$requirement" ]] || { echo "Missing designated requirement." >&2; return 1; }
  /usr/bin/codesign --verify --strict "-R=$requirement" "$2"
}

gureum_verify_continuity() {
  local old=$1 new=$2
  gureum_verify_code "$old" org.youknowone.inputmethod.Gureum.preview || return 1
  gureum_verify_code "$new" org.youknowone.inputmethod.Gureum.preview || return 1
  gureum_matches_requirement "$old" "$new" || return 1
  gureum_matches_requirement "$new" "$old"
}
