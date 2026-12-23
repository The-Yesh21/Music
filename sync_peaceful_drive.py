"""Download Essential Classics mixes via yt-dlp and upload directly to Google Drive.

Streams each mix into a temporary staging folder, uploads it directly into your
Google Drive folder (``1Wpp5YehxMHGbD4Qu8WPITnkry2ephQfC``), and immediately
deletes the temporary local file so nothing stays on disk.

Supported upload auth methods (auto-detected):
  1. ``gdrive_service_account.json`` in repo root (folder shared with service account email as Editor)
  2. ``gdrive_client_secrets.json`` (Desktop OAuth client from Google Cloud Console) -> saves ``gdrive_token.json``
  3. ``rclone`` remote (default name ``echotube_drive`` or ``--rclone-remote <name>``)
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent
CATALOG_PATH = ROOT_DIR / "echotube_flutter" / "assets" / "peaceful_music.json"
DART_DEFINES_PATH = ROOT_DIR / "echotube_flutter" / "dart_defines.json"
LEGACY_LOCAL_DIR = ROOT_DIR / "peaceful_downloads"
CLIENT_SECRETS_PATH = ROOT_DIR / "gdrive_client_secrets.json"
TOKEN_PATH = ROOT_DIR / "gdrive_token.json"
SERVICE_ACCOUNT_PATH = ROOT_DIR / "gdrive_service_account.json"

DRIVE_SCOPE = ["https://www.googleapis.com/auth/drive.file"]

BRACKET_ID_RE = re.compile(r"\[([A-Za-z0-9_-]{11})\]")
PREFIX_ID_RE = re.compile(r"^([A-Za-z0-9_-]{11})(?:$|[._\s-])")
AUDIO_EXT_RE = re.compile(r"\.(m4a|mp3|opus|ogg|aac|flac|wav|webm|mp4)$", re.I)


def load_drive_config() -> tuple[str, str]:
    folder_id = os.environ.get("GOOGLE_DRIVE_FOLDER_ID", "").strip()
    api_key = os.environ.get("GOOGLE_DRIVE_API_KEY", "").strip()
    if DART_DEFINES_PATH.exists():
        data = json.loads(DART_DEFINES_PATH.read_text(encoding="utf-8"))
        folder_id = folder_id or str(data.get("GOOGLE_DRIVE_FOLDER_ID", "")).strip()
        api_key = api_key or str(data.get("GOOGLE_DRIVE_API_KEY", "")).strip()
    return folder_id, api_key


def extract_youtube_id(filename: str) -> str | None:
    bracket = BRACKET_ID_RE.search(filename)
    if bracket:
        return bracket.group(1)
    stem = AUDIO_EXT_RE.sub("", filename).strip()
    prefix = PREFIX_ID_RE.match(stem)
    return prefix.group(1) if prefix else None


def fetch_drive_video_ids(folder_id: str, api_key: str) -> tuple[set[str], list[dict]]:
    if not folder_id or not api_key:
        return set(), []

    ids: set[str] = set()
    files: list[dict] = []
    page_token: str | None = None

    while True:
        params = {
            "q": f"'{folder_id}' in parents and trashed = false",
            "fields": "nextPageToken,files(id,name,mimeType,size)",
            "pageSize": "1000",
            "key": api_key,
        }
        if page_token:
            params["pageToken"] = page_token
        url = "https://www.googleapis.com/drive/v3/files?" + urllib.parse.urlencode(params)
        with urllib.request.urlopen(url, timeout=15) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
        for entry in payload.get("files", []):
            files.append(entry)
            yt_id = extract_youtube_id(entry.get("name", ""))
            if yt_id:
                ids.add(yt_id)
        page_token = payload.get("nextPageToken")
        if not page_token:
            break

    return ids, files


def safe_filename(text: str, max_len: int = 85) -> str:
    cleaned = re.sub(r'[<>:"/\\|?*\x00-\x1f]+', " ", text)
    cleaned = re.sub(r"\s+", " ", cleaned).strip(" .")
    if len(cleaned) > max_len:
        cleaned = cleaned[:max_len].rstrip(" .")
    return cleaned or "Peaceful Mix"


def ensure_faststart_m4a(src_path: Path, dst_path: Path) -> None:
    """Ensure the .m4a file places moov metadata first for fast HTTP range seeking."""
    tmp_path = dst_path.with_suffix(".faststart.m4a")
    ext = src_path.suffix.lower()
    codec_args = (
        ["-c:a", "copy"]
        if ext in {".m4a", ".mp4", ".aac"}
        else ["-c:a", "aac", "-b:a", "128k"]
    )
    cmd = [
        "ffmpeg",
        "-y",
        "-hide_banner",
        "-loglevel",
        "error",
        "-i",
        str(src_path),
        "-vn",
        *codec_args,
        "-movflags",
        "+faststart",
        str(tmp_path),
    ]
    subprocess.run(cmd, check=True)
    if dst_path.exists():
        dst_path.unlink()
    tmp_path.replace(dst_path)
    if src_path != dst_path and src_path.exists():
        src_path.unlink()


def build_yt_dlp_base_args(
    use_node_js: bool,
    cookies_path: str = "",
    cookies_from_browser: str = "",
) -> list[str]:
    cmd = [sys.executable, "-m", "yt_dlp", "--no-playlist"]
    if use_node_js:
        cmd.extend(["--js-runtimes", "node", "--remote-components", "ejs:github"])
    if cookies_from_browser:
        cmd.extend(["--cookies-from-browser", cookies_from_browser])
    elif cookies_path:
        cmd.extend(["--cookies", cookies_path])
    return cmd


def fetch_youtube_title(
    video_id: str,
    use_node_js: bool,
    cookies_path: str = "",
    cookies_from_browser: str = "",
) -> str:
    cmd = [
        *build_yt_dlp_base_args(
            use_node_js=use_node_js,
            cookies_path=cookies_path,
            cookies_from_browser=cookies_from_browser,
        ),
        "--no-download",
        "--print",
        "%(title)s",
        f"https://www.youtube.com/watch?v={video_id}",
    ]
    res = subprocess.run(cmd, capture_output=True, text=True, check=False)
    title = res.stdout.strip().splitlines()[0] if res.stdout.strip() else ""
    return title or video_id


def download_to_temp(
    video_id: str,
    title: str,
    temp_dir: Path,
    use_node_js: bool,
    cookies_path: str = "",
    cookies_from_browser: str = "",
) -> Path:
    clean = safe_filename(title.split("|")[0].strip() or title)
    final_path = temp_dir / f"[{video_id}] {clean}.m4a"
    raw_template = str(temp_dir / f"_raw_{video_id}.%(ext)s")
    yt_url = f"https://www.youtube.com/watch?v={video_id}"
    cmd = [
        *build_yt_dlp_base_args(
            use_node_js=use_node_js,
            cookies_path=cookies_path,
            cookies_from_browser=cookies_from_browser,
        ),
        "--no-part",
        "-f",
        "140/bestaudio[ext=m4a]/bestaudio",
        "-o",
        raw_template,
        yt_url,
    ]

    print(f"\n>>> Downloading [{video_id}] {clean} ...")
    subprocess.run(cmd, check=True)

    candidates = sorted(temp_dir.glob(f"_raw_{video_id}.*"))
    if not candidates:
        raise FileNotFoundError(f"yt-dlp produced no file for {video_id}")
    raw_file = candidates[0]
    ensure_faststart_m4a(raw_file, final_path)
    size_mb = final_path.stat().st_size / (1024 * 1024)
    print(f"    Prepared temp .m4a ({size_mb:.1f} MB): {final_path.name}")
    return final_path


def find_rclone() -> str | None:
    found = shutil.which("rclone")
    if found:
        return found
    local_app = Path(os.environ.get("LOCALAPPDATA", ""))
    if not local_app.exists():
        return None
    link = local_app / "Microsoft" / "WinGet" / "Links" / "rclone.exe"
    if link.exists():
        return str(link)
    pkg_dir = local_app / "Microsoft" / "WinGet" / "Packages"
    if pkg_dir.exists():
        matches = sorted(pkg_dir.glob("Rclone.Rclone_*/**/rclone.exe"))
        if matches:
            return str(matches[0])
    return None


def rclone_remote_exists(remote_name: str) -> bool:
    rclone_bin = find_rclone()
    if not rclone_bin:
        return False
    res = subprocess.run(
        [rclone_bin, "listremotes"],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        return False
    remotes = {line.strip().rstrip(":") for line in res.stdout.splitlines() if line.strip()}
    return remote_name in remotes


def build_google_drive_service():
    try:
        from google.auth.transport.requests import Request
        from google.oauth2 import service_account
        from google.oauth2.credentials import Credentials
        from google_auth_oauthlib.flow import InstalledAppFlow
        from googleapiclient.discovery import build
    except ImportError as exc:
        raise RuntimeError(
            "Missing packages. Run: python -m pip install google-api-python-client google-auth-oauthlib"
        ) from exc

    if SERVICE_ACCOUNT_PATH.exists():
        creds = service_account.Credentials.from_service_account_file(
            str(SERVICE_ACCOUNT_PATH), scopes=["https://www.googleapis.com/auth/drive"]
        )
        return build("drive", "v3", credentials=creds, cache_discovery=False)

    creds = None
    if TOKEN_PATH.exists():
        creds = Credentials.from_authorized_user_file(str(TOKEN_PATH), DRIVE_SCOPE)
    if not creds or not creds.valid:
        if creds and creds.expired and creds.refresh_token:
            creds.refresh(Request())
        elif CLIENT_SECRETS_PATH.exists():
            flow = InstalledAppFlow.from_client_secrets_file(
                str(CLIENT_SECRETS_PATH), DRIVE_SCOPE
            )
            creds = flow.run_local_server(port=0)
        else:
            return None
        TOKEN_PATH.write_text(creds.to_json(), encoding="utf-8")

    return build("drive", "v3", credentials=creds, cache_discovery=False)


def upload_via_google_api(service, file_path: Path, folder_id: str) -> str:
    from googleapiclient.http import MediaFileUpload

    metadata = {"name": file_path.name, "parents": [folder_id]}
    media = MediaFileUpload(
        str(file_path),
        mimetype="audio/mp4",
        chunksize=10 * 1024 * 1024,
        resumable=True,
    )
    request = service.files().create(body=metadata, media_body=media, fields="id,name")
    response = None
    while response is None:
        status, response = request.next_chunk()
        if status:
            pct = int(status.progress() * 100)
            print(f"    Uploading to Drive: {pct}%", end="\r", flush=True)
    print(f"    Uploaded to Drive (fileId={response['id']}): {file_path.name}")
    return response["id"]


def upload_via_rclone(file_path: Path, remote_name: str, folder_id: str) -> None:
    rclone_bin = find_rclone() or "rclone"
    cmd = [
        rclone_bin,
        "moveto",
        str(file_path),
        f"{remote_name}:{file_path.name}",
        "--drive-root-folder-id",
        folder_id,
        "--disable-http2",
        "--drive-chunk-size",
        "16M",
        "--timeout",
        "45s",
        "--retries",
        "10",
        "--retries-sleep",
        "5s",
        "--low-level-retries",
        "20",
        "--stats",
        "15s",
        "-v",
    ]
    print(f"    Uploading via rclone ({remote_name}:) and removing local file...")
    subprocess.run(cmd, check=True)


def print_auth_setup(folder_id: str, rclone_remote: str) -> None:
    print(
        "\nUpload authorization is not configured yet (an API key is read-only).\n"
        "Pick either ONE of these 1-minute setups so files go straight to Drive with zero local storage:\n\n"
        "Option A — rclone (no Google Cloud consent screen needed):\n"
        "  1. Install rclone: winget install Rclone.Rclone\n"
        f"  2. Run: rclone config create {rclone_remote} drive root_folder_id={folder_id} scope=drive\n"
        "     (sign in once in the browser window that opens)\n"
        "  3. Re-run: python sync_peaceful_drive.py --limit 5\n\n"
        "Option B — Google Cloud OAuth JSON:\n"
        "  1. In Google Cloud Console -> APIs & Services -> Credentials:\n"
        "     Create Credentials -> OAuth client ID -> Desktop app -> Download JSON\n"
        f"  2. Save that file as:\n     {CLIENT_SECRETS_PATH}\n"
        "  3. Re-run: python sync_peaceful_drive.py --limit 5\n",
        file=sys.stderr,
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--limit",
        type=int,
        default=5,
        help="Max mixes to sync per run (default: 5)",
    )
    parser.add_argument("--all", action="store_true", help="Sync all remaining mixes")
    parser.add_argument(
        "--ids", type=str, default="", help="Comma-separated YouTube video IDs to sync"
    )
    parser.add_argument("--status", action="store_true", help="Show Drive status only")
    parser.add_argument(
        "--rclone-remote",
        type=str,
        default="echotube_drive",
        help="rclone Drive remote name (default: echotube_drive)",
    )
    parser.add_argument(
        "--workers",
        type=int,
        default=1,
        help="Concurrent download/upload workers (default: 1)",
    )
    parser.add_argument(
        "--cookies",
        type=str,
        default="",
        help="Path to Netscape cookies.txt exported from your browser",
    )
    parser.add_argument(
        "--cookies-from-browser",
        type=str,
        default="",
        help="Browser name for yt-dlp cookie loading (e.g. chrome, edge, firefox)",
    )
    parser.add_argument(
        "--delay",
        type=float,
        default=8.0,
        help="Seconds to pause between mixes when running sequentially (default: 8)",
    )
    parser.add_argument("--folder-id", type=str, default="", help="Override Drive folder ID")
    parser.add_argument("--api-key", type=str, default="", help="Override Drive API key")
    args = parser.parse_args()

    folder_id, api_key = load_drive_config()
    if args.folder_id:
        folder_id = args.folder_id
    if args.api_key:
        api_key = args.api_key

    catalog = json.loads(CATALOG_PATH.read_text(encoding="utf-8")).get("items", [])
    drive_ids, drive_files = fetch_drive_video_ids(folder_id, api_key)

    pending_legacy = (
        sorted(
            p
            for p in LEGACY_LOCAL_DIR.iterdir()
            if p.is_file() and AUDIO_EXT_RE.search(p.name) and not p.name.startswith("_raw_")
        )
        if LEGACY_LOCAL_DIR.exists()
        else []
    )

    print(f"Catalog mixes : {len(catalog)}")
    print(f"In Google Drive: {len(drive_files)} files ({len(drive_ids)} matched IDs)")
    if pending_legacy:
        print(f"Pending local  : {len(pending_legacy)} file(s) in {LEGACY_LOCAL_DIR} (will move to Drive)")
    if args.status:
        return 0

    if not shutil.which("ffmpeg"):
        print("ERROR: ffmpeg must be on PATH.", file=sys.stderr)
        return 1

    use_rclone = rclone_remote_exists(args.rclone_remote)
    drive_service = None if use_rclone else build_google_drive_service()
    if not use_rclone and drive_service is None:
        print_auth_setup(folder_id, args.rclone_remote)
        return 2

    def upload_and_delete(local_file: Path) -> None:
        if use_rclone:
            upload_via_rclone(local_file, args.rclone_remote, folder_id)
            if local_file.exists():
                local_file.unlink()
        else:
            upload_via_google_api(drive_service, local_file, folder_id)
            if local_file.exists():
                local_file.unlink()

    # First move any previously downloaded files in peaceful_downloads/ directly to Drive.
    for existing_file in pending_legacy:
        yt_id = extract_youtube_id(existing_file.name)
        if yt_id and yt_id in drive_ids:
            existing_file.unlink()
            print(f"Removed duplicate local file already in Drive: {existing_file.name}")
            continue
        upload_and_delete(existing_file)
        if yt_id:
            drive_ids.add(yt_id)

    if LEGACY_LOCAL_DIR.exists() and not any(LEGACY_LOCAL_DIR.iterdir()):
        LEGACY_LOCAL_DIR.rmdir()

    use_node_js = shutil.which("node") is not None
    requested_ids = [s.strip() for s in args.ids.split(",") if s.strip()]
    catalog_by_id = {
        item["id"]: item.get("title", item["id"]) for item in catalog if "id" in item
    }

    targets: list[tuple[str, str]] = []
    if requested_ids:
        for vid in requested_ids:
            if vid in drive_ids:
                print(f"Skipping {vid} (already in Google Drive)")
                continue
            title = catalog_by_id.get(vid) or fetch_youtube_title(
                vid,
                use_node_js=use_node_js,
                cookies_path=args.cookies,
                cookies_from_browser=args.cookies_from_browser,
            )
            targets.append((vid, title))
    else:
        max_count = len(catalog) if args.all else max(0, args.limit)
        if max_count > 0:
            for item in catalog:
                vid = item.get("id", "").strip()
                if not vid or vid in drive_ids:
                    continue
                targets.append((vid, item.get("title", vid)))
                if len(targets) >= max_count:
                    break

    if not targets:
        print("Everything requested is already in Google Drive (0 local files left).")
        return 0

    workers = max(1, min(args.workers, len(targets)))
    print(
        f"\nSyncing {len(targets)} mix(es) directly to Google Drive with {workers} worker(s) "
        "(no local storage kept)..."
    )

    def sync_one(vid: str, title: str) -> bool:
        with tempfile.TemporaryDirectory(prefix=f"echotube_{vid}_") as tmp:
            temp_dir = Path(tmp)
            temp_file: Path | None = None
            try:
                temp_file = download_to_temp(
                    vid,
                    title,
                    temp_dir,
                    use_node_js=use_node_js,
                    cookies_path=args.cookies,
                    cookies_from_browser=args.cookies_from_browser,
                )
                upload_and_delete(temp_file)
                return True
            except Exception as exc:
                print(f"FAILED [{vid}]: {exc}", file=sys.stderr)
                if temp_file and temp_file.exists():
                    temp_file.unlink()
                return False

    completed = 0
    failed = 0
    if workers == 1:
        for idx, (vid, title) in enumerate(targets):
            if idx > 0 and args.delay > 0:
                time.sleep(args.delay)
            if sync_one(vid, title):
                drive_ids.add(vid)
                completed += 1
            else:
                failed += 1
    else:
        with ThreadPoolExecutor(max_workers=workers) as pool:
            futures = {pool.submit(sync_one, vid, title): vid for vid, title in targets}
            for fut in as_completed(futures):
                vid = futures[fut]
                if fut.result():
                    drive_ids.add(vid)
                    completed += 1
                else:
                    failed += 1
                print(f"Progress: {completed} uploaded, {failed} failed, {len(targets) - completed - failed} remaining.")

    print(
        f"\nFinished! Uploaded {completed} mix(es) ({failed} failed) to Google Drive "
        "with 0 local audio files left on disk."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
