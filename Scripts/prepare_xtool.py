"""Stage the app for xtool without changing the portable root Swift package."""
from pathlib import Path
import plistlib
import shutil
import sys


ROOT = Path(__file__).resolve().parents[1]
STAGE = ROOT / ".build" / "xtool-app"
FOLDERS = ("App", "Camera", "LabCore", "Recording", "UI")


def stage(dest):
    target = dest / "Sources" / "CineLogCamera"
    inputs = [src for folder in FOLDERS for src in (ROOT / folder).rglob("*.swift")]
    relative = {src.relative_to(ROOT) for src in inputs}
    extras = [p for p in target.rglob("*.swift") if p.relative_to(target) not in relative]
    if extras:
        sys.exit(f"Stale source in staging folder. Move {dest} aside and retry.")
    for src in inputs:
        out = target / src.relative_to(ROOT)
        out.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, out)
    for name in ("Package.swift", "xtool.yml"):
        shutil.copyfile(ROOT / "Packaging" / name, dest / name)
    shutil.copyfile(ROOT / "App/PrivacyInfo.xcprivacy", dest / "PrivacyInfo.xcprivacy")
    info = plistlib.loads((ROOT / "App/Info.plist").read_bytes())
    info.update(CFBundleDisplayName="CineLog Lab", CFBundleShortVersionString="0.3.0",
                CFBundleVersion="3", UIDeviceFamily=[1],
                UIApplicationSceneManifest={"UIApplicationSupportsMultipleScenes": False})
    (dest / "Info.plist").write_bytes(plistlib.dumps(info))
    return len(inputs)


if __name__ == "__main__":
    print(f"Staged {stage(STAGE)} Swift sources in {STAGE}")
