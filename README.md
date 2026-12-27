<h1 align="center">keroro-search</h1>

<p align="center">
  A YouTube client for the terminal. It uses <code>fzf</code> for menus, <code>yt-dlp</code> for fetching and <code>mpv</code> for playback, with thumbnail previews. No Google API key needed.
</p>

<p align="center">
  <img width="640" alt="keroro-search banner" src="screenshots/keroro-search-github.webp" />
</p>

<img width="1904" height="985" alt="keroro-search window" src="screenshots/1.webp" />

## Features

- Search for videos, playlists, channels and YouTube Music albums
- Filter video searches by length and choose the sort order
- Browse your subscription feed, recommendations, playlists and notifications
- Play video (up to 1080p, 720p, 480p, 360p or 144p) or audio only
- Play regular YouTube uploads up to 1080p in mpv with the optional NewPipeExtractor backend
- Show the description and comments in the terminal during playback
- Download video or audio
- Keep local lists of subscriptions, liked videos, saved playlists, watch history and search history
- Open videos in your browser or FreeTube, or copy the link
- Hide videos with certain words in the title

For video playback with yt-dlp, Keroro Search prefers VP9, then H.264, and skips AV1.

## Requirements

- `bash` 4.2 or newer
- `fzf`
- `yt-dlp` (nightly recommended)
- `mpv`
- `jq` 1.6 or newer
- `curl`
- `flock` (from `util-linux`) to keep video thumbnail downloads sequential
- A supported browser, signed in to YouTube. `yt-dlp` reads its cookies.

For YouTube playback with `yt-dlp`, you also need:

- `deno`, to solve YouTube's JavaScript challenges
- `bgutil-ytdlp-pot-provider`, to generate PO tokens (`yay -S bgutil-ytdlp-pot-provider`)

### Optional

| For | Install |
| --- | --- |
| Thumbnails | `kitty`, `chafa`, `ueberzug`, or `ueberzugpp` |
| Thumbnails with `ueberzugpp` | a terminal with Sixel support, and ImageMagick |
| Notifications menu | `yt-dlp` installed for Python 3 (e.g. via `pip`) |
| Album search | `ytmusicapi` installed for Python 3 |
| Desktop notifications | `notify-send` |
| Copy link | `wl-copy` (Wayland), or `xclip` or `xsel` (X11) |
| Play with NewPipeExtractor | JDK and Gradle to build, Java 17+ to run. See [setup instructions](#optional-newpipeextractor-playback). |
| Send to FreeTube | `freetube` |
| Default icons | a Nerd Font |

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

### Optional NewPipeExtractor playback

Install a JDK and Gradle, then run these commands from the checkout.
The first build downloads dependencies from Maven Central and JitPack.

```bash
gradle -p newpipe installDist
mkdir -p ~/.local/bin
ln -s "$PWD/newpipe/build/install/keroro-newpipe/bin/keroro-newpipe" ~/.local/bin/keroro-newpipe
```

With `~/.local/bin` on your `PATH`, reopen Keroro Search and choose
**Play with NewPipeExtractor** for audio-only playback or video up to 1080p.
The helper runs on Java 17 or newer.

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
| `DOWNLOAD_DIRECTORY` | Where downloads go (usually `~/Downloads`) |
| `COMMENTS_TOGGLE` | Show the description and comments during playback |
| `USE_NERD_FONTS` | Use Nerd Font icons (`yes`) or emoji (`no`) |
| `NOTIFICATION_ENABLED` | Turn desktop notifications on or off |

The config file lists the remaining options, with comments.

Video downloads use your normal `yt-dlp` settings. Audio downloads extract the audio and embed the thumbnail.

### Hiding videos

Videos are hidden if their title contains anything in `BANNED_KEYWORDS`. The default list includes words such as `lyrics`, `playlist`, `react` and `dance cover`. If search results seem to be missing, check this list.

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

<img width="1904" height="985" alt="keroro-search screenshot 2" src="screenshots/2.webp" />
<img width="1904" height="985" alt="keroro-search screenshot 3" src="screenshots/3.webp" />
<img width="1904" height="985" alt="keroro-search screenshot 4" src="screenshots/4.webp" />
<img width="1904" height="1022" alt="keroro-search screenshot 5" src="screenshots/5.webp" />
<img width="1904" height="985" alt="keroro-search screenshot 6" src="screenshots/6.webp" />
<img width="1904" height="985" alt="keroro-search screenshot 7" src="screenshots/7.webp" />
<img width="1904" height="985" alt="keroro-search screenshot 8" src="screenshots/8.webp" />
<img width="1904" height="985" alt="keroro-search screenshot 9" src="screenshots/9.webp" />

## Credits

keroro-search is based on [magic-tape](https://gitlab.com/christosangel/magic-tape) by Christos Angelopoulos.

## License

The main script and the files adapted from magic-tape are under [GPL v2](LICENSE). The Python helpers are under [MIT](LICENSES/MIT.txt). The optional NewPipe helper is under [GPL v3 or later](LICENSES/GPL-3.0-or-later.txt).
