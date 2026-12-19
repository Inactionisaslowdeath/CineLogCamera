"""Check the unsigned xtool archive before passing it to a device signer."""
import plistlib
from pathlib import Path
import struct
import sys
from zipfile import ZipFile


def check(path):
    with ZipFile(path) as ipa:
        base = "Payload/CineLogCamera.app/"
        if ipa.testzip() is not None:
            raise ValueError("Damaged IPA")
        info = plistlib.loads(ipa.read(base + "Info.plist"))
        binary = ipa.read(base + "CineLogCamera")
        magic, arch, _, kind, count = struct.unpack_from("<5I", binary)
        if (magic, arch, kind) != (0xFEEDFACF, 0x0100000C, 2):
            raise ValueError("Expected an arm64 Mach-O executable")
        offset = 32
        for _ in range(count):
            command, size = struct.unpack_from("<II", binary, offset)
            if command == 0x32:  # LC_BUILD_VERSION
                if struct.unpack_from("<I", binary, offset + 8)[0] != 2:
                    raise ValueError("Executable does not target physical iOS devices")
                break
            offset += size
        else:
            raise ValueError("Missing Mach-O platform declaration")
        if base + "embedded.mobileprovision" in ipa.namelist():
            raise ValueError("A provisioning profile cannot be published with this build")
        source = Path(__file__).resolve().parents[1]
        manifest = (source / "App/PrivacyInfo.xcprivacy").read_bytes()
        if plistlib.loads(ipa.read(base + "PrivacyInfo.xcprivacy")) != plistlib.loads(manifest):
            raise ValueError("Privacy manifest mismatch")
        required = plistlib.loads((source / "App/Info.plist").read_bytes())
        required.update(CFBundleIdentifier="dev.cinelog.lab.ios3cdaca5c0cef",
                        CFBundleExecutable="CineLogCamera", UIDeviceFamily=[1],
                        CFBundleShortVersionString="0.4.0", CFBundleVersion="4",
                        CFBundleSupportedPlatforms=["iPhoneOS"], MinimumOSVersion="16.0")
        for key, value in required.items():
            if info.get(key) != value:
                raise ValueError(f"Unexpected {key}: {info.get(key)!r}")
        print(f"Verified {path.name} bundle contents for {info['CFBundleIdentifier']}")


if __name__ == "__main__":
    check(Path(sys.argv[1]))
