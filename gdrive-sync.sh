#!/bin/sh

# Load config from config.txt next to this script
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.txt"
if [ ! -f "$CONFIG_FILE" ]; then
  echo "Missing config file: $CONFIG_FILE" >&2
  exit 1
fi
# shellcheck source=/dev/null
. "$CONFIG_FILE"

# Check dependencies
if ! command -v curl >/dev/null 2>&1; then
  echo "curl not found. Please install curl." >&2
  exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
  echo "jq not found. Please install jq." >&2
  exit 1
fi

# Validate required config values
missing=0
[ -n "${CLIENT_ID:-}" ] || { echo "Missing CLIENT_ID in config.txt" >&2; missing=1; }
[ -n "${CLIENT_SECRET:-}" ] || { echo "Missing CLIENT_SECRET in config.txt" >&2; missing=1; }
[ -n "${REFRESH_TOKEN:-}" ] || { echo "Missing REFRESH_TOKEN in config.txt" >&2; missing=1; }
[ -n "${BOOKS_DRIVE_FOLDER_ID:-}" ] || { echo "Missing BOOKS_DRIVE_FOLDER_ID in config.txt" >&2; missing=1; }
[ -n "${BOOKS_DIR_PATH:-}" ] || { echo "Missing BOOKS_DIR_PATH in config.txt" >&2; missing=1; }
[ "$missing" -eq 0 ] || exit 1

# Ensure destination directory exists
mkdir -p "$BOOKS_DIR_PATH" || {
  echo "Failed to create destination directory: $BOOKS_DIR_PATH" >&2
  exit 1
}

# Obtain access token using refresh token
echo "Requesting access token..."
TOKEN_RESPONSE="$(curl -sS -X POST "https://oauth2.googleapis.com/token" \
  -H "Content-Type: application/x-www-form-urlencoded" \
  --data "client_id=${CLIENT_ID}" \
  --data "client_secret=${CLIENT_SECRET}" \
  --data "refresh_token=${REFRESH_TOKEN}" \
  --data "grant_type=refresh_token")"

ACCESS_TOKEN="$(printf %s "$TOKEN_RESPONSE" | jq -r '.access_token // empty')"
if [ -z "$ACCESS_TOKEN" ]; then
  echo "Failed to obtain access token:" >&2
  printf %s "$TOKEN_RESPONSE" | jq -r '.error, .error_description' 2>/dev/null >&2 || printf %s "$TOKEN_RESPONSE" >&2
  exit 1
fi

echo "Access token acquired. Listing files in Drive folder..."

PAGE_TOKEN=""
DOWNLOADED=0
SKIPPED=0
FAILED=0
TOTAL=0

while :; do
  if [ -n "$PAGE_TOKEN" ]; then
    RESP="$(curl -sS -H "Authorization: Bearer ${ACCESS_TOKEN}" --get \
      --data-urlencode "q='${BOOKS_DRIVE_FOLDER_ID}' in parents" \
      --data-urlencode "fields=files(id,name),nextPageToken" \
      --data-urlencode "pageSize=1000" \
      --data-urlencode "pageToken=${PAGE_TOKEN}" \
      "https://www.googleapis.com/drive/v3/files")"
  else
    RESP="$(curl -sS -H "Authorization: Bearer ${ACCESS_TOKEN}" --get \
      --data-urlencode "q='${BOOKS_DRIVE_FOLDER_ID}' in parents" \
      --data-urlencode "fields=files(id,name),nextPageToken" \
      --data-urlencode "pageSize=1000" \
      "https://www.googleapis.com/drive/v3/files")"
  fi

  # Basic error detection for the response:
  ERR_MSG="$(printf %s "$RESP" | jq -r '.error.message // empty' 2>/dev/null)"
  if [ -n "$ERR_MSG" ]; then
    echo "Drive API error: $ERR_MSG" >&2
    exit 1
  fi

  # Extract matching files this page into a temp file (avoid subshell loop)
  TMP_LIST="$(mktemp)"
  printf %s "$RESP" | jq -c '.files[] | select(.name | test("(?i)\\.(epub|mobi|pdf)$"))' > "$TMP_LIST" 2>/dev/null

  # Iterate files to download
  while IFS= read -r OBJ; do
    ID="$(printf %s "$OBJ" | jq -r '.id')"
    NAME="$(printf %s "$OBJ" | jq -r '.name')"
    TOTAL=$((TOTAL + 1))

    # Sanitize filename for Kobo filesystem (replace slashes/newlines)
    SAFE_NAME="$(printf %s "$NAME" | tr '/\n\r' '_')"
    DEST_PATH="${BOOKS_DIR_PATH%/}/$SAFE_NAME"

    if [ -f "$DEST_PATH" ]; then
      echo "File already exists, skipping: $SAFE_NAME"
      SKIPPED=$((SKIPPED + 1))
      continue
    fi

    echo "Saving: $NAME"
    TMP_PATH="${DEST_PATH}.part"
    HTTP_CODE="$(curl -sS -L -H "Authorization: Bearer ${ACCESS_TOKEN}" \
      -o "$TMP_PATH" -w "%{http_code}" \
      "https://www.googleapis.com/drive/v3/files/${ID}?alt=media")"

    case "$HTTP_CODE" in
      200|206)
        mv -f "$TMP_PATH" "$DEST_PATH"
        echo "Downloaded to: $DEST_PATH"
        DOWNLOADED=$((DOWNLOADED + 1))
        ;;
      *)
        echo "Download failed (HTTP $HTTP_CODE): $NAME" >&2
        rm -f "$TMP_PATH"
        FAILED=$((FAILED + 1))
        ;;
    esac
  done < "$TMP_LIST"
  rm -f "$TMP_LIST"

  # Next page?
  PAGE_TOKEN="$(printf %s "$RESP" | jq -r '.nextPageToken // empty')"
  [ -n "$PAGE_TOKEN" ] || break
done

echo "Done. Total matched: $TOTAL, downloaded: $DOWNLOADED, skipped: $SKIPPED, failed: $FAILED"
