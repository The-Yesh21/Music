"""Refresh both clients' Essential Classics catalog with public video metadata."""

import json
import re
from pathlib import Path

from yt_dlp import YoutubeDL


ROOT = Path(__file__).resolve().parent
CHANNEL = "UCohcCsF4Eon2BWj3_QD__YQ"
DESTINATIONS = (
    ROOT / "echotube/public/peaceful_music.json",
    ROOT / "echotube_flutter/assets/peaceful_music.json",
)


def upload_entries(playlist):
    for entry in playlist["entries"]:
        if entry and "entries" in entry:
            yield from upload_entries(entry)
        elif entry:
            yield entry


def main():
    # Follow the channel's video, Shorts and live tabs and exhaust their pages.
    options = {
        "extract_flat": "in_playlist",
        "skip_download": True,
        "cachedir": False,
        "quiet": True,
    }
    with YoutubeDL(options) as youtube:
        channel = youtube.extract_info(
            f"https://www.youtube.com/channel/{CHANNEL}", download=False
        )

    videos = {}
    for entry in upload_entries(channel):
        video_id = entry.get("id", "")
        title = (entry.get("title") or "").strip()
        if re.fullmatch(r"[\w-]{11}", video_id, re.ASCII) and title and title not in {
            "[Private video]", "[Deleted video]"
        }:
            videos[video_id] = {"id": video_id, "title": title}

    if not videos:
        raise RuntimeError("YouTube returned an empty uploads playlist")

    catalog = json.dumps({"items": list(videos.values())}, indent=2, ensure_ascii=False) + "\n"
    for path in DESTINATIONS:
        path.write_text(catalog, encoding="utf-8", newline="\n")
    print(f"Saved {len(videos)} uploads to both clients.")


if __name__ == "__main__":
    main()
