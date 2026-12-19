<img src="Panelion/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="88" alt="App-Symbol von Panelion" align="right">

# Panelion

[English](README.md) | **Deutsch**

Ich habe Panelion für meine eigenen Grafana®-Dashboards auf dem iPad entwickelt. Beim Öffnen siehst du die zuletzt geladenen Messwerte, während die App aktuelle Daten abruft. Ein Doppeltipp vergrößert ein Diagramm auf den ganzen Bildschirm. Einzelne Panels kannst du als Widget auf den Home-Bildschirm legen.

Panelion läuft ab **iPadOS 17** und zeichnet die Panels mit **SwiftUI und Core Animation**. Die Oberfläche ist deutsch. Das Xcode-Projekt enthält die App, eine WidgetKit-Erweiterung und das separate Kurvenlabor. Panelion ist ein unabhängiges Projekt ohne Verbindung zu Grafana Labs.

## Funktionen

- Mit **⌘F** nach Titel, Paneltyp, Zeile oder Nummer suchen. Ein Treffer öffnet auch die passende Zeile oder den passenden Tab.
- Dashboards als Favoriten markieren und direkt über die Leiste am unteren Rand wechseln. Die App merkt sich Auswahl, Zeitraum und Scrollposition.
- Zeitreihen, Balkendiagramme, Gauges, Kennzahlen, Tabellen und Zustandsverläufe anzeigen. Ein Tipp auf die Kurve zeigt den Messwert.
- Automatisch nach Dashboard-Vorgabe oder im eigenen Intervall aktualisieren. Bei einem Fehler bleiben die letzten vollständigen Daten sichtbar.
- Das Widget **Panelion-Graph** in vier Größen von Klein bis Extragroß auf dem Home-Bildschirm platzieren.

## Aus dem Quellcode bauen

Du brauchst einen Mac mit Xcode und einen iPad-Simulator oder ein iPad. Das Projekt verwendet keine externen Swift-Pakete.

1. Lade das Repository und öffne das Projekt.

   ```sh
   git clone https://github.com/DWegmann/Panelion.git
   cd Panelion
   open Panelion.xcodeproj
   ```

2. Wähle das Schema **Panelion** und einen iPad-Simulator. Starte die App mit **⌘R**.
3. Für ein eigenes iPad wählst du unter **Signing & Capabilities** dasselbe Apple-Entwicklungsteam für **Panelion** und **PanelionWidget**. Setze `GRAFANA_VIEWER_BUNDLE_IDENTIFIER` in beiden Targets auf dieselbe eindeutige Basis-ID mit deinem Präfix. Aus dieser ID leitet Xcode die Widget-ID und die gemeinsame Schlüsselbundgruppe ab.

**Zum Ausprobieren ohne Server** kannst du das Schema **Kurvenlabor** starten. Es enthält synthetische Messwerte und eine lokale Importfunktion. [Anleitung zum Kurvenlabor](docs/kurvenlabor.md#deutsch)

## Mit Grafana verbinden

1. Tippe auf **HTTPS-Adresse eintragen**. Gib die Basisadresse deiner Instanz ein, etwa `https://grafana.example.org`, und tippe auf **Speichern**. Ein Unterpfad ist möglich. Lass Dashboard-Pfad, URL-Parameter und Anmeldedaten weg.
2. Melde dich mit Benutzername und Passwort an. Das Konto braucht Lesezugriff auf die gewünschten Dashboards und Datenquellen.
3. Beim ersten Start öffnet die App das alphabetisch erste verfügbare Dashboard. Unter **Einstellungen → Dashboards** wechselst du per Tipp auf den Titel oder markierst einen Favoriten mit dem Stern.

## Im Dashboard arbeiten

| Aufgabe | Bedienung |
| --- | --- |
| Panel finden | Lupe oder **⌘F** drücken, Suchbegriff eingeben und Treffer auswählen. |
| Diagramm vergrößern | Doppeltipp auf den Inhalt oder Tipp auf das Pfeilsymbol. **Fertig** oder Escape beendet das Vollbild. |
| Zeitraum ändern | In der oberen Leiste ein Zeitfenster auswählen. **Heute** und **Gestern** folgen der Dashboard-Zeitzone. |
| Bildschirm besser ausnutzen | Unter **Einstellungen → Dashboard-Zoom** zwischen 60 und 100 Prozent wählen. |
| Datenstand prüfen | Unter dem Dashboard-Titel auf die Abrufzeit tippen. Am Panel zeigt **Stand** den letzten erfolgreichen Abruf. |
| Speicherbedarf prüfen | **Einstellungen → Panel-Cache** zeigt Größe, Dateianzahl und Zeitraum der gespeicherten Daten. |

Unter **Automatisch aktualisieren** wählst du die Grafana-Vorgabe, **Aus**, 30 Sekunden oder 1, 2, 5, 10, 15 oder 30 Minuten. Die App speichert die Auswahl je Konto, Instanz und Dashboard. Sie fragt höchstens vier sichtbare Panels gleichzeitig ab. Im Vollbild aktualisiert sie nur das geöffnete Panel.

Ein orangefarbener Pfeil weist auf einen fehlgeschlagenen, unvollständigen oder überfälligen Abruf hin. Tippe darauf, um das Panel erneut zu laden. Die Abrufzeit kann vom Zeitpunkt der letzten Messung abweichen.

## Widget einrichten

1. Markiere den Stern **direkt am Panel**. Unterstützt werden Zeitreihen, Balkendiagramme, Gauge, Bar Gauge und Stat.
2. Füge **Panelion-Graph** auf dem Home-Bildschirm hinzu.
3. Halte das Widget gedrückt und wähle unter **Widget bearbeiten → Graph** das gewünschte Panel.

Beim Laden des Panels erzeugt die App eine Vorschau für die jeweilige Größe. iPadOS plant Aktualisierungen im Hintergrund unabhängig vom Intervall in der App. Unter **Einstellungen → Widget-Aktualisierung** siehst du den letzten Abruf und kannst **Widgets jetzt aktualisieren** wählen. Öffne bei einer abgelaufenen Sitzung die App erneut.

## Kompatibilität und lokale Daten

Panelion liest Dashboard-Definitionen und Abfrageergebnisse über die Grafana-HTTP-API. Die Live-Ansicht unterstützt vor allem InfluxDB und Grafana Expressions. Bei weiteren Datenquellen, Plugins und Transformationen gibt es Einschränkungen. Die Anmeldung setzt ein Konto mit Benutzername und Passwort voraus. Eine reine Browseranmeldung über Single Sign-on ist nicht vorgesehen.

Die App speichert Anmeldedaten im Schlüsselbund des Geräts. Der lokale Cache trennt Dashboard-Definitionen und Panel-Antworten nach Instanz und Konto. iPadOS kann den Cache bei Speicherknappheit freigeben. **Abmelden** entfernt die gespeicherte Anmeldung und den Cache des Kontos.

App und Widget nutzen eine gemeinsame Schlüsselbundgruppe für die Vorschauen. Eine separate Sitzung erlaubt Hintergrundabrufe nach dem ersten Entsperren. Wer den Home-Bildschirm sehen kann, sieht auch die ausgewählten Messwerte.

## Prüfung und Projektstruktur

```sh
bash tools/check.sh
```

Die Swift-Prüfungen brauchen Xcode auf dem Mac. Sie testen die Dashboard-Auswahl, die Panelsuche, Zeiträume, Zeitumstellungen, Aktualisierungsintervalle und parallele Abrufe ohne Server oder Simulator.

- [Panelion](Panelion/) enthält Dashboard-Navigation, Favoriten, Cache und Hintergrundaktualisierung.
- [PanelionWidget](PanelionWidget/) enthält die WidgetKit-Erweiterung und ihre Konfiguration.
- [Kurvenlabor](Kurvenlabor/) enthält den gemeinsamen API-Client, die Zeichenverfahren und die separate Test-App.
- [Native Darstellung](docs/adr/0001-native-dashboard-darstellung.md) und [lokaler Cache](docs/adr/0002-paneldaten-lokal-zwischenspeichern.md) erläutern die Architektur.
- Der optionale [Chartvergleich](tools/chart-comparison/README.md) zeigt ein natives Panel neben der Webansicht einer lokalen Grafana-OSS-Instanz.

## Lizenz und Feedback

Für den eigenen Panelion-Code ist derzeit keine gesonderte Nutzungslizenz vergeben.

Die [Hinweise zu Drittanbietern](THIRD_PARTY_NOTICES.md) dokumentieren die angepasste Farbpalette, externe Werkzeuge und Marken.

Probleme und Vorschläge kannst du über ein [GitHub-Issue](https://github.com/DWegmann/Panelion/issues) melden. Nenne die Versionen von iPadOS, Panelion und Grafana, den Paneltyp und die Schritte zum Nachstellen. Entferne Serveradressen, Zugangsdaten und private Messwerte aus Beispielen.
