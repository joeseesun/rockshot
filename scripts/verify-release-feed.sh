#!/usr/bin/env bash
# [INPUT]: 依赖 Rockshot/Resources/Info.plist 中的 SUFeedURL、curl、xmllint 与 python3。
# [OUTPUT]: 校验线上 Sparkle appcast.xml 返回 HTTP 200、XML 合法、顶部条目版本/构建号匹配，且条目内全部 enclosure URL 返回 HTTP 200 且 content-length 与 length 精确一致。
# [POS]: scripts/ 的发版后实测门禁脚本；任何 macOS GitHub Release 发布后必须通过本脚本才算完成。
# [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
set -euo pipefail

EXPECTED_VERSION="${1:?Usage: verify-release-feed.sh <shortVersion> <buildNumber>}"
EXPECTED_BUILD="${2:?Usage: verify-release-feed.sh <shortVersion> <buildNumber>}"

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PRIMARY_FEED_URL="$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$ROOT_DIR/Rockshot/Resources/Info.plist")"
GITHUB_LEGACY_FEED_URL="https://github.com/joeseesun/rockshot/releases/latest/download/appcast.xml"

verify_one_feed() {
  local feed_url="$1"
  echo "==> Verifying live Sparkle feed: $feed_url"
  local tmp_xml
  tmp_xml="$(mktemp -t rockshot-appcast.XXXXXX.xml)"
  local http_code
  http_code="$(curl -sSL -w '%{http_code}' -o "$tmp_xml" "$feed_url")"
  if [[ "$http_code" != "200" ]]; then
    rm -f "$tmp_xml"
    echo "FAIL: feed returned HTTP $http_code (expected 200): $feed_url" >&2
    exit 1
  fi

  xmllint --noout "$tmp_xml"
  echo "    appcast.xml HTTP 200 & XML valid ($(wc -c < "$tmp_xml" | tr -d ' ') bytes)"

  python3 - "$tmp_xml" "$EXPECTED_VERSION" "$EXPECTED_BUILD" <<'PY'
import sys, urllib.request, xml.etree.ElementTree as ET

xml_path, exp_ver, exp_build = sys.argv[1], sys.argv[2], sys.argv[3]
ns = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}
tree = ET.parse(xml_path)
item = tree.find("./channel/item")
if item is None:
    sys.exit("FAIL: no <item> found in appcast.xml")

got_ver = item.findtext("sparkle:shortVersionString", namespaces=ns)
got_build = item.findtext("sparkle:version", namespaces=ns)
if got_ver != exp_ver or got_build != exp_build:
    sys.exit(f"FAIL: top item is {got_ver} ({got_build}), expected {exp_ver} ({exp_build})")
print(f"    top item matches: {got_ver} ({got_build})")

enclosures = item.findall(".//enclosure")
if not enclosures:
    sys.exit("FAIL: no <enclosure> found in top <item>")

for enc in enclosures:
    url = enc.attrib.get("url", "")
    expected_len = enc.attrib.get("length", "")
    ed_sig = enc.attrib.get(f"{{{ns['sparkle']}}}edSignature", "")
    if not url or not expected_len or not ed_sig:
        sys.exit(f"FAIL: incomplete enclosure attributes: {enc.attrib}")
    req = urllib.request.Request(url, method="HEAD")
    with urllib.request.urlopen(req, timeout=30) as resp:
        status = resp.status
        actual_len = resp.headers.get("Content-Length", "")
        if status != 200:
            sys.exit(f"FAIL: enclosure HTTP {status}: {url}")
        if actual_len and actual_len != expected_len:
            sys.exit(f"FAIL: length mismatch for {url}: appcast={expected_len}, live={actual_len}")
        print(f"    enclosure HTTP 200 & length={actual_len}: {url.rsplit('/', 1)[-1]}")
PY
  rm -f "$tmp_xml"
}

verify_one_feed "$PRIMARY_FEED_URL"
if [[ "$PRIMARY_FEED_URL" != "$GITHUB_LEGACY_FEED_URL" ]]; then
  verify_one_feed "$GITHUB_LEGACY_FEED_URL"
fi

echo "==> PASS: live Sparkle update feeds verified for $EXPECTED_VERSION ($EXPECTED_BUILD)"
