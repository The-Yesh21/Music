"""Batch-import authorized audio files into EchoTube's Drive folder.

Name source files [YouTubeVideoID] Title.ext to match the channel catalog.
Original files and existing Drive recordings are preserved.
"""

import argparse
import json
import re
import subprocess
import tempfile
from pathlib import Path

from sync_peaceful_drive import (
    AUDIO_EXT_RE,
    CATALOG_PATH,
    extract_youtube_id,
    load_drive_config,
    safe_filename,
)

GB = 1_000_000_000
MAX_FOLDER_BYTES = 13 * GB
ACCOUNT_RESERVE = GB


def rclone_json(remote, folder_id, command):
    flags = ["--json"] if command == "about" else ["--files-only", "--recursive"]
    result = subprocess.run(
        ["rclone", command, f"{remote}:", "--drive-root-folder-id", folder_id, *flags],
        check=True, capture_output=True, text=True, encoding="utf-8",
    )
    return json.loads(result.stdout)


def inventory(remote, folder_id):
    files = rclone_json(remote, folder_id, "lsjson")
    quota = rclone_json(remote, folder_id, "about")
    if not isinstance(quota.get("free"), int):
        raise RuntimeError("Drive did not report available storage")
    used = sum(max(0, item["Size"]) for item in files)
    ids = {extract_youtube_id(item["Name"]) for item in files
           if "/" not in item["Path"]}
    return ids, used, quota["free"]


def remaining_capacity(folder_bytes, free_bytes, budget):
    return max(0, min(budget - folder_bytes, free_bytes - ACCOUNT_RESERVE))


def normalize_title(title):
    return re.sub(r"[\W_]+", "", title.casefold())


def match_source(source, catalog):
    video_id = extract_youtube_id(source.name)
    if video_id:
        return video_id if video_id in catalog else None
    title = normalize_title(source.stem)
    matches = [
        video_id for video_id, name in catalog.items()
        if title in {normalize_title(name), normalize_title(name.split("|")[0].strip())}
    ]
    return matches[0] if len(matches) == 1 else None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-dir", type=Path)
    parser.add_argument("--status", action="store_true")
    parser.add_argument("--remote", default="echotube_drive")
    parser.add_argument("--max-gb", type=float, default=13)
    parser.add_argument("--bitrate", type=int, choices=(32, 48, 64, 96, 128), default=32)
    args = parser.parse_args()
    if not 0 < args.max_gb <= MAX_FOLDER_BYTES / GB:
        parser.error("--max-gb must be between 0 and 13")
    if not args.status and (args.source_dir is None or not args.source_dir.is_dir()):
        parser.error("--source-dir must identify an existing authorized audio folder")

    folder_id, _ = load_drive_config()
    if not folder_id:
        parser.error("Google Drive folder configuration is missing")

    budget = int(args.max_gb * GB)
    catalog = {item["id"]: item["title"] for item in json.loads(
        CATALOG_PATH.read_text(encoding="utf-8"))["items"]}
    ids, used, free = inventory(args.remote, folder_id)
    print(f"Channel recordings available in Drive: {len(ids & catalog.keys())}/{len(catalog)}")
    print(f"Folder: {used / GB:.2f} GB / {budget / GB:.2f} GB")
    print(f"Available import budget: {remaining_capacity(used, free, budget) / GB:.2f} GB")
    if args.status:
        return 0

    uploaded = 0
    failed = 0
    for source in sorted(args.source_dir.iterdir()):
        if not source.is_file() or not AUDIO_EXT_RE.search(source.name):
            continue
        video_id = match_source(source, catalog)
        if video_id not in catalog:
            print(f"Skipped unmatched recording: {source.name}")
            continue
        if video_id in ids:
            continue

        name = f"[{video_id}] {safe_filename(catalog[video_id])}.opus"
        with tempfile.TemporaryDirectory(prefix="echotube_import_") as tmp:
            encoded = Path(tmp) / name
            try:
                subprocess.run(
                    ["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error",
                     "-i", str(source), "-map", "0:a:0", "-vn", "-c:a", "libopus",
                     "-b:a", f"{args.bitrate}k", "-vbr", "off", "-application", "audio",
                     str(encoded)], check=True,
                )
                # Refresh both the account quota and folder listing before writing.
                ids, used, free = inventory(args.remote, folder_id)
                if video_id in ids:
                    continue
                if encoded.stat().st_size > remaining_capacity(used, free, budget):
                    print(f"Storage cap reached; skipped {name}")
                    continue
                subprocess.run(
                    ["rclone", "copyto", str(encoded), f"{args.remote}:{name}",
                     "--drive-root-folder-id", folder_id, "--ignore-existing",
                     "--retries", "3", "--low-level-retries", "5"], check=True,
                )
                uploaded += 1
                ids.add(video_id)
                print(f"Imported {name}")
            except (OSError, subprocess.CalledProcessError) as exc:
                failed += 1
                print(f"Import failed for {source.name}: {type(exc).__name__}")

    ids, used, _ = inventory(args.remote, folder_id)
    print(f"Imported {uploaded}; failed {failed}; channel coverage {len(ids & catalog.keys())}/{len(catalog)}")
    print(f"Final folder size: {used / GB:.2f} GB")
    return int(failed > 0)


if __name__ == "__main__":
    raise SystemExit(main())
