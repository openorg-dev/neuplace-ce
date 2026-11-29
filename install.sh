#!/usr/bin/env bash
set -euo pipefail

ENV_FILE="${ENV_FILE:-.env}"
CE_VERSION_URL="${CE_VERSION_URL:-https://neuplace.app/ce/latest.json}"
VERSION_REF_ARG=""
UPDATER_REF_ARG=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --version-ref)
      if [ "$#" -lt 2 ] || [ -z "${2:-}" ]; then
        echo "Error: --version-ref requires a value (<version>@sha256:<64-hex>)." >&2
        exit 1
      fi
      VERSION_REF_ARG="$2"
      shift 2
      ;;
    --version-ref=*)
      VERSION_REF_ARG="${1#--version-ref=}"
      if [ -z "$VERSION_REF_ARG" ]; then
        echo "Error: --version-ref requires a value (<version>@sha256:<64-hex>)." >&2
        exit 1
      fi
      shift
      ;;
    --updater-ref)
      if [ "$#" -lt 2 ] || [ -z "${2:-}" ]; then
        echo "Error: --updater-ref requires a value (<version>@sha256:<64-hex>)." >&2
        exit 1
      fi
      UPDATER_REF_ARG="$2"
      shift 2
      ;;
    --updater-ref=*)
      UPDATER_REF_ARG="${1#--updater-ref=}"
      if [ -z "$UPDATER_REF_ARG" ]; then
        echo "Error: --updater-ref requires a value (<version>@sha256:<64-hex>)." >&2
        exit 1
      fi
      shift
      ;;
    -h|--help)
      cat >&2 <<'USAGE'
Usage: install.sh [--version-ref <vX.Y.Z@sha256:...> --updater-ref <vX.Y.Z@sha256:...>]

Options:
  --version-ref   Use an explicit digest-pinned CE app release reference instead of
                  fetching CE_VERSION_URL (https://neuplace.app/ce/latest.json).
  --updater-ref   Use an explicit digest-pinned CE updater reference (required when
                  --version-ref is provided).
USAGE
      exit 0
      ;;
    *)
      echo "Error: unknown argument '$1'." >&2
      exit 1
      ;;
  esac
done

if [ -n "$VERSION_REF_ARG" ] && [ -z "$UPDATER_REF_ARG" ]; then
  echo "Error: --updater-ref is required when --version-ref is specified." >&2
  exit 1
fi
if [ -z "$VERSION_REF_ARG" ] && [ -n "$UPDATER_REF_ARG" ]; then
  echo "Error: --version-ref is required when --updater-ref is specified." >&2
  exit 1
fi

if [ -e "$ENV_FILE" ]; then
  echo "Error: $ENV_FILE already exists. Remove or back it up before re-running install.sh." >&2
  exit 1
fi

required_cmds="openssl tr sed awk grep"
if [ -z "$VERSION_REF_ARG" ]; then
  required_cmds="$required_cmds curl jq"
fi

for cmd in $required_cmds; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: required command '$cmd' not found." >&2
    exit 1
  fi
done

resolve_version_refs() {
  local version_ref=""
  local updater_ref=""
  if [ -n "$VERSION_REF_ARG" ]; then
    version_ref="$(printf '%s' "$VERSION_REF_ARG" | tr -d '\r')"
    updater_ref="$(printf '%s' "$UPDATER_REF_ARG" | tr -d '\r')"
    if ! printf '%s' "$version_ref" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+@sha256:[a-f0-9]{64}$'; then
      echo "Error: invalid --version-ref '$version_ref'. Expected format: vX.Y.Z@sha256:<64-hex>." >&2
      exit 1
    fi
    if ! printf '%s' "$updater_ref" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+@sha256:[a-f0-9]{64}$'; then
      echo "Error: invalid --updater-ref '$updater_ref'. Expected format: vX.Y.Z@sha256:<64-hex>." >&2
      exit 1
    fi
    NEUPLACE_VERSION="$version_ref"
    NEUPLACE_UPDATER_VERSION="$updater_ref"
    return
  fi

  local manifest=""
  if ! manifest="$(curl -fsSL --proto '=https' --max-time 15 "$CE_VERSION_URL")"; then
    echo "Error: failed to fetch release manifest from $CE_VERSION_URL." >&2
    exit 1
  fi

  local rel_version=""
  local rel_digest=""
  local rel_updater_digest=""
  if ! rel_version="$(printf '%s' "$manifest" | jq -er '.version // empty' 2>/dev/null)" || \
     ! rel_digest="$(printf '%s' "$manifest" | jq -er '.digest // empty' 2>/dev/null)" || \
     ! rel_updater_digest="$(printf '%s' "$manifest" | jq -er '.updater_digest // empty' 2>/dev/null)"; then
    echo "Error: release manifest at $CE_VERSION_URL is not valid JSON with version, digest, and updater_digest." >&2
    exit 1
  fi

  if ! printf '%s' "$rel_version" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "Error: invalid version '$rel_version' in release manifest." >&2
    exit 1
  fi
  if ! printf '%s' "$rel_digest" | grep -Eq '^sha256:[a-f0-9]{64}$'; then
    echo "Error: invalid digest '$rel_digest' in release manifest." >&2
    exit 1
  fi
  if ! printf '%s' "$rel_updater_digest" | grep -Eq '^sha256:[a-f0-9]{64}$'; then
    echo "Error: invalid updater_digest '$rel_updater_digest' in release manifest." >&2
    exit 1
  fi

  NEUPLACE_VERSION="${rel_version}@${rel_digest}"
  NEUPLACE_UPDATER_VERSION="${rel_version}@${rel_updater_digest}"
}

resolve_version_refs

trim() {
  printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

prompt_line() {
  local prompt="$1"
  local default="${2:-}"
  local val=""

  if [ -n "$default" ]; then
    printf '%s [%s]: ' "$prompt" "$default" >&2
  else
    printf '%s: ' "$prompt" >&2
  fi

  if ! IFS= read -r val; then
    echo "" >&2
    echo "Error: unexpected EOF while reading '$prompt'." >&2
    exit 1
  fi

  val="$(printf '%s' "$val" | tr -d '\r')"
  val="$(trim "$val")"
  if [ -z "$val" ]; then
    val="$default"
  fi
  printf '%s' "$val"
}

prompt_secret() {
  local prompt="$1"
  local required="${2:-true}"
  local val=""

  printf '%s: ' "$prompt" >&2
  if [ -t 0 ]; then
    if ! IFS= read -rs val; then
      echo "" >&2
      echo "Error: unexpected EOF while reading '$prompt'." >&2
      exit 1
    fi
    echo "" >&2
  else
    if ! IFS= read -r val; then
      echo "" >&2
      echo "Error: unexpected EOF while reading '$prompt'." >&2
      exit 1
    fi
  fi

  val="$(printf '%s' "$val" | tr -d '\r')"
  val="$(trim "$val")"
  if [ "$required" = "true" ] && [ -z "$val" ]; then
    echo "Error: $prompt cannot be empty." >&2
    exit 1
  fi
  printf '%s' "$val"
}

APP_URL="$(prompt_line "Public APP_URL (e.g. https://neuplace.example.com or http://localhost:8080)" "http://localhost")"
APP_URL="${APP_URL%/}"

case "$APP_URL" in
  https://*)
    REVERB_SCHEME="https"
    SESSION_SECURE_COOKIE="true"
    authority="${APP_URL#https://}"
    ;;
  http://*)
    REVERB_SCHEME="http"
    SESSION_SECURE_COOKIE="false"
    authority="${APP_URL#http://}"
    ;;
  *)
    echo "Error: APP_URL must start with http:// or https://." >&2
    exit 1
    ;;
esac

authority="${authority%%/*}"
if [ -z "$authority" ]; then
  echo "Error: invalid APP_URL host." >&2
  exit 1
fi

EXPLICIT_PORT=""
case "$authority" in
  \[*\]:*)
    REVERB_HOST="${authority%%]:*}]"
    REVERB_PORT="${authority##*]:}"
    EXPLICIT_PORT="$REVERB_PORT"
    ;;
  \[*\])
    REVERB_HOST="$authority"
    if [ "$REVERB_SCHEME" = "https" ]; then
      REVERB_PORT="443"
    else
      REVERB_PORT="80"
    fi
    ;;
  *:*)
    REVERB_HOST="${authority%:*}"
    REVERB_PORT="${authority##*:}"
    EXPLICIT_PORT="$REVERB_PORT"
    ;;
  *)
    REVERB_HOST="$authority"
    if [ "$REVERB_SCHEME" = "https" ]; then
      REVERB_PORT="443"
    else
      REVERB_PORT="80"
    fi
    ;;
esac

if ! printf '%s' "$REVERB_PORT" | grep -Eq '^[0-9]+$' || [ "$REVERB_PORT" -lt 1 ] || [ "$REVERB_PORT" -gt 65535 ]; then
  echo "Error: invalid port extracted from APP_URL: '$REVERB_PORT'." >&2
  exit 1
fi

APP_PORT="$(prompt_line "Host HTTP port to bind on 127.0.0.1" "8080")"
if ! printf '%s' "$APP_PORT" | grep -Eq '^[0-9]+$' || [ "$APP_PORT" -lt 1 ] || [ "$APP_PORT" -gt 65535 ]; then
  echo "Error: APP_PORT must be a number between 1 and 65535." >&2
  exit 1
fi

if [ "$REVERB_HOST" = "localhost" ] || [ "$REVERB_HOST" = "127.0.0.1" ]; then
  if [ -n "$EXPLICIT_PORT" ]; then
    if [ "$EXPLICIT_PORT" != "$APP_PORT" ]; then
      echo "Error: APP_URL port ($EXPLICIT_PORT) does not match Host HTTP port ($APP_PORT). For $REVERB_HOST without a proxy, they must match." >&2
      exit 1
    fi
  elif [ "$APP_PORT" != "80" ]; then
    APP_URL="http://${REVERB_HOST}:${APP_PORT}"
    REVERB_SCHEME="http"
    REVERB_PORT="$APP_PORT"
    SESSION_SECURE_COOKIE="false"
    echo "Using APP_URL=${APP_URL} to match Host HTTP port ${APP_PORT}." >&2
  fi
fi

GOOGLE_CLIENT_ID="$(prompt_line "Google OAuth Client ID")"
if [ -z "$GOOGLE_CLIENT_ID" ]; then
  echo "Error: Google OAuth Client ID cannot be empty." >&2
  exit 1
fi

GOOGLE_CLIENT_SECRET="$(prompt_secret "Google OAuth Client Secret" "true")"

OWNER_EMAIL="$(prompt_line "Owner Google email address (first allowed user, promoted to admin)")"
OWNER_EMAIL="$(printf '%s' "$OWNER_EMAIL" | tr '[:upper:]' '[:lower:]')"
if [ -z "$OWNER_EMAIL" ] || ! printf '%s' "$OWNER_EMAIL" | grep -Eq '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'; then
  echo "Error: please enter a valid email address." >&2
  exit 1
fi

GEMINI_API_KEY="$(prompt_secret "Gemini API Key (optional, press Enter to skip)" "false")"

# Values are written unquoted into .env; refuse characters the Compose
# .env parser would cut or expand (whitespace, quotes, #, $, backslash, backtick).
assert_env_safe() {
  name="$1"; value="$2"
  case "$value" in
    *[[:space:]]*|*\"*|*\'*|*'#'*|*'$'*|*\\*|*'`'*)
      echo "Error: $name contains a character that is not allowed (space, quote, #, \$, backslash or backtick)." >&2
      exit 1
      ;;
  esac
}

APP_KEY="base64:$(openssl rand -base64 32)"
GOOGLE_TOKEN_KEY="base64:$(openssl rand -base64 32)"
DB_PASSWORD="$(openssl rand -hex 24)"
DB_ROOT_PASSWORD="$(openssl rand -hex 24)"
REDIS_PASSWORD="$(openssl rand -hex 24)"
REVERB_APP_ID="$(openssl rand -hex 8)"
REVERB_APP_KEY="$(openssl rand -hex 16)"
REVERB_APP_SECRET="$(openssl rand -hex 32)"

for pair in "APP_URL=$APP_URL" "GOOGLE_CLIENT_ID=$GOOGLE_CLIENT_ID" "GOOGLE_CLIENT_SECRET=$GOOGLE_CLIENT_SECRET" "OWNER_EMAIL=$OWNER_EMAIL" "GEMINI_API_KEY=$GEMINI_API_KEY" "NEUPLACE_VERSION=$NEUPLACE_VERSION" "NEUPLACE_UPDATER_VERSION=$NEUPLACE_UPDATER_VERSION"; do
  assert_env_safe "${pair%%=*}" "${pair#*=}"
done

umask 077
cat > "$ENV_FILE" <<EOF
COMPOSE_PROJECT_NAME=neuplace-ce
NEUPLACE_EDITION=ce
NEUPLACE_VERSION=${NEUPLACE_VERSION}
NEUPLACE_UPDATER_VERSION=${NEUPLACE_UPDATER_VERSION}

APP_NAME=Neuplace
APP_ENV=production
APP_DEBUG=false
APP_KEY=${APP_KEY}
APP_URL=${APP_URL}
APP_PORT=${APP_PORT}
TRUSTED_PROXIES=127.0.0.1,10.0.0.0/8,172.16.0.0/12

LOG_CHANNEL=stderr
LOG_LEVEL=warning

SESSION_DRIVER=redis
SESSION_LIFETIME=120
SESSION_ENCRYPT=true
SESSION_SECURE_COOKIE=${SESSION_SECURE_COOKIE}

CACHE_DRIVER=redis
QUEUE_CONNECTION=redis
SCOUT_DRIVER=database
BROADCAST_CONNECTION=reverb
MAIL_MAILER=log

DB_CONNECTION=mysql
DB_HOST=mysql
DB_PORT=3306
DB_DATABASE=neuplace
DB_USERNAME=neuplace
DB_PASSWORD=${DB_PASSWORD}
DB_ROOT_PASSWORD=${DB_ROOT_PASSWORD}

REDIS_CLIENT=phpredis
REDIS_HOST=redis
REDIS_PORT=6379
REDIS_PASSWORD=${REDIS_PASSWORD}
REDIS_DB=0
REDIS_CACHE_DB=1

GOOGLE_CLIENT_ID=${GOOGLE_CLIENT_ID}
GOOGLE_CLIENT_SECRET=${GOOGLE_CLIENT_SECRET}
GOOGLE_LOGIN_REDIRECT_URI=${APP_URL}/auth/google/callback
GOOGLE_TOKEN_KEY=${GOOGLE_TOKEN_KEY}

CE_ALLOWED_EMAILS=${OWNER_EMAIL}
GEMINI_API_KEY=${GEMINI_API_KEY}

REVERB_APP_ID=${REVERB_APP_ID}
REVERB_APP_KEY=${REVERB_APP_KEY}
REVERB_APP_SECRET=${REVERB_APP_SECRET}
REVERB_HOST=${REVERB_HOST}
REVERB_PORT=${REVERB_PORT}
REVERB_SCHEME=${REVERB_SCHEME}
EOF
chmod 600 "$ENV_FILE"

echo ""
echo "Created ${ENV_FILE} (mode 600)."
echo "Next steps:"
echo "  1. In Google Cloud Console, add both Authorized Redirect URIs:"
echo "     ${APP_URL}/auth/google/callback   (sign-in)"
echo "     ${APP_URL}/google/callback        (Gmail and YouTube access)"
echo "  2. Start Neuplace CE from this folder (next to docker-compose.yml):"
echo "     docker compose up -d"
echo "  3. Local HTTP endpoint is bound to 127.0.0.1:${APP_PORT} (place behind a TLS reverse proxy for public access)."
