#!/usr/bin/env bash

# Script to download books from Google Drive folder
# Usage: ./gdrive-sync.sh
# Configuration is read from config.txt file alongside the script

set -e

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname $(realpath "$0"))" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.txt"

# Read configuration file
if [ ! -f "$CONFIG_FILE" ]; then
    echo "Error: $CONFIG_FILE not found"
    echo ""
    echo "Please create config.txt with the following format:"
    echo "GDRIVE_URL=https://drive.google.com/drive/folders/YOUR_FOLDER_ID"
    echo "BOOKS_DIR=books"
    exit 1
fi

# Source the config file (with basic validation)
# Only source if it contains valid config format
if ! grep -q "^GDRIVE_URL=" "$CONFIG_FILE" 2>/dev/null; then
    echo "Error: Invalid config file format. Missing GDRIVE_URL."
    echo "Please ensure config.txt contains: GDRIVE_URL=..."
    exit 1
fi

source "$CONFIG_FILE"

# Validate required configuration
if [ -z "$GDRIVE_URL" ]; then
    echo "Error: GDRIVE_URL not set in $CONFIG_FILE"
    exit 1
fi

if [ -z "$BOOKS_DIR" ]; then
    echo "Error: BOOKS_DIR not set in $CONFIG_FILE"
    exit 1
fi


# Handle relative/absolute path for BOOKS_DIR
[[ "$BOOKS_DIR" =~ ^/ ]] || BOOKS_DIR="$SCRIPT_DIR/$BOOKS_DIR"

# Check internet connectivity before proceeding
echo "Checking internet connectivity..."
if ! curl -s --connect-timeout 10 --max-time 15 "https://www.google.com" > /dev/null 2>&1; then
    echo "Error: No internet connection detected."
    echo "Please check your network connection and try again."
    echo ""
    echo "The script requires internet access to:"
    echo "  - Fetch the list of books from Google Drive"
    echo "  - Download individual book files"
    exit 1
fi
echo "Internet connection: OK"

# Extract folder ID from the URL
FOLDER_ID=$(echo "$GDRIVE_URL" | sed -n 's/.*\/folders\/\([^/?]*\).*/\1/p')

if [ -z "$FOLDER_ID" ]; then
    echo "Error: Could not extract folder ID from URL"
    exit 1
fi

echo "Folder ID: $FOLDER_ID"

# Create books directory if it doesn't exist
mkdir -p "$BOOKS_DIR"

# Get folder contents using Google Drive API
API_URL="https://drive.google.com/drive/folders/$FOLDER_ID"
TEMP_HTML="/tmp/gdrive_listing_$$.html"

# Initialize temporary files
PROCESSED_FILES="/tmp/processed_books_$$"

# Cleanup function for temporary files
cleanup() {
    rm -f "$TEMP_HTML" "$PROCESSED_FILES" "/tmp/book_list_$$"
}

# Set trap to cleanup on exit
trap cleanup EXIT

echo "Fetching folder contents..."
if ! curl -s -L --connect-timeout 30 --max-time 60 "$API_URL" > "$TEMP_HTML" 2>/dev/null; then
    echo "Error: Failed to fetch folder contents from Google Drive."
    echo "This could be due to:"
    echo "  - Network connectivity issues"
    echo "  - Invalid Google Drive URL"
    echo "  - Google Drive service temporarily unavailable"
    echo "Please check your connection and try again."
    rm -f "$TEMP_HTML"
    exit 1
fi

# Check if we got valid HTML content
if [ ! -s "$TEMP_HTML" ]; then
    echo "Error: Received empty response from Google Drive."
    echo "Please check the GDRIVE_URL in your config.txt file."
    rm -f "$TEMP_HTML"
    exit 1
fi

echo "Processing books..."

# Extract all unique epub filenames from HTML (proper format: "EPUB: filename.epub")
BOOK_LIST=$(grep -o 'EPUB: [^"]*\.epub' "$TEMP_HTML" | sort | uniq | sed 's/EPUB: //')
TOTAL_BOOKS=$(echo "$BOOK_LIST" | wc -l)

# Handle case where no books are found
if [ "$TOTAL_BOOKS" -eq 0 ] || [ -z "$BOOK_LIST" ] || [ "$BOOK_LIST" = "" ]; then
    echo "No epub files found in the Google Drive folder."
    echo "Please check that:"
    echo "  - The folder contains .epub files"
    echo "  - The Google Drive folder is publicly accessible"
    echo "  - The GDRIVE_URL in config.txt is correct"
    rm -f "$TEMP_HTML"
    exit 1
fi

echo "Found $TOTAL_BOOKS unique epub files"

# Extract unique file IDs
FILE_IDS=$(grep -o 'data-id="[^"]*"' "$TEMP_HTML" | cut -d'"' -f2 | grep -v "^_gd$" | sort | uniq)


# Counters
DOWNLOADED_COUNT=0
SKIPPED_COUNT=0

# Initialize processed files tracker
touch "$PROCESSED_FILES"

echo ""
echo "Processing each book..."

# Write book list to temporary file for processing
BOOK_LIST_FILE="/tmp/book_list_$$"
echo "$BOOK_LIST" > "$BOOK_LIST_FILE"

BOOK_NUM=0
while IFS= read -r BOOK_NAME; do
    [ -z "$BOOK_NAME" ] && continue
    BOOK_NUM=$((BOOK_NUM + 1))
    
    # Clean filename for safe file system use
    SAFE_FILE_NAME=$(echo "$BOOK_NAME" | sed 's/[^a-zA-Z0-9._-]/_/g' | sed 's/__*/_/g')
    
    echo ""
    echo "Book $BOOK_NUM/$TOTAL_BOOKS: $BOOK_NAME"
    echo "  Safe filename: $SAFE_FILE_NAME"
    
    # Check if file already exists locally
    if [ -f "$BOOKS_DIR/$SAFE_FILE_NAME" ]; then
        echo "  ✓ Skipping (already exists): $SAFE_FILE_NAME"
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        continue
    fi
    
    # Skip if we've already processed this file (avoid duplicates)
    if grep -q "^$SAFE_FILE_NAME$" "$PROCESSED_FILES"; then
        echo "  Already processed: $SAFE_FILE_NAME (duplicate)"
        continue
    fi
    echo "$SAFE_FILE_NAME" >> "$PROCESSED_FILES"
    
    # Find the file ID by searching for this exact book name in the HTML
    FILE_ID=""
    for ID in $FILE_IDS; do
        # Check if this ID has our book name nearby in the HTML
        if grep -A5 -B5 "data-id=\"$ID\"" "$TEMP_HTML" | grep -q "$BOOK_NAME"; then
            FILE_ID="$ID"
            break
        fi
    done
    
    if [ -z "$FILE_ID" ]; then
        echo "  ✗ Could not find file ID for: $BOOK_NAME"
        continue
    fi
    
    echo "  File ID: $FILE_ID"
    
    echo "  → Downloading: $SAFE_FILE_NAME"
        
    # Download the file
    DOWNLOAD_URL="https://drive.google.com/uc?export=download&id=$FILE_ID"
    
    # Try direct download with progress and timeout
    if curl -L -o "$BOOKS_DIR/$SAFE_FILE_NAME" "$DOWNLOAD_URL" --progress-bar --connect-timeout 30 --max-time 300; then
        FILE_SIZE=$(du -h "$BOOKS_DIR/$SAFE_FILE_NAME" | cut -f1)
        echo "  ✓ Downloaded successfully: $SAFE_FILE_NAME ($FILE_SIZE)"
        DOWNLOADED_COUNT=$((DOWNLOADED_COUNT + 1))
    else
        echo "  ✗ Failed to download: $SAFE_FILE_NAME"
        # Remove failed download file if it exists
        [ -f "$BOOKS_DIR/$SAFE_FILE_NAME" ] && rm -f "$BOOKS_DIR/$SAFE_FILE_NAME"
    fi
done < "$BOOK_LIST_FILE"

echo ""
echo "=========================================="
echo "Download process completed!"
echo "=========================================="
echo "  Total books found: $TOTAL_BOOKS"
echo "  Downloaded: $DOWNLOADED_COUNT books"
echo "  Skipped: $SKIPPED_COUNT books"
echo "  Books saved to: $BOOKS_DIR/"
echo ""

if [ "$DOWNLOADED_COUNT" -gt 0 ]; then
    echo "Recently downloaded books:"
    # Show recently downloaded files (by modification time) - use find with exec to handle special characters
    find "$BOOKS_DIR" -name "*.epub" -o -name "*.kepub.epub" -exec ls -lt {} + 2>/dev/null | head -"$DOWNLOADED_COUNT" || echo "  (Unable to list downloaded files)"
fi
