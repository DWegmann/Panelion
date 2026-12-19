# Third-party notices

## Grafana visualization colors

The classic palette and dark color mappings in [GrafanaPanels.swift](Kurvenlabor/GrafanaPanels.swift) are adapted from [createVisualizationColors.ts](https://github.com/grafana/grafana/blob/main/packages/grafana-data/src/themes/createVisualizationColors.ts) by Grafana Labs and contributors. Panelion expresses the palette and selected name-to-color mappings as Swift arrays and dictionaries and uses native SwiftUI drawing.

The [Grafana licensing overview](https://github.com/grafana/grafana/blob/main/LICENSING.md) lists `packages/grafana-data` under the [Apache License 2.0](LICENSES/Apache-2.0.txt). Those terms continue to apply to the adapted material.

## Optional comparison server

The [chart comparison tool](tools/chart-comparison/README.md) downloads a separate Grafana OSS distribution when needed. The server runs locally for comparison. The app and this repository do not bundle that distribution. See [Grafana licensing](https://grafana.com/licensing/) for details.

## Trademarks

Grafana is a registered trademark of Grafana Labs. Panelion is an independent project. Grafana Labs does not sponsor or endorse it. Apple, iPad and iPadOS are trademarks of Apple Inc.
