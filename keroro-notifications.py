#!/usr/bin/env python3
"""Read YouTube's notification inbox using yt-dlp's browser-cookie support.

Outputs one JSON object per video. This is a standalone prototype; it uses
private yt-dlp extractor methods and may need adjustment after yt-dlp updates.
"""

import argparse
import json
import os
from pathlib import Path
import sys
import tempfile


def walk(value):
    if isinstance(value, dict):
        yield value
        for child in value.values():
            yield from walk(child)
    elif isinstance(value, list):
        for child in value:
            yield from walk(child)


def parse_page(response, extractor):
    entries = []
    continuations = []
    for node in walk(response):
        notification = node.get('notificationRenderer')
        if isinstance(notification, dict):
            entry = extractor._extract_notification_renderer(notification)
            if entry and entry.get('video_id'):
                entries.append({
                    'id': entry['video_id'],
                    'url': entry['url'],
                    'title': entry.get('title') or extractor._get_text(notification, 'shortMessage') or entry['video_id'],
                    'channel': entry.get('channel'),
                    'channel_id': entry.get('channel_id'),
                    'thumbnails': entry.get('thumbnails') or [],
                    'timestamp': entry.get('timestamp'),
                    'notification_read': notification.get('read'),
                })
        continuation = node.get('continuationItemRenderer')
        if isinstance(continuation, dict):
            endpoint = continuation.get('continuationEndpoint', {})
            token = endpoint.get('continuationCommand', {}).get('token')
            if token and token not in continuations:
                continuations.append(token)
    return entries, continuations


def fetch_inbox(args):
    try:
        from yt_dlp import YoutubeDL
        from yt_dlp.networking.exceptions import HTTPError
        from yt_dlp.utils import ExtractorError
    except ImportError as error:
        raise RuntimeError('The Python yt_dlp package is required; the standalone yt-dlp executable is insufficient.') from error

    options = {
        'cookiesfrombrowser': (args.browser, args.profile),
        'quiet': True,
        'socket_timeout': 20,
        'extractor_retries': 1,
        'extractor_args': {'youtubetab': {'approximate_date': ['true']}},
    }
    with YoutubeDL(options) as ydl:
        extractor = ydl.get_info_extractor('YoutubeNotifications')
        extractor.initialize()
        config = extractor._download_ytcfg('web', 'notifications-inbox')
        if not config.get('LOGGED_IN'):
            raise RuntimeError('YouTube did not confirm a signed-in account. Check the browser/profile selection.')
        extractor._report_playlist_authcheck(config)
        query = {'browseId': 'FEnotifications_inbox'}
        entries = []
        seen_ids = set()
        seen_tokens = set()
        visitor_data = None
        while True:
            try:
                response = extractor._extract_response(
                    'notifications-inbox', query, ep='browse', ytcfg=config,
                    headers=extractor.generate_api_headers(ytcfg=config, visitor_data=visitor_data),
                )
            except ExtractorError as error:
                if (entries and 'continuation' in query
                        and isinstance(error.cause, HTTPError) and error.cause.status == 400):
                    print('YouTube rejected a later inbox page. Keeping the notifications already fetched.', file=sys.stderr)
                    return entries
                raise
            visitor_data = extractor._extract_visitor_data(response) or visitor_data
            page_entries, tokens = parse_page(response, extractor)
            for entry in page_entries:
                if entry['id'] not in seen_ids:
                    seen_ids.add(entry['id'])
                    entries.append(entry)
                    if len(entries) >= args.limit:
                        return entries
            if not tokens:
                return entries
            if len(tokens) != 1:
                raise RuntimeError('The inbox returned multiple continuation branches; pagination needs inspection.')
            token = tokens[0]
            if token in seen_tokens:
                raise RuntimeError('The inbox repeated a pagination token; refusing an incomplete result.')
            seen_tokens.add(token)
            query = {'continuation': token}


def write_output(entries, output):
    if output is None:
        for entry in entries:
            print(json.dumps(entry, ensure_ascii=False))
        return
    # Publish usable results atomically and preserve old output on fatal errors.
    output = Path(output).expanduser()
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(mode='w', encoding='utf-8', dir=output.parent,
                                         prefix=f'.{output.name}.', delete=False) as handle:
            temporary = handle.name
            for entry in entries:
                handle.write(json.dumps(entry, ensure_ascii=False) + '\n')
        os.replace(temporary, output)
    finally:
        if temporary and os.path.exists(temporary):
            os.unlink(temporary)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--browser', default='firefox', help='Browser name (default: firefox)')
    parser.add_argument('--profile', help='Explicit browser profile name or path')
    parser.add_argument('--limit', type=int, default=50, help='Maximum unique videos (default: 50)')
    parser.add_argument('--output', help='Write JSON lines atomically to this file instead of stdout')
    args = parser.parse_args()
    if args.limit < 1:
        parser.error('--limit must be at least 1')
    try:
        entries = fetch_inbox(args)
        write_output(entries, args.output)
    except Exception as error:
        print(f'Notification fetch failed: {error}', file=sys.stderr)
        return 1
    print(f'Fetched {len(entries)} unique video notifications.', file=sys.stderr)
    return 0


if __name__ == '__main__':
    sys.exit(main())
