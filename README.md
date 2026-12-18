# Fantasia MapleStory Analytics

A data pipeline and web dashboard for tracking player statistics on the [Fantasia](https://fantasia.ms) MapleStory private server. It takes regular snapshots of the rankings, stores them in SQLite, and serves charts, player profiles and guild pages from a Flask app.

---

## Local Setup

1. Install dependencies: `pip install -r requirements.txt`
2. Place class icons in `data/icons/` (beginner, warrior, magician, archer, thief, pirate as PNG; copies are in `raw/`)
3. Run `python main.py --fetch` to create the database and collect a first snapshot. Activity data needs at least two snapshots.
4. Run `python app.py` and open http://localhost:5000

### Environment variables

| Variable | Default | Description |
|---|---|---|
| `DATA_DIR` | `data` | Folder holding the database, snapshots and icons |
| `SECRET_KEY` | random per process | Signs guild login sessions. Set a fixed value in production, or logins break across gunicorn workers and restarts |
| `PORT` | `5000` | Port used by `python app.py` (gunicorn ignores it) |

---

## Command Line

### `main.py`

| Argument | Description |
|---|---|
| `--fetch` | Fetch current rankings, save a JSON snapshot and add it to the database |
| `--analyze` | Print a summary of the latest snapshot, compared with the one before it |
| `--all` | Run `--fetch`, then `--analyze` |
| `--backfill` | Add any JSON snapshots in `data/snapshots/` that aren't in the database yet |

`--fetch`, `--all` and `--backfill` first copy the database to `fantasia.db.bak` in the data folder, replacing the previous copy.

### `query.py`

```bash
# Show a player's progression
python query.py --player Lide

# Limit it to the last 12 hours
python query.py --player Lide --hours 12

# Show the top 10 players by exp gained in the latest snapshot
python query.py --top 10
```

---

## Managing Guilds

Guilds live in the production database on `thousandsunny`, not in git. Manage them with `guild_admin.py` inside the `fantasia-rankings` container. Changes take effect immediately, with no push or rebuild.

### Add a guild

1. Create the guild:

   ```bash
   ssh -t thousandsunny 'docker exec -it fantasia-rankings python3 guild_admin.py add "GuildName"'
   ```

   It prompts for a password, which becomes the guild's login. There is no default, the input is hidden, and it isn't confirmed, so type carefully and don't leave it blank. (`-p temppass` skips the prompt but leaves the password in your shell history.)

2. Log in at `/guild/login` with the guild name and password, then add members on the roster page. The guild leader can do this, and can change the password there too.

A guild doesn't appear in the public guild list until it has at least one member.

### Other commands

```bash
# List all guilds with member counts
ssh thousandsunny 'docker exec fantasia-rankings python3 guild_admin.py list'

# Set a new password (passwords are hashed, so a forgotten one can't be looked up)
ssh -t thousandsunny 'docker exec -it fantasia-rankings python3 guild_admin.py reset "GuildName"'
```

---

## Website

| Page | Shows |
|---|---|
| `/` | Dashboard: activity summary, level and class distribution, active players by level range, server health, retention heatmap |
| `/activity/jobs` | Active players by branch and job |
| `/jobs` | Job population, trends over time and level distribution by branch |
| `/player` | Player search and profiles (level, exp, rank, quest and card progression), plus removed players |
| `/guild` | Guild activity |
| `/guild/login`, `/guild/roster` | Guild leader login and roster management |

Pages load their data from the `/api/...` routes in `app.py`.

---

## Project Structure

```
FantasiaRankingsData/
├── app.py              # Flask website and JSON API
├── main.py             # Data collection CLI
├── fetch.py            # Rankings API calls, saves JSON snapshots
├── analyze.py          # Job definitions, exp table, exp calculations
├── database.py         # SQLite schema and ingestion
├── query.py            # Player lookup CLI
├── guild_admin.py      # Guild management CLI (add, reset password, list)
├── pull_backup.sh      # Copies the server's database backup to backups/ (run on the desktop)
├── templates/          # Website pages
├── raw/                # Source class icons and early snapshots
├── Dockerfile
├── docker-compose.yml
├── requirements.txt
└── data/               # Not in git
    ├── snapshots/      # Raw JSON snapshots (rankings_YYYY-MM-DD_HH-MM-SS.json, UTC)
    ├── icons/          # Class icons
    └── fantasia.db     # SQLite database
```

---

## Deployment

The site runs on `thousandsunny` as the `fantasia-rankings` Docker container, on port 5000.

- **Code:** cloned at `/soldier_dock/cosmos/fantasia/FantasiaStats` and copied into the image at build time, so a `git pull` alone changes nothing on the site.
- **Data:** the clone's `data/` folder is mounted at `/data` in the container, so it survives rebuilds.

To deploy a change, push it, then build the new image on the server:

```bash
cd /soldier_dock/cosmos/fantasia/FantasiaStats
git pull
sudo docker build -t fantasia-rankings .
```

Then recreate the container from the new image. Reuse the existing `SECRET_KEY` so guild leaders stay logged in; `docker inspect fantasia-rankings` shows it, so copy it before removing the container.

```bash
sudo docker stop fantasia-rankings && sudo docker rm fantasia-rankings
sudo docker run -d --name fantasia-rankings --restart unless-stopped \
  -p 5000:5000 \
  -v /soldier_dock/cosmos/fantasia/FantasiaStats/data:/data \
  -e DATA_DIR=/data -e SECRET_KEY=<existing key> \
  fantasia-rankings
```

`docker-compose.yml` doesn't set `SECRET_KEY`, so add it there first if you deploy with Compose.

### Backups

Each `--fetch` first writes `data/fantasia.db.bak` on thousandsunny, on the same drive as the database. To keep copies elsewhere, the desktop runs `pull_backup.sh` daily at 00:15 UTC (shortly after the 23:59 fetch). It copies the backup into `backups/` (not in git), checks it isn't damaged, and keeps the newest 7 as `fantasia-YYYY-MM-DD_HHMM.db`.

It runs from a systemd user timer, which catches up at next login if the desktop was off:

```bash
systemctl --user list-timers fantasia-backup.timer   # next and last run
journalctl --user -u fantasia-backup.service         # output and errors
```

The unit files are `~/.config/systemd/user/fantasia-backup.{service,timer}`.

To restore, stop the container, copy a backup over `data/fantasia.db` on thousandsunny, and start it again.

### Scheduled fetches

`ryan`'s crontab on `thousandsunny` fetches a snapshot twice a day, at 11:59 and 23:59 UTC:

```
59 11 * * * /usr/bin/mk-job fantasia-rankings docker exec -w /app fantasia-rankings python main.py --fetch >> /home/ryan/logs/fantasia-cron.log 2>&1
59 23 * * * /usr/bin/mk-job fantasia-rankings docker exec -w /app fantasia-rankings python main.py --fetch >> /home/ryan/logs/fantasia-cron.log 2>&1
```

`mk-job` reports each run to Checkmk. Output goes to `~/logs/fantasia-cron.log`.

---

## Database Schema

**snapshots** — one row per fetch
- `id`, `timestamp`, `total_players`

**players** — all ranked players per snapshot
- `id`, `snapshot_id`, `name`, `job`, `level`, `experience`, `fame`, `quests`, `cards`, `rank`

**player_activity** — exp gained between snapshots
- `id`, `snapshot_id`, `name`, `exp_gained`, `leveled_up`

**guilds** — one row per guild
- `id`, `name`, `password` (bcrypt hash)

**guild_members** — guild rosters
- `id`, `guild_id`, `player_name`
