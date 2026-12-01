# keroro-search

A YouTube client for the terminal. It uses `fzf` for menus, `yt-dlp` for fetching and `mpv` for playback, with thumbnail previews. No Google API key needed.

<img width="1536" height="1024" alt="keroro-search banner" src="https://github.com/user-attachments/assets/b391ed16-e3b0-4140-8027-493f0ab603f5" />

<img width="1920" height="1080" alt="keroro-search screenshot" src="https://github.com/user-attachments/assets/fe8d5825-fc42-40e1-a288-14c972dc1aa4" />

## Features

- Search for videos, playlists, channels and YouTube Music albums
- Filter video searches by length and choose the sort order
- Browse your subscription feed, recommendations, playlists and notifications
- Play video (up to 1080p, 720p, 480p, 360p or 144p) or audio only
- Show the description and comments in the terminal during playback
- Download video or audio
- Keep local lists of subscriptions, liked videos, saved playlists, watch history and search history
- Open videos in your browser or FreeTube, or copy the link
- Hide videos with certain words in the title

For video, it prefers VP9, then H.264, and skips AV1.

## Requirements

- `bash` 4.2 or newer
- `fzf`
- `yt-dlp` (nightly recommended)
- `mpv`
- `jq` 1.6 or newer
- `curl`
- A supported browser, signed in to YouTube. `yt-dlp` reads its cookies.

For YouTube playback with `yt-dlp`, you also need:

- `deno`, to solve YouTube's JavaScript challenges
- `bgutil-ytdlp-pot-provider`, to generate PO tokens (`yay -S bgutil-ytdlp-pot-provider`)

### Optional

| For | Install |
| --- | --- |
| Thumbnails | `kitty`, `chafa`, `ueberzug`, or `ueberzugpp` |
| Thumbnails with `ueberzugpp` | a terminal with Sixel support, and ImageMagick |
| Notifications menu | `python3` with the `yt_dlp` module |
| Album search | `python3` with the `ytmusicapi` module |
| Desktop notifications | `notify-send` |
| Copy link | `wl-copy` (Wayland), or `xclip` or `xsel` (X11) |
| Send to FreeTube | `freetube` |
| Default icons | a Nerd Font |

The notifications menu needs the `yt_dlp` Python module. The `yt-dlp` command alone isn't enough. To check the Python modules:

```sh
python3 -c 'import yt_dlp'
python3 -c 'import ytmusicapi'
```

## Installation

```sh
git clone https://github.com/ahloiscreamo/keroro-search.git
cd keroro-search
./install.sh
```

This installs keroro-search into `~/.local/bin`, so make sure that's in your `PATH`. An existing keroro-search config is left alone.

> **Note:** the installer overwrites `~/.config/mpv/scripts/ytdl_hook.lua`. Back yours up first if you have one.

Then add this line to `~/.config/mpv/mpv.conf`:

```conf
no-ytdl
```

This turns off mpv's built-in hook so it doesn't clash with the included one. See [403 errors](#403-errors) for why.

The default config uses `kitty` for thumbnails and Firefox for cookies. If you use something else, change `IMAGE_SUPPORT`, `PREF_BROWSER` and `LINK_BROWSER` in `~/.config/keroro-search/keroro-search.conf`.

> **The default config hides some videos.** See [Hiding videos](#hiding-videos).

## Usage

```sh
keroro-search
```

### Main menu

| Key | Action |
| --- | --- |
| `f` | Subscription feed |
| `y` | Recommended videos |
| `n` | Notifications |
| `t` | Your playlists, including saved ones |
| `s` | Search |
| `r` | Reopen the last video list |
| `c` | Channels in your local subscription list |
| `l` | Liked videos |
| `h` | Watch history |
| `j` | Search history |
| `m` | Miscellaneous menu |
| `q` | Quit |

### Video lists

| Key | Action |
| --- | --- |
| `Enter` or `Right` | Open the action menu |
| `Shift+Right` | Next page |
| `Shift+Left` | Previous page, or back from the first page |
| `Esc` | Go back |

From the action menu you can play, download or like a video, open its channel, subscribe, copy the link, or open it in your browser or FreeTube. Inside a playlist, you can also play from the selected video or save the playlist.

### Search

Press `Enter` to use the highlighted history entry. If nothing matches, it searches for what you typed. Press `Ctrl+E` to search for your exact text even when there's a match. Press `Esc` to cancel.

### Albums

Album search shows up to 10 results, newest first. You can show all matches, browse an artist's discography or refresh the results.

**Play Best Audio** plays in the terminal after the description and comments load (if enabled). Press `q` to stop.

### Subscriptions and likes

The local subscription list (`c`) is separate from your YouTube subscription feed (`f`). Subscribing or unsubscribing here doesn't change your YouTube account. Likes are also local only.

You can import your YouTube subscriptions from the miscellaneous menu. This **replaces** your local list. If the import succeeds, the old list is backed up in `~/.cache/keroro-search/subscriptions/` with the date and time. If it fails or returns no channels, your list stays unchanged.

### Miscellaneous menu

| Key | Action |
| --- | --- |
| `P` | Edit settings |
| `Y` | Update `yt-dlp` |
| `l` / `L` | Like / unlike a video |
| `I` | Import YouTube subscriptions |
| `n` / `u` | Subscribe to / unsubscribe from a channel |
| `H` / `S` / `T` | Clear watch history / search history / thumbnails |
| `f` / `y` / `N` | Refresh subscription feed / recommendations / notifications |
| `t` / `s` | Clear playlist / search caches |
| `q` | Back to the main menu |

### Caching

Some results are cached to make them load faster. If a list looks old, refresh it from the miscellaneous or action menu.

- **Subscription feed and recommendations:** removed at startup if older than 6 hours
- **Date-sorted or length-filtered searches, and albums:** removed at startup if older than 7 days
- **Playlist videos and notifications:** kept until you refresh them

Settings reloads also remove expired caches.

### Notifications

Shows up to 200 videos from your YouTube notifications. It doesn't change their read status. It relies on an unofficial YouTube endpoint and internal `yt-dlp` code, so an update to either may break it.

## Configuration

Edit `~/.config/keroro-search/keroro-search.conf`, or press `m`, then `P`. The file uses Bash syntax.

| Setting | What it does |
| --- | --- |
| `IMAGE_SUPPORT` | `kitty`, `ueberzugpp`, `ueberzug`, `chafa` or `none` |
| `PREF_BROWSER` | Browser to read cookies from |
| `LINK_BROWSER` | Browser used to open links |
| `PREF_EDITOR` | Editor used for this file |
| `LIST_LENGTH` | Results per page (default: 30) |
| `ALBUM_SEARCH_LIMIT` | Albums shown at first (default: 10) |
| `DOWNLOAD_DIRECTORY` | An existing absolute path, or a folder inside your home directory. The default, `/Downloads`, means `~/Downloads` (unless `/Downloads` exists). Create the folder before downloading. |
| `COMMENTS_TOGGLE` | Show the description and comments during playback |
| `USE_NERD_FONTS` | Use Nerd Font icons (`yes`) or emoji (`no`) |
| `NOTIFICATION_ENABLED` | Turn desktop notifications on or off |

The config file lists the remaining options, with comments.

Video downloads use your normal `yt-dlp` settings. Audio downloads extract the audio and embed the thumbnail.

### Hiding videos

Videos are hidden if their title contains anything in `BANNED_KEYWORDS`. The default list includes words such as `lyrics`, `playlist`, `react`, `dance cover`, `newjeans` and `blackpink`. If search results seem to be missing, check this list.

To show everything:

```bash
BANNED_KEYWORDS=()
```

Or use your own list:

```bash
BANNED_KEYWORDS=(
    "spoiler"
    "try not to laugh"
)
```

Matching ignores case and includes parts of words, so `react` also hides "React tutorial". Changes apply to cached results too.

## 403 errors

YouTube may make you wait a few seconds before a stream can play. If mpv tries too early, you get `HTTP error 403 Forbidden`. The included `ytdl_hook.lua` waits until the stream is ready.

If you still get this error, check that `no-ytdl` is in `mpv.conf` and the hook is in `~/.config/mpv/scripts/`. To copy it manually:

```sh
mkdir -p ~/.config/mpv/scripts
cp mpv/ytdl_hook.lua ~/.config/mpv/scripts/
```

## More screenshots

<img width="1920" height="1080" alt="keroro-search screenshot" src="https://github.com/user-attachments/assets/ac9b9a6e-6eaf-4a9c-a064-2ed1f4b6cee3" />
<img width="1920" height="1080" alt="keroro-search screenshot" src="https://github.com/user-attachments/assets/a141e26f-e643-4801-8338-9251f6a94d9e" />

## License

[MIT](LICENSE)
