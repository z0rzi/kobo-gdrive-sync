# Kobo GDrive Sync

This is a simple script that will sync your Kobo's Kobo GDrive to your Google
Drive.

It is **not** automatic, you will have to run it manually, using the
NickelMenu.

## Pre-requisites

Before doing anything, you will need to install:
- [NickelMenu](https://pgaskin.net/NickelMenu/)
- [KoboStuff](https://www.mobileread.com/forums/showthread.php?t=225030&highlight=kobostuff)

## Installation

1. Connect your Kobo to your computer
2. Locate the `.adds` folder in your kobo (usually `/mnt/onboard/.adds`)
3. Copy the `gdrive-sync.sh` and `config.txt` to the `.adds` folder
4. Update the `config.txt` file with your Google Drive link
5. Copy the `gdrive-sync.ini` to `.adds/nm` to add the NickelMenu entry

And that's it!
