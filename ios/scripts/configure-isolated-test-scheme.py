"""Configure generated TestAction only; build/archive/release actions stay unchanged."""
from pathlib import Path
import xml.etree.ElementTree as ET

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
