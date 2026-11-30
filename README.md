# keroro-search

A fast, terminal-first YouTube client built with `bash`, `fzf`, `yt-dlp`, and `mpv`. Search for videos, playlists, albums, or channels, browse subscription feeds, and stream content with inline thumbnail previews right inside your terminal.

<img width="1536" height="1024" alt="Keroro_search" src="https://github.com/user-attachments/assets/b391ed16-e3b0-4140-8027-493f0ab603f5" />

<img width="1920" height="1080" alt="Screenshot from 2026-09-13 16-38-20" src="https://github.com/user-attachments/assets/fe8d5825-fc42-40e1-a288-14c972dc1aa4" />
<img width="1920" height="1080" alt="Screenshot from 2026-09-13 16-39-08" src="https://github.com/user-attachments/assets/ac9b9a6e-6eaf-4a9c-a064-2ed1f4b6cee3" />
<img width="1920" height="1080" alt="Screenshot from 2026-09-13 16-39-25" src="https://github.com/user-attachments/assets/a141e26f-e643-4801-8338-9251f6a94d9e" />

## Features

- **Terminal Thumbnail Previews**: Live image previews using `ueberzugpp`, `kitty` icat, `ueberzug`, or `chafa`.
- **Search Videos, Playlists & Channels**: Search YouTube for videos (with duration filters and sort options), playlists, or specific channels.
- **Album Search**: Search YouTube Music, browse artist discographies, and open album tracks. Results are cached and sorted newest first.
- **Hardware-Friendly Playback**: Uses `mpv` and `yt-dlp` tuned for hardware acceleration (prefers VP9 and AVC/H.264 streams, avoiding CPU-heavy AV1 decoding).
- **Stream Quality Control**: Select resolution limits (1080p, 720p, 480p, 360p, 144p) or audio-only mode.
- **Send to FreeTube**: Open and send video links directly to FreeTube from the action menu.
- **Channel & Feed Browsing**: Browse uploads from your favorite channels or local subscription feeds.
- **YouTube Notifications**: Browse video notifications from your signed-in account, including read entries, with thumbnails and playback actions. Results stay cached until you explicitly refresh them.
- **Offline History & Favorites**: Local watch history, search history, and liked videos stored without needing a Google / YouTube API key.

## Requirements

You'll need the following installed:

* **`bash`** (v4.2+)
* **`fzf`**
* **`yt-dlp`** (nightly recommended)
* **`mpv`**
* **`jq`**
* **`curl`**

### Notification Inbox Dependencies

The notification menu also requires **`python3`** and the **`yt_dlp` Python package**, importable by that Python interpreter. A standalone `yt-dlp` executable alone is insufficient. Check with:

```bash
python3 -c 'import yt_dlp'
```

Install the Python package through your system package manager or a Python environment if this check fails. You must be signed in to YouTube in the browser selected by `PREF_BROWSER`.

### Album Search Dependencies

Album search requires `python3` and the separate `ytmusicapi` package. Install it through your system package manager or a Python environment, then check that `python3` can import it.

```bash
python3 -c 'import ytmusicapi'
```

### yt-dlp Extraction Dependencies (Required)
To bypass YouTube's bot detection, JS challenges, and stream throttling:
* **`deno`**: Fast JavaScript runtime used by `yt-dlp` to execute YouTube player challenge scripts.
* **`bgutil-ytdlp-pot-provider`**: Generates Proof-of-Origin (PO) tokens required by YouTube's GVS/web clients (`yay -S bgutil-ytdlp-pot-provider`).

### FreeTube (Optional)
* **`freetube`**: Required if using the "Send to FreeTube" action to launch videos in FreeTube.

### Image Preview Backend (Optional)
To render thumbnails in your terminal, install one of these:
* **`ueberzugpp`** (recommended for most terminal emulators)
* **`kitty`** (if using Kitty terminal)
* **`chafa`** (symbol/character preview fallback)

## MPV Configuration (Fix for 403 Forbidden Errors)

YouTube streams now enforce an `available_at` cooldown (~4–6 seconds in the future) before Google Video CDN unlocks playback. Built-in `mpv` hooks (≤v0.41.0) attempt to open streams immediately without waiting, causing immediate `HTTP error 403 Forbidden` failures on initial attempts.

To resolve this:

1. **Install the patched hook script**:
   Copy `mpv/ytdl_hook.lua` to your mpv scripts directory (handled automatically by `./install.sh`):
   ```bash
   mkdir -p ~/.config/mpv/scripts
   cp mpv/ytdl_hook.lua ~/.config/mpv/scripts/
   ```

2. **Add `no-ytdl` to `~/.config/mpv/mpv.conf`**:
   Add this line to your `~/.config/mpv/mpv.conf` so `mpv` skips its outdated built-in hook and uses the updated script:
   ```conf
   # Disable built-in hook so mpv uses the updated ytdl_hook.lua in ~/.config/mpv/scripts
   no-ytdl
   ```

## Installation

1. Clone the repository:
   ```bash
   git clone https://github.com/ahloiscreamo/keroro-search.git
   cd keroro-search
   ```

2. Run the install script:
   ```bash
   chmod +x install.sh
   ./install.sh
   ```

What `install.sh` does:
- Copies `keroro-search.sh` as `~/.local/bin/keroro-search`
- Copies the notification helper as `~/.local/bin/keroro-notifications.py`
- Copies the album helper as `~/.local/bin/keroro-albums.py`
- Installs the patched `ytdl_hook.lua` into `~/.config/mpv/scripts/`
- Installs UI thumbnail assets into `~/.local/share/keroro-search/png/` and `~/.local/share/keroro-search/menu/`
- Creates default config at `~/.config/keroro-search/keroro-search.conf` if not already present

## Usage

Run:
```bash
keroro-search
```

### Main Menu Shortcuts

- `n` – Browse YouTube Notifications
- `s` – Search for a keyword or phrase (choose Videos, Playlists, Albums, or Channels)
- `c` – Browse subscribed channels from your local list
- `h` – View watch history
- `j` – View search history
- `l` – View liked videos
- `m` – Miscellaneous menu (preferences, updates, cache management)
- `q` – Quit

### Album Search and Audio Playback

Album search initially shows up to 10 matches. Set `ALBUM_SEARCH_LIMIT` in the config to change that. Choose **Show all matching albums** to retrieve more results, **Browse artist discography** to pick an artist, or **Refresh results** to update the cache. Press Esc to return to the previous screen.

**Play Best Audio** waits for comments to finish printing, then shows elapsed time and a progress bar in the terminal. Press `q` to stop playback.

### Notification Cache

The first notification request fetches up to 200 unique video entries. Reopening the menu, changing pages, and repeating the previous action reuse `~/.cache/keroro-search/json/feed-notifications.json`. This cache does not expire automatically.

Select **Refresh Notifications** in the notification list or a video's action menu to fetch again and return to the first page. You can also press **Shift+N** in the Miscellaneous menu to refresh the cache immediately. Failed refreshes preserve the previous cache.

The helper reads browser cookies and requests YouTube's notification inbox; it does not use browser cache files or change notification read status. It uses YouTube's undocumented inbox endpoint and private yt-dlp extractor methods, which may need adjustment after upstream changes.

### Video Actions
When selecting any video from search results or feeds, the action menu lets you:
- **Stream**: Play best quality, audio-only, or capped resolution (1080p, 720p, 480p, 360p, 144p).
- **Send to FreeTube**: Launch the video immediately inside FreeTube.
- **Browser & Clipboard**: Open directly in your preferred web browser or copy the URL to clipboard.
- **Download**: Save the video locally with thumbnail and metadata.

## Configuration

Settings can be customized in `~/.config/keroro-search/keroro-search.conf`:

- `IMAGE_SUPPORT`: Preview engine (`ueberzugpp`, `kitty`, `chafa`, `ueberzug`, or `none`).
- `PREF_BROWSER`: Browser used for cookie authentication (`firefox`, `chrome`, `brave`, etc.).
- `LIST_LENGTH`: Number of items displayed per page (default: `30`).
- `USE_NERD_FONTS`: Enable or disable Nerd Font icons (`yes` / `no`).

Use `BANNED_KEYWORDS` to hide videos whose titles contain unwanted words or phrases. For example, add this Bash array to your config:

```bash
BANNED_KEYWORDS=(
    "reaction"
    "spoiler"
    "try not to laugh"
)
```

Matching uses literal substrings and ignores ASCII letter case. Set `BANNED_KEYWORDS=()` to disable filtering. Cached results are filtered when displayed, so changing this list does not require refreshing the cache. Reload preferences or restart keroro-search after editing the config.

## License

MIT License.
