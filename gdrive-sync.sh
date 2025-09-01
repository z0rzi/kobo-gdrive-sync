#!/bin/sh

# Google Drive EPUB sync script for Kobo (BusyBox POSIX version) - ID logic fully robust!

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.txt"

log_err()   { echo "ERROR: $*" >&2; }
log_info()  { echo "INFO: $*"; }
log_summary() { echo ""; echo "==== SUMMARY ===="; echo "$@"; echo "================="; echo ""; }

cleanup() {
    [ -f "$TEMP_HTML" ] && rm -f "$TEMP_HTML"
    [ -f "$TEMP_IDLIST" ] && rm -f "$TEMP_IDLIST"
    [ -f "$TEMP_EXISTING_IDS" ] && rm -f "$TEMP_EXISTING_IDS"
    [ -f "$TEMP_DL_IDS" ] && rm -f "$TEMP_DL_IDS"
    [ -f "$TEMP_OPF" ] && rm -f "$TEMP_OPF"
    [ -f "$TEMP_DOWNFILE" ] && rm -f "$TEMP_DOWNFILE"
}
trap cleanup EXIT

# --- 1. READ CONFIG ---

if [ ! -f "$CONFIG_FILE" ]; then
    log_err "Config file $CONFIG_FILE not found!"
    echo "Required format:"
    echo "GDRIVE_URL=https://drive.google.com/drive/folders/YOUR_FOLDER_ID"
    echo "BOOKS_DIR=books"
    exit 1
fi

. "$CONFIG_FILE"

if [ -z "$GDRIVE_URL" ]; then
    log_err "GDRIVE_URL must be set in $CONFIG_FILE"
    exit 1
fi
if [ -z "$BOOKS_DIR" ]; then
    log_err "BOOKS_DIR must be set in $CONFIG_FILE"
    exit 1
fi

case "$BOOKS_DIR" in
    /*) ;; # already absolute
    *) BOOKS_DIR="$SCRIPT_DIR/$BOOKS_DIR" ;;
esac
mkdir -p "$BOOKS_DIR"

log_info "DEBUG: BOOKS_DIR is $BOOKS_DIR"
log_info "DEBUG: Listing .epub files in $BOOKS_DIR:"
find "$BOOKS_DIR" -type f -name "*.epub" 2>/dev/null

# --- 2. FETCH GDRIVE HTML ---

RETRIES=0
while true; do
    TEMP_HTML="$(mktemp "/tmp/gdrive_html_XXXXXX")"
    curl -s -L --connect-timeout 30 --max-time 60 "$GDRIVE_URL" > "$TEMP_HTML"
    if [ ! -s "$TEMP_HTML" ]; then
        log_err "Empty Google Drive HTML. Check your URL or connectivity."
        exit 1
    fi

    # --- 3. EXTRACT FILE IDs from HTML ---

    TEMP_IDLIST="$(mktemp "/tmp/gdrive_idlist_XXXXXX")"
    # Find /file/d/ID links (this is robust for all public folders)
    grep -o 'https://drive\.google\.com/file/d/[^"/?&]*' "$TEMP_HTML" \
        | sed 's#.*/file/d/\([^"/?&]*\)$#\1#' \
        | sort -u > "$TEMP_IDLIST"

    NUM_TOTAL_IDS=$(wc -l < "$TEMP_IDLIST" | tr -d '[:space:]')

    if [ "$NUM_TOTAL_IDS" -gt 0 ]; then
        break
    fi
    if [ $RETRIES -ge 3 ]; then
        log_err "No file IDs extracted from folder HTML. Structure may have changed?"
        exit 1
    fi
    RETRIES=$((RETRIES+1))
    log_err "No file IDs extracted from folder HTML... Retrying."
done
log_info "Found $NUM_TOTAL_IDS file IDs in Drive folder."

log_info "DEBUG: GDrive file IDs found:"
cat "$TEMP_IDLIST" | while read i; do echo " - $i"; done

# --- 4. SCAN LOCAL FILES FOR GDRIVE IDs in filenames (robust matching) ---
# IDs may appear as -ID.epub or ID.epub at the end of filename
EXISTING_IDS=$(find $BOOKS_DIR -type f -name "*.epub" | grep -o '/[^/]*$' | cut -d. -f2)
NUM_EXISTING_IDS=$(echo $EXISTING_IDS | wc -w)
log_info "Found ${NUM_EXISTING_IDS} epub files locally with Drive IDs embedded."

# --- 5. BUILD DOWNLOAD LIST (IDs not present locally) ---

TEMP_DL_IDS="$(mktemp "/tmp/gdrive_dlids_XXXXXX")"

while read -r ID; do
    echo $EXISTING_IDS | grep -q "\b$ID\b" && continue
    echo $ID >> "$TEMP_DL_IDS"
done < "$TEMP_IDLIST"

NUM_TO_DL=$(wc -l < "$TEMP_DL_IDS" | tr -d '[:space:]')
log_info "DEBUG: IDs to be downloaded:"
cat "$TEMP_DL_IDS" | while read i; do echo " - $i"; done

if [ "$NUM_TO_DL" -eq 0 ]; then
    log_info "All books already present locally. No new downloads required."
    log_summary \
        "Drive files in folder:   $NUM_TOTAL_IDS" \
        "Already present locally: $NUM_EXISTING_IDS" \
        "Downloaded this run:     0" \
        "Errors this run:         0"
    exit 0
fi
log_info "Need to download $NUM_TO_DL books."

# --- 6. DOWNLOAD, EXTRACT META, RENAME ---

SUCCESS=0
FAIL=0

sanitize() {
    # Only ASCII, _, . and -
    echo "$1" | iconv -c -t ascii//TRANSLIT 2>/dev/null \
      | sed 's/[^a-zA-Z0-9._-]/_/g' \
      | sed 's/__*/_/g; s/^\(_\|-*\|\.\/\)\+//; s/\(_\|-*\|\.\/\)\+$//' \
      | cut -c1-50
}

while read ID; do
    log_info "Downloading ID: $ID"
    TEMP_DOWNFILE="$(mktemp "/tmp/gdrive_book_dl_${ID}_XXXXXX")"
    TEMP_OPF="$(mktemp "/tmp/gdrive_opf_${ID}_XXXXXX")"

    DOWNLOAD_URL="https://drive.google.com/uc?export=download&id=$ID"
    if ! curl -L -o "$TEMP_DOWNFILE" "$DOWNLOAD_URL" --connect-timeout 30 --max-time 300 --silent --fail; then
        log_err "Failed to download file for ID $ID"
        rm -f "$TEMP_DOWNFILE" "$TEMP_OPF"
        FAIL=$((FAIL+1))
        continue
    fi
    if [ ! -s "$TEMP_DOWNFILE" ]; then
        log_err "Zero-size download for ID $ID (download probably failed)"
        rm -f "$TEMP_DOWNFILE" "$TEMP_OPF"
        FAIL=$((FAIL+1))
        continue
    fi

    # Try to extract OPF path
    OPF_PATH="$(unzip -p "$TEMP_DOWNFILE" META-INF/container.xml 2>/dev/null \
        | awk -F'"' '/full-path/ {for(i=1;i<=NF;++i){if($i~"full-path"){print $(i+1)}}}' | head -1)"
    TITLE=""
    AUTHOR=""
    if [ -n "$OPF_PATH" ]; then
        unzip -p "$TEMP_DOWNFILE" "$OPF_PATH" 2>/dev/null > "$TEMP_OPF"
        if [ -s "$TEMP_OPF" ]; then
            TITLE="$(awk 'BEGIN{RS="</dc:title>";FS=">"} /<dc:title/{gsub(/\n/," "); print $NF}' "$TEMP_OPF" | head -1)"
            AUTHOR="$(awk 'BEGIN{RS="</dc:creator>";FS=">"} /<dc:creator/{gsub(/\n/," "); print $NF}' "$TEMP_OPF" | head -1)"
        fi
    fi

    TITLE_CLEAN=$(sanitize "$TITLE")
    AUTHOR_CLEAN=$(sanitize "$AUTHOR")
    if [ -z "$TITLE_CLEAN" ] || [ -z "$AUTHOR_CLEAN" ]; then
        FINAL_NAME="Unknown.${ID}.epub"
    else
        FINAL_NAME="${TITLE_CLEAN}-${AUTHOR_CLEAN}.${ID}.epub"
    fi

    DEST_PATH="$BOOKS_DIR/$FINAL_NAME"
    if mv "$TEMP_DOWNFILE" "$DEST_PATH"; then
        log_info "✓ Downloaded: $FINAL_NAME"
        SUCCESS=$((SUCCESS+1))
    else
        log_err "Failed to save file $FINAL_NAME"
        FAIL=$((FAIL+1))
    fi

    rm -f "$TEMP_OPF" "$TEMP_DOWNFILE"
done < "$TEMP_DL_IDS"

log_summary \
  "Drive files in folder:   $NUM_TOTAL_IDS" \
  "Already present locally: $NUM_EXISTING_IDS" \
  "Downloaded this run:     $SUCCESS" \
  "Errors this run:         $FAIL"
exit 0
