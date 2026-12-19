#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
cache="${PANELION_BUILD_DIR:-$HOME/.codex/project-assets/Panelion/.build}"
if [[ -z "${PANELION_BUILD_DIR:-}" && -d /Volumes/NVME_1TB/Codex-Project-Assets ]]; then
    cache="/Volumes/NVME_1TB/Codex-Project-Assets/GrafanaiPad/.build"
fi
mkdir -p "$cache/checks"
xcrun swiftc -module-cache-path "$cache/checks/ModuleCache" \
    Kurvenlabor/GrafanaImport.swift Kurvenlabor/GrafanaOrigin.swift Kurvenlabor/GrafanaLiveAPI.swift \
    Panelion/GrafanaViewerDashboardModel.swift tools/ViewerChecks.swift \
    -o "$cache/checks/ViewerChecks"
"$cache/checks/ViewerChecks"
