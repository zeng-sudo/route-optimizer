import os, json
from pathlib import Path
fields = {"amapIOSKey":"AMAP_IOS_KEY", "amapWebServiceKey":"AMAP_WEB_SERVICE_KEY", "amapJSKey":"AMAP_JS_KEY", "amapSecurityCode":"AMAP_SECURITY_CODE", "doubaoAPIKey":"DOUBAO_API_KEY"}
# Empty values allow offline build and tests; runtime reports missing config.
lines = ["// Generated locally. Do not commit.", "enum LocalSecrets {"]
for field, env in fields.items():
    value = os.getenv(env, "")
    if any(ord(c) < 32 or ord(c) > 126 for c in value):
        raise ValueError(f"Invalid characters in {env}")
    lines.append(f"    static let {field} = {json.dumps(value)}")
lines.append("}")
Path("RouteOptimizer/LocalSecrets.swift").write_text("\n".join(lines)+"\n", encoding="utf-8")
print("Generated local configuration (values not printed).")
