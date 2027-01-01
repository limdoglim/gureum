"""Assemble private staging sources and IMK metadata without editing the checkout."""
import plistlib
import shutil
import struct
import sys
from pathlib import Path

root, work, stage = map(Path, sys.argv[1:4])
minimum = sys.argv[4]
base = "org.youknowone.inputmethod.Gureum"
preview = base + ".preview"
suite = "org.youknowone.Gureum"
version = "1.13.3-preview.20"
app = stage / "GureumPreview.app/Contents"
resources = app / "Resources"
source = stage / "sources"
source.mkdir()
resources.mkdir(parents=True)
# Package the original PNGs byte-for-byte. iconutil needs a GUI session on
# some SDKs even when the input already contains every required size.
def chunk(tag, payload):
    return tag.encode("ascii") + struct.pack(">I", len(payload) + 8) + payload


icons = root / "OSX/Assets.xcassets/AppIcon.appiconset"
images = []
for size, normal, retina in (
    (16, "icp4", "ic11"), (32, "icp5", "ic12"), (128, "ic07", "ic13"),
    (256, "ic08", "ic14"), (512, "ic09", "ic10"),
):
    for suffix, tag in (("", normal), ("@2x", retina)):
        data = (icons / f"icon_{size}x{size}{suffix}.png").read_bytes()
        images.append(chunk(tag, data))
(resources / "GureumPreview.icns").write_bytes(chunk("icns", b"".join(images)))
for path in sorted((root / "OSXCore").glob("*.swift")):
    text = path.read_text()
    text = text.replace(base + ".", preview + ".")
    text = text.replace(f'"{suite}"', f'"{suite}.preview"')
    (source / path.name).write_text(text)
config = (source / "Configuration.swift").read_text()
if f'"{suite}.preview"' not in config:
    raise SystemExit("Expected isolated configuration suite not found")

info = plistlib.loads((root / "OSX/Info.plist").read_bytes())
for key in ("NSMainNibFile", "NSAppTransportSecurity", "NSUserNotificationAlertStyle",
            "CFBundleSignature", "HIMHelpAppleTitle", "CFBundleGetInfoString"):
    info.pop(key, None)
info.update(
    CFBundleExecutable="GureumPreview", CFBundleIdentifier=preview,
    CFBundleName="Gureum Preview", CFBundleDisplayName="Gureum Preview",
    CFBundleIconFile="GureumPreview.icns", CFBundleDevelopmentRegion="ko",
    CFBundleVersion="113.3.20", CFBundleShortVersionString=version.split("-")[0],
    GureumPreviewVersion=version, LSUIElement=True,
    LSMinimumSystemVersion=minimum,
    InputMethodConnectionName="org.youknowone.inputmethod.Gureum.preview_Connection",
    TISInputSourceID=preview, TICapsLockLanguageSwitchCapable=False,
    tsInputMethodIconFileKey="han2.png",
)
mode_info = info["ComponentInputModeDict"]
modes = {}
for name in ("han2", "qwerty"):
    key = f"{preview}.{name}"
    mode = mode_info["tsInputModeListKey"][f"{base}.{name}"]
    mode.update(TISInputSourceID=key, tsInputModeDefaultStateKey=True,
                TICapsLockLanguageSwitchCapable=False)
    modes[key] = mode
    for scale in ("", "@2x"):
        image = f"{name}{scale}.png"
        shutil.copyfile(root / f"OSX/Assets.xcassets/{name}.imageset" / image, resources / image)
mode_info["tsInputModeListKey"] = modes
mode_info["tsVisibleInputModeOrderedArrayKey"] = list(modes)
(app / "Info.plist").write_bytes(plistlib.dumps(info, sort_keys=False))
for language, title, han2, qwerty in (
    ("ko", "구름 미리보기", "두벌식 (구름 미리보기)", "쿼티 (구름 미리보기)"),
    ("en", "Gureum Preview", "2-Set Korean (Gureum Preview)", "QWERTY (Gureum Preview)"),
):
    loc = resources / f"{language}.lproj"
    loc.mkdir()
    values = {"CFBundleName": title, "CFBundleDisplayName": title, preview: title,
              preview + ".han2": han2, preview + ".qwerty": qwerty}
    (loc / "InfoPlist.strings").write_bytes(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))

notices = resources / "Licenses"
notices.mkdir()
for path, name in (
    (root / "COPYING", "Gureum"), (root / "OSX/Icons/COPYING", "Icons"),
    (work / "fuse/LICENSE", "Fuse"), (work / "swiftup/LICENSE", "SwiftUp"),
    (work / "libhangul/COPYING", "libhangul"), (work / "objc/COPYING", "libhangul-objc"),
):
    if path.is_file():
        shutil.copyfile(path, notices / (name + ".txt"))
    else:
        raise SystemExit(f"Missing license for distribution: {path}")
