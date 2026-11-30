#!/usr/bin/env python3
"""YouTube Music discovery and cached album metadata for keroro-search."""

import argparse
import hashlib
import json
import re
import sys
import tempfile
from pathlib import Path


def cached(kind, key, limit, refresh, fetch):
    digest = hashlib.sha256(key.encode()).hexdigest()
    path = Path.home() / ".cache/keroro-search/json" / f"search-ymusic-{kind}-{digest}.json"
    try:
        previous = json.loads(path.read_text())
    except (OSError, ValueError):
        previous = None

    if previous and not refresh and previous["limit"] >= limit:
        return previous["rows"]

    rows = fetch()
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as temp:
        temporary_path = Path(temp.name)
        try:
            json.dump({"limit": limit, "rows": rows}, temp)
            temp.close()
            temporary_path.replace(path)
        finally:
            temporary_path.unlink(missing_ok=True)
    return rows


def artist_albums(client, artist_id):
    shelf = client.get_artist(artist_id).get("albums") or {}
    if shelf.get("browseId"):
        return client.get_artist_albums(shelf["browseId"], shelf.get("params") or "", limit=None)
    return shelf.get("results", [])


def clean(value):
    return " ".join(str(value or "").split())


def release_key(row):
    year = clean(row.get("year") or row.get("release_year"))
    date = clean(row.get("releaseDate") or row.get("release_date")).replace("-", "")
    if re.fullmatch(r"[0-9]{8}", date):
        return date
    return year + "0000" if re.fullmatch(r"[0-9]{4}", year) else ""


def print_albums(rows):
    seen = set()
    for row in sorted(rows, key=release_key, reverse=True):
        album_id = row.get("browseId") or ""
        title = clean(row.get("title"))
        if not re.fullmatch(r"MPRE[A-Za-z0-9_-]+", album_id) or not title or album_id in seen:
            continue
        seen.add(album_id)
        year = release_key(row)[:4] or "----"
        artists = ", ".join(clean(artist.get("name")) for artist in row.get("artists") or [])
        label = f"{year}  {title}"
        if artists:
            label += f"  ·  {artists}"
        playlist_id = row.get("audioPlaylistId") or ""
        identifier = playlist_id if re.fullmatch(r"OLAK[A-Za-z0-9_-]+", playlist_id) else album_id
        print(identifier, title, label, sep="\t")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("search", "artists", "discography", "playlist"))
    parser.add_argument("query")
    parser.add_argument("--limit", type=int, default=10)
    parser.add_argument("--all", action="store_true")
    parser.add_argument("--refresh", action="store_true")
    args = parser.parse_args()

    def fetch():
        from ytmusicapi import YTMusic

        client = YTMusic()
        if args.mode == "playlist":
            playlist_id = client.get_album(args.query).get("audioPlaylistId") or ""
            if not re.fullmatch(r"OLAK[A-Za-z0-9_-]+", playlist_id):
                raise ValueError("No track playlist is available for this album.")
            return playlist_id
        if args.mode == "discography":
            return artist_albums(client, args.query)
        return client.search(
            args.query, filter="albums" if args.mode == "search" else "artists", limit=limit
        )[:limit]

    # search() requires an integer continuation limit.
    limit = sys.maxsize if args.all else args.limit
    key = args.query.casefold() if args.mode in ("search", "artists") else args.query
    try:
        rows = cached(args.mode, key, limit, args.refresh, fetch)
    except ImportError:
        print("Album discovery requires the Python package ytmusicapi.", file=sys.stderr)
        return 1
    except Exception as error:
        print(f"YouTube Music request failed: {error}", file=sys.stderr)
        return 1

    if args.mode == "playlist":
        print(rows)
    elif args.mode == "artists":
        for row in rows[:limit]:
            identifier = row.get("browseId") or ""
            name = clean(row.get("artist") or row.get("title"))
            if re.fullmatch(r"UC[A-Za-z0-9_-]+", identifier) and name:
                print(identifier, name, sep="\t")
    else:
        print_albums(rows[:limit] if args.mode == "search" else rows)
    return 0


if __name__ == "__main__":
    sys.exit(main())
