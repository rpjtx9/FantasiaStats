#!/usr/bin/env bash
# Copies the latest database backup from thousandsunny into backups/ and keeps the newest 7.
# Run on the desktop by the fantasia-backup systemd user timer (see README).
set -euo pipefail

REMOTE="thousandsunny:/soldier_dock/cosmos/fantasia/FantasiaStats/data/fantasia.db.bak"
DEST="$(cd "$(dirname "$0")" && pwd)/backups"
KEEP=7

mkdir -p "$DEST"
incoming="$DEST/.incoming.db"
rsync --times "$REMOTE" "$incoming"

# Refuse to keep a damaged copy
python3 - "$incoming" <<'EOF'
import sqlite3, sys
result = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True).execute("PRAGMA quick_check").fetchone()[0]
if result != "ok":
    sys.exit(f"Backup failed integrity check: {result}")
EOF

# Name the copy after when the server made the backup (UTC)
stamp="$(date -u -r "$incoming" +%Y-%m-%d_%H%M)"
mv "$incoming" "$DEST/fantasia-$stamp.db"
echo "Saved $DEST/fantasia-$stamp.db"

# Keep only the newest $KEEP copies
ls -1 "$DEST"/fantasia-*.db | sort -r | tail -n +$((KEEP + 1)) | while read -r old; do
    rm -- "$old"
    echo "Removed $old"
done
