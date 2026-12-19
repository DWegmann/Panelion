#!/bin/bash
set -euo pipefail

tool_dir=$(cd "$(dirname "$0")" && pwd)
dashboard="${COMPARISON_DASHBOARD:-$tool_dir/dashboard.json}"
cd "$tool_dir/../.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

version=13.3.2
case "$(uname -m)" in
    arm64) checksum=2b049cca6ab20cb810026da011ed27427870401b12d217fda94230817a223deb ;;
    x86_64) checksum=fb0b5d081fa05a83930d1056d46556777c5d0cf284a6b4276da28955c33a784f ;;
    *) printf 'Diese Mac-Architektur wird nicht unterstützt.\n' >&2; exit 1 ;;
esac
default_cache="$HOME/.codex/project-assets/Panelion/.build/chart-comparison"
if [[ -d /Volumes/NVME_1TB/Codex-Project-Assets ]]; then
    default_cache="/Volumes/NVME_1TB/Codex-Project-Assets/GrafanaiPad/.build/chart-comparison"
fi
cache="${COMPARISON_CACHE_DIR:-$default_cache}"
mkdir -p "$cache"
distribution="$cache/grafana-$version"
if [[ ! -x "$distribution/bin/grafana" ]]; then
    mkdir -p "$distribution"
    archive="$distribution/grafana.tar.gz"
    curl --fail --silent --show-error --location --retry 2 --max-time 180 \
        "https://dl.grafana.com/grafana/release/$version/grafana_${version}_44555861735_darwin_$(uname -m).tar.gz" \
        --output "$archive"
    printf '%s  %s\n' "$checksum" "$archive" | shasum -a 256 -c
    tar -xzf "$archive" -C "$distribution" --strip-components=1
fi

simulator=${COMPARISON_SIMULATOR:-$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = [d for group in json.load(sys.stdin)["devices"].values() for d in group if d["name"].startswith("iPad")]
if not devices:
    sys.exit("Kein iPad-Simulator gefunden.")
print(next((d for d in devices if d["state"] == "Booted"), devices[-1])["udid"])
')}
bundle_id=eu.dwegmann.GrafanaViewer.Comparison
run_dir=$(mktemp -d "$cache/run.XXXXXX")
port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
origin="http://localhost:$port"
printf 'Ergebnisse: %s\n' "$run_dir"
local_grafana_pid=
trap 'if [[ -n "$local_grafana_pid" ]]; then kill "$local_grafana_pid" 2>/dev/null || true; wait "$local_grafana_pid" 2>/dev/null || true; fi' EXIT

mkdir -p "$run_dir"/{data,dashboards,provisioning/datasources,provisioning/dashboards,src}
cp "$dashboard" "$run_dir/dashboards/dashboard.json"
cat > "$run_dir/provisioning/datasources/testdata.yaml" <<'YAML'
apiVersion: 1
datasources:
  - name: Vergleichsdaten
    type: grafana-testdata-datasource
    uid: comparison-data
    access: proxy
YAML
cat > "$run_dir/provisioning/dashboards/comparison.yaml" <<YAML
apiVersion: 1
providers:
  - name: Chartvergleich
    type: file
    options:
      path: "$run_dir/dashboards"
YAML
GF_SERVER_HTTP_ADDR=127.0.0.1 GF_SERVER_HTTP_PORT="$port" GF_SERVER_ROOT_URL="$origin/" \
    GF_PATHS_DATA="$run_dir/data" GF_PATHS_PROVISIONING="$run_dir/provisioning" \
    GF_AUTH_ANONYMOUS_ENABLED=true GF_AUTH_ANONYMOUS_ORG_ROLE=Viewer \
    GF_SECURITY_ADMIN_PASSWORD="$(uuidgen)" GF_ANALYTICS_REPORTING_ENABLED=false \
    GF_ANALYTICS_CHECK_FOR_UPDATES=false GF_ANALYTICS_CHECK_FOR_PLUGIN_UPDATES=false \
    GF_PLUGINS_PREINSTALL_DISABLED=true \
    "$distribution/bin/grafana" server --homepath "$distribution" > "$run_dir/grafana.log" 2>&1 &
local_grafana_pid=$!
for ((attempt=0; attempt<30; attempt++)); do
    if curl -fsS --max-time 2 "$origin/api/dashboards/uid/chart-comparison" > /dev/null 2>&1; then break; fi
    if ! kill -0 "$local_grafana_pid" 2>/dev/null; then break; fi
    sleep 1
done
if ! curl -fsS --max-time 2 "$origin/api/dashboards/uid/chart-comparison" > /dev/null; then
    printf 'Lokales Grafana stellt das Testdashboard nicht bereit. Siehe %s/grafana.log.\n' "$run_dir" >&2
    exit 1
fi

if [[ -n "${COMPARISON_APP:-}" ]]; then
    app="$COMPARISON_APP"
else
    cp -R Defaults.xcconfig Panelion.xcodeproj Kurvenlabor Panelion PanelionWidget "$run_dir/src/"
    app_source="$run_dir/src/Panelion/PanelionApp.swift"
    {
        sed '/^@main$/d' Panelion/PanelionApp.swift
        printf '\n'
        cat "$tool_dir/ComparisonApp.swift"
    } > "$app_source"
    plist="$run_dir/src/Panelion/Info.plist"
    /usr/libexec/PlistBuddy -c 'Add :CFBundleDisplayName string Chartvergleich' "$plist"
    /usr/libexec/PlistBuddy -c 'Add :NSAppTransportSecurity dict' "$plist"
    /usr/libexec/PlistBuddy -c 'Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true' "$plist"

    if ! xcodebuild -project "$run_dir/src/Panelion.xcodeproj" -scheme 'Panelion' \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath "$run_dir/build" \
        "GRAFANA_VIEWER_BUNDLE_IDENTIFIER=$bundle_id" CODE_SIGN_IDENTITY=- -quiet build > "$run_dir/build.log" 2>&1; then
        awk '/error: / { print; if (++count == 6) exit }' "$run_dir/build.log" >&2
        printf 'Test-Build fehlgeschlagen. Siehe %s/build.log.\n' "$run_dir" >&2
        exit 1
    fi
    app="$run_dir/build/Build/Products/Debug-iphonesimulator/Panelion.app"
fi
if [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist") != "$bundle_id" ]]; then
    printf 'COMPARISON_APP muss auf einen gebauten Chartvergleich zeigen.\n' >&2
    exit 1
fi
xcrun simctl bootstatus "$simulator" -b > "$run_dir/simulator.log" 2>&1
xcrun simctl uninstall "$simulator" "$bundle_id" 2>/dev/null || true
xcrun simctl install "$simulator" "$app"
SIMCTL_CHILD_COMPARISON_ORIGIN="$origin" SIMCTL_CHILD_COMPARISON_STACKED="${COMPARISON_STACKED:-0}" SIMCTL_CHILD_COMPARISON_WIDTH="${COMPARISON_WIDTH:-}" \
    xcrun simctl launch "$simulator" "$bundle_id"
container=$(xcrun simctl get_app_container "$simulator" "$bundle_id" data)
for ((attempt=0; attempt<45; attempt++)); do
    if [[ -f "$container/Documents/comparison.json" ]]; then break; fi
    if [[ -f "$container/Documents/comparison-error.txt" ]]; then
        cat "$container/Documents/comparison-error.txt" >&2
        exit 1
    fi
    sleep 1
done

xcrun simctl io "$simulator" screenshot "$run_dir/vergleich.png"
if [[ ! -f "$container/Documents/comparison.json" ]]; then
    printf 'Keine vergleichbaren Maße erhalten. Siehe %s/vergleich.png.\n' "$run_dir" >&2
    exit 1
fi
cp "$container/Documents/comparison.json" "$run_dir/messwerte.json"
cat "$run_dir/messwerte.json"
printf '\nScreenshot: %s/vergleich.png\n' "$run_dir"
