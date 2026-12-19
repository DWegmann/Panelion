# Chart comparison

This developer tool compares one native Panelion chart with the same panel in a local Grafana OSS web view. It builds a separate simulator app named **Chartvergleich**. The production app does not depend on this server.

## Run

Install Xcode with an iPad simulator, Python 3 and the macOS command-line tools. From the repository root, run

```sh
bash tools/chart-comparison/run.sh
```

The first run downloads Grafana OSS 13.3.2 and verifies the archive checksum. The tool starts a temporary server on the loopback interface and uses the [synthetic temperature dashboard](dashboard.json). It installs a fresh copy of the comparison app on the simulator. The script prints the output directory containing `vergleich.png`, `messwerte.json` and the run logs. It stops the server on exit.

## Options

| Variable | Purpose |
| --- | --- |
| `COMPARISON_SIMULATOR` | Select a simulator by UDID. The script prefers a running iPad by default. |
| `COMPARISON_CACHE_DIR` | Set an absolute directory outside the checkout for downloads, builds and results. |
| `COMPARISON_DASHBOARD` | Use an absolute path to a local test dashboard. |
| `COMPARISON_STACKED=1` | Stack the two views vertically. |
| `COMPARISON_WIDTH` | Set the comparison column width in points. |
| `COMPARISON_APP` | Reuse an existing comparison build from the same source revision. |

Use one panel, a fixed UTC interval, dashboard UID `chart-comparison` and TestData source UID `comparison-data`. Start from the bundled example. The synthetic fixture checks the layout. To validate a rendering change, also compare against real measurements locally, with matching timestamps and values in each view. Keep the source, panel, period and result in private notes. Converting responses to CSV does not exercise the original query or preserve all field metadata.

Keep real dashboards, query responses, screenshots and logs outside the repository. Never include credentials in a dashboard file.
