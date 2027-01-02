"""Configure isolated TestAction and manual simulator Files registration.
Build/archive/release actions stay unchanged; push/release Info.plist is untouched.
"""
from pathlib import Path
import xml.etree.ElementTree as ET
import os
import plistlib

root = Path(__file__).resolve().parents[1]
scheme = root / "GuPiao.xcodeproj/xcshareddata/xcschemes/GuPiao.xcscheme"
tree = ET.parse(scheme)
action = tree.getroot().find("TestAction")
if action is None:
    raise RuntimeError("Missing TestAction; refusing to skip isolated tests")
action.set("shouldUseLaunchSchemeArgsEnv", "NO")
environment = action.find("EnvironmentVariables")
if environment is None:
    environment = ET.SubElement(action, "EnvironmentVariables")
for key, value in {
    "GUPIAO_ISOLATED_TEST_HOST": "1",
    "GUPIAO_RENDER_DIR": str(root / "RenderEvidence"),
}.items():
    entry = next((item for item in environment if item.get("key") == key), None)
    if entry is None:
        entry = ET.SubElement(environment, "EnvironmentVariable")
    entry.set("key", key)
    entry.set("value", value)
    entry.set("isEnabled", "YES")
tree.write(scheme)
print("Configured isolated TestAction; no build/archive/release action changed")

# Register only the ephemeral manual CI simulator app's Documents location with
# the system FileProvider. This creates no backup file and never saves on behalf
# of the UI test. The real ShareLink Save to Files and fileImporter must do that.
# Release/push builds never receive these generated Info.plist properties.
if (os.environ.get("GITHUB_EVENT_NAME") == "workflow_dispatch"
        and os.environ.get("GITHUB_REF") == "refs/heads/fix/account-safety-foundation"):
    info = root / "App/Info.plist"
    properties = plistlib.loads(info.read_bytes())
    properties["UIFileSharingEnabled"] = True
    properties["LSSupportsOpeningDocumentsInPlace"] = True
    info.write_bytes(plistlib.dumps(properties))
    print("Registered isolated simulator Documents with Files; no files written to Documents")
