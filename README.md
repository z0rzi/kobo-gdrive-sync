# Kobo GDrive Sync

This is a simple script that will sync your Kobo's Kobo GDrive to your Google
Drive.

It is **not** automatic, you will have to run it manually, using the
NickelMenu.

## Pre-requisites

Before doing anything, you will need to install:
- [NickelMenu](https://pgaskin.net/NickelMenu/)
- [KoboStuff](https://www.mobileread.com/forums/showthread.php?t=225030&highlight=kobostuff)

And, you will need to obtain a Refresh Token from Google (see below).

## Obtaining the Refresh Token

1. Connect to the GCP console, and enable the Google Drive API.
2. Go to the Credentials page, and create a new OAuth Client ID, save the Client ID and Client Secret somewhere safe.
3. Head over to `https://accounts.google.com/o/oauth2/v2/auth?redirect_uri=http%3A%2F%2Flocalhost&scope=https://www.googleapis.com/auth/drive.readonly&response_type=code&access_type=offline&client_id=<YOUR_CLIENT_ID>` (replace the client ID by the one you got in step 2).
Log in with your Google account.
You will then be redirected to `http://localhost?code=<YOUR_AUTH_CODE>`. Save this code!
4. Run the following request:
```bash
# Change these as needed:
AUTH_CODE="YOUR_AUTH_CODE"
CLIENT_ID="YOUR_CLIENT_ID"
CLIENT_SECRET="YOUR_CLIENT_SECRET"
REDIRECT_URI="http://localhost"

curl -X POST "https://oauth2.googleapis.com/token" \
  -H "Content-Type: application/x-www-form-urlencoded" \
  --data-urlencode "code=${AUTH_CODE}" \
  --data-urlencode "client_id=${CLIENT_ID}" \
  --data-urlencode "client_secret=${CLIENT_SECRET}" \
  --data-urlencode "redirect_uri=${REDIRECT_URI}" \
  --data-urlencode "grant_type=authorization_code"
```
In the answer, you will find the `refresh_token` field!

## Installation

1. Connect your Kobo to your computer
2. Locate the `.adds` folder in your kobo (usually `/mnt/onboard/.adds`)
3. Copy the `gdrive-sync.sh` and `config.txt` to a new `.adds/gdrive-sync/` folder
4. Update the `config.txt` file with your information
5. Copy the `gdrive-sync.ini` to `.adds/nm` to add the NickelMenu entry

And that's it!

## Troubleshooting

If you run the script through NickelMenu, and nothing happens, you can connect to your device through SSH (e.g. using KOReader), and directly try to run the script from there. This way, you will be able to access the standard output.
```bash
ssh root@192.168.1.??? -P 2222 "sh /mnt/onboard/.adds/gdrive-sync/gdrive-sync.sh"
```

- **`curl` or `jq` cannot be found on the reader**  
  KoboStuff is not properly installed. Try to install it again.
