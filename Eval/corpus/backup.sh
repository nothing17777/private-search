#!/bin/sh
# Copy the thesis folder to the external drive with a dated name.
set -e
stamp=$(date +%Y-%m-%d)
tar -czf "/Volumes/backup/thesis-$stamp.tar.gz" "$HOME/thesis"
