#!/bin/zsh
# Snapshots of every page in light and dark, with seed data, on a fresh test store.
# Usage: tools/snap.sh            all pages
#        APP_SNAPSHOT_PAGES=folder,settings tools/snap.sh
#        tools/snap.sh -AppleLanguages '(nl)'      in Dutch
set -u
app=~/Applications/Usher.app/Contents/MacOS/Usher
store=/tmp/Usher-test.store
shots=/tmp/Usher-shots
# A crashed run leaves saved window state, and the next launch would wait on a "reopen windows?" alert.
rm -rf ~/Library/Saved\ Application\ State/com.sanderrobijns.usher.savedState
# Seed data only fills an empty store, so start from nothing.
rm -f $store $store-shm $store-wal
rm -rf $shots
APP_STORE=$store APP_SEED=1 APP_SNAPSHOT=$shots $app "$@"
