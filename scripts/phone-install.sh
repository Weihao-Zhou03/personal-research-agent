#!/usr/bin/env bash
# Install an ordinary ResearchPhone Debug build on one previously selected iPhone.
# Reuse the app identity. Never uninstall, erase data, revoke profiles or upload.
set -euo pipefail
umask 077
root="$(cd "$(dirname "$0")/.." && pwd)"
tls="$(cd "$1" && pwd)"
private="$(cd "$2" && pwd)"
team="$PHONE_TEAM_ID"
bundle="$PHONE_BUNDLE_ID"
phone="$PHONE_DEVICE_ID"
generator="$PHONE_XCODEGEN"
[[ "$(uname -s)" == Darwin && "$team" =~ ^[A-Z0-9]{10}$ && "$bundle" =~ ^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$ ]]
[[ "$phone" =~ ^[0-9A-Fa-f-]{20,40}$ && -x "$generator" ]]
[[ "$("$generator" version)" == "Version: 2.46.0" ]] || { echo '需要 XcodeGen 2.46.0。'; exit 1; }
python3 - "$root" "$private" "$tls" <<'PY'
import os,sys
from pathlib import Path
root=Path(sys.argv[1]).resolve()
for path in map(Path,sys.argv[2:]):
    if root in path.resolve().parents or root==path.resolve() or path.stat().st_mode & 0o077:
        sys.exit('请选择仓库外仅本人可访问的目录。')
PY
run="$(mktemp -d "$private/build.XXXXXXXX")"
echo "本机记录保存在 $run"
trap 'echo "安装未完成。请保留原 App，查看本机记录，核对 USB、解锁状态与 Xcode 登录。"' ERR
"$generator" generate --spec "$root/apple/project.yml" --project "$root/apple" > "$run/project.log" 2>&1
xcrun devicectl device info apps --device "$phone" --timeout 25 --quiet --search "$bundle" \
  --json-output "$run/before.json" > "$run/before.log" 2>&1
revision="$(python3 - "$run/before.json" "$bundle" <<'PY'
import json,sys
apps=[a for a in json.load(open(sys.argv[1]))['result']['apps'] if a['bundleIdentifier']==sys.argv[2]]
if len(apps)>1 or any(not a.get('builtByDeveloper') for a in apps):
    sys.exit('应用标识与原开发包不匹配，请在 Xcode 核对。')
print(1+int(apps[0]['bundleVersion']) if apps else 1)
PY
)"
echo "正在构建智能助手 ${revision}。若弹出钥匙串提示，请在 Mac 本机核对 codesign 请求。"
xcodebuild -project "$root/apple/PersonalResearch.xcodeproj" -scheme ResearchPhone \
  -destination "platform=iOS,id=$phone" -configuration Debug -derivedDataPath "$private/DerivedData" \
  -allowProvisioningUpdates -xcconfig "$tls/Phone.xcconfig" "DEVELOPMENT_TEAM=$team" \
  "PHONE_BUNDLE_ID=$bundle" "CURRENT_PROJECT_VERSION=$revision" \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG' build > "$run/build.log" 2>&1
app="$private/DerivedData/Build/Products/Debug-iphoneos/ResearchPhone.app"
codesign --verify --strict "$app" > "$run/codesign.log" 2>&1
security cms -D -i "$app/embedded.mobileprovision" -o "$run/profile.plist"
host="$(scutil --get LocalHostName | tr '[:upper:]' '[:lower:]').local"
openssl verify -CAfile "$tls/ca.pem" -purpose sslserver "$tls/server.pem" > "$run/cert.log" 2>&1
python3 - "$app" "$tls" "$run" "$team" "$bundle" "$revision" "$host" <<'PY'
import base64,datetime,plistlib,ssl,sys
from pathlib import Path
from urllib.parse import urlparse
app,tls,run=map(Path,sys.argv[1:4])
team,bundle,revision,host=sys.argv[4:]
info=plistlib.loads((app/'Info.plist').read_bytes())
profile=plistlib.loads((run/'profile.plist').read_bytes())
endpoint=urlparse(info['APIBaseURL'])
expiry=profile['ExpirationDate'].replace(tzinfo=datetime.timezone.utc)
valid=(info['CFBundleIdentifier']==bundle and info['CFBundleDisplayName']=='智能助手'
    and info['CFBundleVersion']==revision and profile['TeamIdentifier']==[team]
    and profile['Entitlements']['application-identifier']==team+'.'+bundle
    and profile['Entitlements'].get('get-task-allow') is True
    and expiry>datetime.datetime.now(datetime.timezone.utc)
    and endpoint.hostname==host and endpoint.scheme=='https'
    and endpoint.geturl()=='https://'+host+':'+str(endpoint.port)
    and base64.urlsafe_b64decode(info['PhoneLANAnchor'])==ssl.PEM_cert_to_DER_cert((tls/'ca.pem').read_text()))
if not valid:
    sys.exit('开发签名、版本或局域网配置校验未通过，未安装。')
print('开发描述文件到期时间',expiry.astimezone().strftime('%Y-%m-%d %H:%M:%S %Z'))
PY
xcrun devicectl device install app --device "$phone" --timeout 90 --quiet \
  --json-output "$run/install.json" "$app" > "$run/install.log" 2>&1
xcrun devicectl device info apps --device "$phone" --timeout 25 --quiet --search "$bundle" \
  --json-output "$run/apps.json" > "$run/apps.log" 2>&1
python3 - "$run/apps.json" "$bundle" "$revision" <<'PY'
import json,sys
apps=json.load(open(sys.argv[1]))['result']['apps']
if not any(a['bundleIdentifier']==sys.argv[2] and a['name']=='智能助手' and a['bundleVersion']==sys.argv[3] for a in apps):
    sys.exit('未在设备列表确认智能助手版本。')
PY
echo "已核对安装版本 ${revision}。"
if xcrun devicectl device process launch --device "$phone" --timeout 25 --quiet \
    --json-output "$run/launch.json" "$bundle" > "$run/launch.log" 2>&1; then
  echo '智能助手已启动。'
else
  echo '应用已经安装。请在 iPhone 解锁后打开智能助手，按 iOS 提示核对开发者。'
  exit 2
fi
