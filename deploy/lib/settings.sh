# shellcheck shell=bash
# What each setting typed by hand may be. Setup, `mila config set` and doctor
# all ask here, so that a wrong value is turned down where it is typed, in words
# that say what to type instead.

CLEANED='' WRONG=''

# Not shown while it is typed, or in a message.
is_secret() {
  case $1 in
    *_KEY | *_KEY_ID | *_TOKEN | *_SECRET | *_PASS | ALERT_WEBHOOK_URL | BACKUP_PING_URL) return 0 ;;
  esac
  return 1
}

# The settings a person types: those above "Generated" in env.example.
typed_settings() {
  sed -n '/^# -- Your answers/,/^# -- Generated/s/^\([A-Z0-9_]*\)=.*/\1/p' "$MILA_DEPLOY/env.example"
}

default_setting() { sed -n "s/^$1='\(.*\)'\$/\1/p" "$MILA_DEPLOY/env.example"; }

wrong() {
  WRONG=$1
  return 1
}

# need <pattern> <what to type>: CLEANED has to match.
need() { [[ $CLEANED =~ $1 ]] || wrong "$2"; }

trimmed() {
  local value=$1
  value=${value#"${value%%[![:space:]]*}"}
  printf '%s' "${value%"${value##*[![:space:]]}"}"
}

EMAIL_PATTERN='^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'
DOMAIN_PATTERN='^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$'
WORD_PATTERN='^[^[:space:]]+$'

valid_email() { [[ $1 =~ $EMAIL_PATTERN ]]; }

# A phone number with its country code. A plain Indian mobile gets +91: without
# it, the on-call text goes to another country.
one_phone() {
  local number=${1//[ ().-]/}
  if [[ $number =~ ^[6-9][0-9]{9}$ ]]; then
    number=+91$number
  elif [[ $number =~ ^0[6-9][0-9]{9}$ ]]; then
    number=+91${number:1}
  elif [[ $number =~ ^91[6-9][0-9]{9}$ ]]; then
    number=+$number
  elif [[ $number == 00* ]]; then
    number=+${number:2}
  fi
  ITEM=$number
  if [[ $number == +91* ]]; then
    [[ $number =~ ^\+91[6-9][0-9]{9}$ ]] ||
      wrong "'$1' is not a mobile number: type the 10 digits, like 9812345678, or +919812345678 (commas between numbers)"
  else
    [[ $number =~ ^\+[1-9][0-9]{7,14}$ ]] ||
      wrong "'$1' is not a phone number: type +91 and the 10 digits, like +919812345678 (commas between numbers)"
  fi
}

one_email() {
  ITEM=${1#mailto:}
  valid_email "$ITEM" || wrong "'$1' is not an email address: type one like name@example.in (commas between addresses)"
}

one_fingerprint() {
  ITEM=${1^^}
  [[ $ITEM =~ ^([0-9A-F]{2}:){31}[0-9A-F]{2}$ ]] ||
    wrong "type the SHA-256 fingerprint: 32 pairs like AA:BB:CC with colons between"
}

one_app_id() {
  ITEM=$1
  [[ $ITEM =~ ^[A-Z0-9]{10}\.[A-Za-z0-9.-]+$ ]] ||
    wrong "type TEAMID.bundle.id: the 10 letters of the Apple team, a dot, then the app's id"
}

# clean_list <check of one item> <comma separated value>
clean_list() {
  local check=$1 item out=''
  local -a items
  IFS=, read -r -a items <<<"$2"
  for item in "${items[@]}"; do
    item=$(trimmed "$item")
    [ -n "$item" ] || continue
    "$check" "$item" || return 1
    out+=${out:+,}$ITEM
  done
  CLEANED=$out
}

# clean_setting KEY VALUE: CLEANED is the value as it should be kept. Fails, with
# what to type in WRONG, if VALUE can't be it. Empty always passes: whether a
# setting may be left out is the caller's business.
clean_setting() {
  local key=$1 value word
  value=$(trimmed "$2")
  # shellcheck disable=SC2034  # WRONG is read by whoever asked
  CLEANED=$value WRONG=''
  [ -n "$value" ] || return 0
  case $key in
    PRIVACY_NAME | GRIEVANCE_NAME | SMTP_SENDER_NAME | LEGAL_ENTITY_NAME | LEGAL_ENTITY_ADDRESS | \
      LEGAL_COURT_CITY | LEGAL_HOSTING | LEGAL_IDENTITY_PROVIDER | LEGAL_PHOTO_PROVIDER)
      # A plain apostrophe would end the value in the settings file.
      CLEANED=${value//"$QUOTE"/’}
      [ ${#value} -ge 2 ] || wrong "type it in words"
      return
      ;;
  esac
  [[ $value != *"$QUOTE"* ]] || {
    wrong "it can't contain a ' mark: copy it again without quote marks"
    return 1
  }
  case $key in
    MILA_DOMAIN | MILA_API_DOMAIN)
      value=${value,,}
      value=${value#http://}
      value=${value#https://}
      value=${value%%/*}
      CLEANED=${value%.}
      need "$DOMAIN_PATTERN" "type just the name, like mila.example.in: no https://, no spaces, nothing after it"
      ;;
    MILA_MODE)
      CLEANED=${value,,}
      case $CLEANED in
        tunnel | public) ;;
        # Only --internal-tls sets this.
        internal) [ "$(cfg MILA_MODE)" = internal ] || wrong "type tunnel or public" ;;
        *) wrong "type tunnel or public" ;;
      esac
      ;;
    TUNNEL_TOKEN)
      # The whole install command Cloudflare shows may be pasted.
      local -a words
      read -r -a words <<<"$value"
      for word in "${words[@]}"; do
        [[ $word != eyJ* ]] || CLEANED=$word
      done
      need '^eyJ[A-Za-z0-9+/_=-]{20,}$' "paste the tunnel's token: the long text starting eyJ that Cloudflare shows"
      ;;
    OWNER_EMAIL | SUPPORT_EMAIL | PRIVACY_EMAIL | GRIEVANCE_EMAIL | SMTP_ADMIN_EMAIL)
      CLEANED=${value#mailto:}
      need "$EMAIL_PATTERN" "type an email address, like name@example.in"
      ;;
    EMAIL_FROM)
      [[ $value =~ $EMAIL_PATTERN || $value =~ ^[^\<\>]+\<[^\<\>@[:space:]]+@[^\<\>@[:space:]]+\>$ ]] ||
        wrong "type an email address, like mila@example.in, or Mila <mila@example.in>"
      ;;
    ONCALL_EMAILS) clean_list one_email "$value" ;;
    ONCALL_PHONES) clean_list one_phone "$value" ;;
    ANDROID_CERT_SHA256) clean_list one_fingerprint "$value" ;;
    APPLE_APP_ID) clean_list one_app_id "$value" ;;
    ALERT_WEBHOOK_URL | BACKUP_PING_URL)
      need '^https?://[^[:space:]]+$' "type the whole address, starting with https://"
      ;;
    ANDROID_APK_URL)
      need '^(https?://|/)[^[:space:]]+$' "type the whole address of the .apk file, starting with https://"
      ;;
    ANDROID_APK_VERSION) need '^[0-9A-Za-z.+-]{1,32}$' "type the version number, like 1.0.0" ;;
    ANDROID_APK_SIZE) need '^[1-9][0-9]*$' "type the file's size in bytes, digits only" ;;
    ANDROID_APK_SHA256)
      CLEANED=${value,,}
      need '^[0-9a-f]{64}$' "type the 64 characters that 'sha256sum' prints for the .apk file"
      ;;
    ANDROID_PACKAGE)
      need '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$' "type the app's package name: words with dots between, no spaces"
      ;;
    LEGAL_APPROVED)
      CLEANED=${value,,}
      need '^yes$' "type yes once a lawyer has approved the texts, or nothing"
      ;;
    LEGAL_BLANKS)
      CLEANED=${value,,}
      need '^allow$' "type allow, or nothing"
      ;;
    BACKUP_LOCAL) need '^/' "type a folder's full path, starting with /" ;;
    BACKUP_OFFSITE)
      need '^(/.*|s3:(https?://)?[A-Za-z0-9.-]+(:[0-9]+)?/[^[:space:]]+)$' \
        "type a folder's full path starting with /, or a bucket as s3:https://<endpoint>/<bucket>"
      ;;
    BACKUP_S3_* | CASHFREE_CLIENT_* | TWILIO_AUTH_TOKEN | RAZORPAY_*_SECRET | SMTP_USER)
      need "$WORD_PATTERN" "it can't contain spaces: copy it again"
      ;;
    SMS_PROVIDER)
      CLEANED=${value,,}
      need '^(msg91|twilio)$' "type msg91 or twilio"
      ;;
    MSG91_AUTH_KEY) need '^[^[:space:]]{8,}$' "copy the auth key from MSG91: no spaces" ;;
    MSG91_OTP_TEMPLATE_ID | MSG91_ALERT_TEMPLATE_ID | SMS_TEMPLATE_*)
      need '^[A-Za-z0-9_-]{4,64}$' "copy the template's id from MSG91: letters and digits, no spaces (not the message text)"
      ;;
    MSG91_OTP_VAR) need '^[A-Za-z0-9_]+$' "type the variable's name in the template, like otp" ;;
    TWILIO_ACCOUNT_SID) need '^AC[0-9a-fA-F]{32}$' "copy the Account SID: it starts AC" ;;
    TWILIO_MESSAGING_SERVICE_SID) need '^MG[0-9a-fA-F]{32}$' "copy the Messaging Service SID: it starts MG" ;;
    VERIFICATION_PROVIDER)
      CLEANED=${value,,}
      case $CLEANED in
        manual | cashfree) ;;
        sandbox) internal_mode || wrong "type manual or cashfree" ;;
        *) wrong "type manual or cashfree" ;;
      esac
      ;;
    CASHFREE_ENV)
      CLEANED=${value,,}
      need '^sandbox$' "type sandbox to try it, or nothing for the real system"
      ;;
    PHOTO_MODERATION)
      CLEANED=${value,,}
      need '^(manual|rekognition)$' "type manual or rekognition"
      ;;
    AWS_REGION) need '^[a-z]{2}(-[a-z]+)+-[0-9]$' "type a region like ap-south-1" ;;
    AWS_ACCESS_KEY_ID) need '^[A-Z0-9]{16,128}$' "copy the access key id: capital letters and digits" ;;
    AWS_SECRET_ACCESS_KEY) need '^[^[:space:]]{16,}$' "copy the secret access key: no spaces" ;;
    ANTHROPIC_API_KEY) need '^sk-ant-[A-Za-z0-9_-]{8,}$' "copy the whole key: it starts sk-ant-" ;;
    OPENAI_API_KEY) need '^sk-[A-Za-z0-9_-]{8,}$' "copy the whole key: it starts sk-" ;;
    RAZORPAY_KEY_ID) need '^rzp_(live|test)_[A-Za-z0-9]+$' "copy the key id: it starts rzp_live_ or rzp_test_" ;;
    RESEND_API_KEY) need '^re_[A-Za-z0-9_-]{8,}$' "copy the whole key: it starts re_" ;;
    NOTE_MODEL | CHAT_SCREEN_MODEL) need '^[A-Za-z0-9._:-]+$' "copy the model's id: no spaces" ;;
    SMTP_HOST)
      CLEANED=${value#smtp://}
      need '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$' \
        "type only the mail server's name, like smtp.gmail.com (the port is asked separately)"
      ;;
    SMTP_PORT)
      need '^[1-9][0-9]{0,4}$' "type the port number in digits, usually 587 (zero, not the letter O)" &&
        { [ "$CLEANED" -le 65535 ] || wrong "a port is at most 65535; it is usually 587"; }
      ;;
    SENTRY_DSN | APP_SENTRY_DSN)
      need '^https://[^[:space:]/]+/[^[:space:]]+$' "copy the whole DSN from Sentry, starting with https://"
      ;;
  esac
}

# Whether a folder is on the same disk as Mila's data.
same_disk() {
  local data
  data=$(cfg MILA_DATA)
  data=${data:-/srv/mila}
  # Not made yet on a first install.
  while [ ! -e "$data" ]; do data=$(dirname "$data"); done
  [ "$(stat -c %d "$1")" = "$(stat -c %d "$data")" ]
}

# What can only be checked while someone is there to put it right.
check_place() {
  local key=$1 value=$2
  [ "$key" = BACKUP_OFFSITE ] || return 0
  [[ -n $value && $value != s3:* ]] || return 0
  if [ ! -d "$value" ]; then
    wrong "there is no folder $value: mount the disk or share first, make the folder on it, then type its path"
  elif ! internal_mode && same_disk "$value"; then
    wrong "$value is on this PC's own disk, so it would be lost with it: type a folder on another disk or a network share"
  fi
}

mail_server_answers() {
  internal_mode && return 0
  # shellcheck disable=SC2016  # expanded by the inner shell
  timeout 10 bash -c 'exec 3<>"/dev/tcp/$0/$1"' "$(cfg SMTP_HOST)" "$(cfg SMTP_PORT)" 2>/dev/null
}

check_mail_server() {
  [ -n "$(cfg SMTP_HOST)" ] || return 0
  mail_server_answers ||
    warn "nothing answers at $(cfg SMTP_HOST) port $(cfg SMTP_PORT): check both (sudo mila config set SMTP_HOST or SMTP_PORT)"
}
