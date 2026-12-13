"""Check the unsigned xtool archive before passing it to a device signer."""
import plistlib
from pathlib import Path
import sys
from zipfile import ZipFile


def check(path):
    with ZipFile(path) as ipa:
        base = "Payload/CineLogCamera.app/"
        if ipa.testzip() is not None:
            raise ValueError("Damaged IPA")
        info = plistlib.loads(ipa.read(base + "Info.plist"))
        if not ipa.getinfo(base + "CineLogCamera").file_size:
            raise ValueError("Missing app binary")
        if base + "embedded.mobileprovision" in ipa.namelist():
            raise ValueError("A provisioning profile cannot be published with this build")
        source = Path(__file__).resolve().parents[1]
        manifest = (source / "App/PrivacyInfo.xcprivacy").read_bytes()
        if plistlib.loads(ipa.read(base + "PrivacyInfo.xcprivacy")) != plistlib.loads(manifest):
            raise ValueError("Privacy manifest mismatch")
        required = plistlib.loads((source / "App/Info.plist").read_bytes())
        required.update(CFBundleIdentifier="dev.cinelog.lab.ios3cdaca5c0cef",
                        CFBundleExecutable="CineLogCamera", UIDeviceFamily=[1],
                        CFBundleSupportedPlatforms=["iPhoneOS"], MinimumOSVersion="16.0")
        for key, value in required.items():
            if info.get(key) != value:
                raise ValueError(f"Unexpected {key}: {info.get(key)!r}")
        print(f"Verified {path.name} bundle contents for {info['CFBundleIdentifier']}")


if __name__ == "__main__":
    check(Path(sys.argv[1]))
