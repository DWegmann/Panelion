# Kurvenlabor

**English** | [Deutsch](#deutsch)

Kurvenlabor is a separate app in [Panelion.xcodeproj](../Panelion.xcodeproj). It shares the dashboard parser, client and chart renderer with Panelion. Run the **Kurvenlabor** scheme on an iPad simulator or **My Mac**. The project targets iPadOS 17 and macOS 14 or later. The controls are in German.

## Try a sample

Choose **Raumklima** or **Solarleistung** to compare the same measurements in two views. Switch rendering methods under **Zeichenverfahren**, then tap a time on either chart. Both views follow the same selection. **Monatskosten** and **Dienstestatus** offer other ways to compare the same dataset.

Under **Grafana → Import**, choose **Beispiel mit Messwerten** to explore an example dashboard without connecting to a server.

## Import your own dashboard

1. Download a JSON export from Grafana. Choose **Grafana → Import → JSON importieren** in Kurvenlabor. The importer accepts Classic, V1 and V2 dashboards and individual classic panel definitions.
2. If the file contains only configuration, export the panel data from **Inspect → JSON → Panel data JSON**. Use **⋯ → Panel-Daten-JSON laden** on the matching panel. The data must contain frames with values.
3. Choose **Vergleichen** on a time series to compare two chart styles. To open the server version with **Original**, first enter the HTTPS base URL in settings.

Imported dashboards and data stay in the local library. **Grafana → Live** uses your account to query a server. Keep private exports and screenshots outside the repository.

## Deutsch

Kurvenlabor ist eine eigene App in [Panelion.xcodeproj](../Panelion.xcodeproj). Sie nutzt denselben Grafana-Client, Import und Diagrammcode wie Panelion. Starte das Schema **Kurvenlabor** auf einem iPad-Simulator oder unter **My Mac**. Die Mindestversionen sind iPadOS 17 und macOS 14.

### Ohne Server ausprobieren

Bei **Raumklima** und **Solarleistung** kannst du dieselben Werte mit Swift Charts, SwiftUI Canvas, Core Animation, HTML Canvas oder SVG vergleichen. Wähle in **Ansicht A** und **Ansicht B** ein Zeichenverfahren und tippe in eine Kurve. Beide Ansichten zeigen den Wert für denselben Zeitpunkt. **Monatskosten** und **Dienstestatus** enthalten weitere synthetische Datensätze.

Unter **Merken** speicherst du deine bevorzugte Darstellung. Mit **Notiz hinzufügen** hältst du Beobachtungen fest. **Gesamtes Feedback kopieren** übernimmt die Auswahl und die Notizen in die Zwischenablage.

Unter **Grafana → Import → Beispiel mit Messwerten** findest du ein lokales Beispieldashboard.

### Eigene Daten laden

1. Exportiere ein Dashboard in Grafana als JSON. Wähle im Kurvenlabor **Grafana → Import → JSON importieren**. Unterstützt werden Classic-, V1- und V2-Dashboards sowie einzelne klassische Panel-Definitionen.
2. Fehlen Messwerte, exportiere sie in Grafana unter **Inspect → JSON → Panel data JSON**. Lade sie im passenden Panel über **⋯ → Panel-Daten-JSON laden**. Die Datei muss Datenframes mit Werten enthalten.
3. Über **Vergleichen** öffnest du zwei Darstellungen einer Zeitreihe mit gemeinsamen Achsen und gemeinsamem Cursor. Für **Original** trägst du zuerst unter dem Zahnrad die HTTPS-Adresse deiner Instanz ein.

Importierte Dashboards und Messwerte bleiben in der lokalen Bibliothek. **Grafana → Live** nutzt dein Konto für Abfragen beim Server. Bewahre private Exporte und Screenshots außerhalb des Repositorys auf.
