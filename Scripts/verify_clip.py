"""Check a local reference MOV independently of AVFoundation. Requires FFmpeg."""
import argparse
import json
import math
from pathlib import Path
import subprocess
import sys


def run(tool, *args):
    result = subprocess.run([tool, "-v", "error", *args], capture_output=True, text=True)
    if result.returncode or result.stderr.strip():
        raise ValueError(result.stderr.strip() or f"{tool} failed")
    return result.stdout


def inspect(path, require_audio=False):
    path = path.resolve(strict=True)
    if not path.is_file() or path.stat().st_size == 0:
        raise ValueError("Expected a nonempty movie file")
    media = json.loads(run("ffprobe", "-show_streams", "-show_format", "-of", "json", str(path)))
    video = [s for s in media["streams"] if s["codec_type"] == "video"
             and not s.get("disposition", {}).get("attached_pic")]
    audio = [s for s in media["streams"] if s["codec_type"] == "audio"]
    if not video:
        raise ValueError("No video stream")
    if require_audio and not audio:
        raise ValueError("No audio stream")
    track = video[0]
    duration = float(media["format"].get("duration", 0))
    if not math.isfinite(duration) or duration <= 0 or min(track["width"], track["height"]) <= 0:
        raise ValueError("Invalid dimensions or duration")
    # Fail on decode errors, even if the container header and track list look healthy.
    progress = run("ffmpeg", "-nostdin", "-xerror", "-progress", "pipe:1", "-i", str(path),
                   "-map", f"0:{track['index']}", "-map", "0:a?", "-f", "null", "-")
    frames = [int(line.split("=")[1]) for line in progress.splitlines() if line.startswith("frame=")]
    if not frames or frames[-1] < 1:
        raise ValueError("No decoded video frames")
    fields = ["codec_name", "codec_tag_string", "width", "height", "avg_frame_rate", "pix_fmt",
              "color_range", "color_space", "color_transfer", "color_primaries", "bits_per_raw_sample"]
    return {
        "file": path.name, "bytes": path.stat().st_size, "seconds": duration,
        "decoded_video_frames": frames[-1], "audio_tracks": len(audio),
        "video": {field: track.get(field, "unknown") for field in fields},
    }


def compare(report, result):
    text = report.read_text(encoding="utf-8")
    video = result["video"]
    for value in (result["file"], f"{video['width']} × {video['height']} encoded · {video['codec_tag_string']}",
                  f"Audio tracks · {result['audio_tracks']}"):
        if value not in text.splitlines():
            raise ValueError(f"Measurement mismatch or missing line in {report.name}: {value}")
    if "Delivered · " not in text or "Delivered · no frame" in text:
        raise ValueError("No live data buffer measurement in report")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("movie", type=Path)
    parser.add_argument("--require-audio", action="store_true")
    parser.add_argument("--compare", action="store_true", help="Check matching .txt from Camera Lab")
    args = parser.parse_args()
    try:
        result = inspect(args.movie, args.require_audio)
        if args.compare:
            compare(args.movie.with_suffix(".txt"), result)
            result["report_check"] = "filename, dimensions, codec tag, audio count and probe present"
        print(json.dumps(result, indent=2))
    except (OSError, ValueError, KeyError) as error:
        sys.exit(f"Clip check failed: {error}")
