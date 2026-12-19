<img src="Panelion/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="88" alt="Panelion app icon" align="right">

# Panelion

**English** | [Deutsch](README.de.md)

I built Panelion to keep an eye on my Grafana® dashboards on an iPad. Open a dashboard, double-tap a chart to inspect it in full screen, or pin a panel to the Home Screen. When you return to the app, Panelion shows the last available readings while it fetches fresh data.

Panelion is a native **SwiftUI and Core Animation** app for **iPadOS 17 and later**. The interface is in German. This repository includes the Xcode project, a WidgetKit extension and a separate chart lab. Panelion is an independent project with no affiliation to Grafana Labs.

## Features

- Search by panel title, type, row or number with **⌘F**. Jump straight to a result inside a collapsed row or tab.
- Star dashboards for quick access. Panelion remembers the selected dashboard, time range and scroll position.
- Inspect time series, bar charts, gauges, stats, tables and state timelines. Tap a chart to read a value or double-tap to expand it.
- Follow the dashboard refresh interval, choose your own or turn automatic refresh off. Check the timestamp to see when data last loaded.
- Add a **Panelion-Graph** widget in four sizes, from small to extra large.

## Build from source

You need a Mac with Xcode and an iPad simulator or a physical iPad. There are no third-party Swift packages to install.

1. Clone the repository and open the project.

   ```sh
   git clone https://github.com/DWegmann/Panelion.git
   cd Panelion
   open Panelion.xcodeproj
   ```

2. Select the **Panelion** scheme and an iPad simulator. Press **⌘R**.
3. For a physical iPad, select your Apple development team for **Panelion** and **PanelionWidget** under **Signing & Capabilities**. Set `GRAFANA_VIEWER_BUNDLE_IDENTIFIER` to the same unique base ID in both targets, for example `com.example.Panelion` with your own prefix. Xcode derives the widget ID and shared Keychain group from it.

**No server yet?** Run the **Kurvenlabor** scheme for sample charts with synthetic data. The separate lab also supports local dashboard imports. [Chart lab guide](docs/kurvenlabor.md)

## Connect to a dashboard

1. Tap **HTTPS-Adresse eintragen**. Enter the HTTPS base URL of your Grafana instance, such as `https://grafana.example.org`, and tap **Speichern**. A subpath is fine. Leave out dashboard paths, query parameters and credentials.
2. Sign in with your Grafana username and password. Use an account with read access to the dashboards and data sources you need.
3. Panelion opens the first dashboard by title on a fresh install. Use **Einstellungen → Dashboards** to switch dashboards or mark favorites.
4. Choose a time range. Under **Automatisch aktualisieren**, select the dashboard setting, a fixed interval or **Aus**. Double-tap a panel for full screen. Tap **Fertig** or press Escape to return.

### Home Screen widget

Star a time series, bar chart, gauge, bar gauge or stat **on the panel itself**. Add **Panelion-Graph** on the Home Screen. Touch and hold the widget, choose **Widget bearbeiten → Graph** and select the panel.

The timestamp next to **Stand** shows the last successful fetch. iPadOS schedules background updates independently of the refresh interval in the app. For an immediate update, use **Einstellungen → Widget-Aktualisierung → Widgets jetzt aktualisieren**.

## Compatibility and local data

- Panelion uses the Grafana HTTP API and draws panels natively. Live queries focus on InfluxDB and Grafana expressions. Some transformations, data sources and plugin panels are unsupported. Browser-only single sign-on is outside the current login flow.
- The app stores saved credentials in the device Keychain. Dashboard definitions and panel responses are cached locally by server and account. A cached chart can contain older readings. iPadOS may reclaim cached files.
- Widgets use a shared Keychain group for previews and a separate session for background refresh. Anyone who can see your Home Screen may see the selected values. Use **Abmelden** to sign out and clear the account cache.

## Validation

Run the Swift checks on a Mac with Xcode. No server, account or simulator is required.

```sh
bash tools/check.sh
```

The checks cover the first dashboard selection, panel search, time ranges, daylight saving transitions, refresh settings and request concurrency. The optional [chart comparison tool](tools/chart-comparison/README.md) compares a native panel with a local Grafana OSS instance.

## Project structure

| Path | Contents |
| --- | --- |
| [Panelion/](Panelion/) | Dashboard navigation, favorites, panel cache and background refresh |
| [PanelionWidget/](PanelionWidget/) | WidgetKit extension, configuration and shared snapshots |
| [Kurvenlabor/](Kurvenlabor/) | Shared Grafana client, panel rendering and the separate chart lab |
| [docs/adr/](docs/adr/) | Design decisions on native rendering and local storage, in German |
| [tools/](tools/) | Swift checks and simulator comparison |

## License and feedback

The original Panelion code is published without a separate reuse license.

See [third-party notices](THIRD_PARTY_NOTICES.md) for the adapted color palette, external tools and trademarks.

Report problems or suggestions through a [GitHub issue](https://github.com/DWegmann/Panelion/issues). Include your iPadOS, Panelion and Grafana versions, panel type and steps to reproduce. Remove server addresses, credentials and private measurements from examples.
