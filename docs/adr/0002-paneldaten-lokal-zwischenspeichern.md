# Panel-Daten lokal zwischenspeichern

Die App speichert die Dashboard-Konfiguration und einzelne Grafana-Abfrageergebnisse lokal. Panel-Daten sind an Instanz, Benutzer, Dashboard, Zeitraum und Abfragedefinition gebunden. Beim Öffnen erscheint der vorhandene Datenstand mit den damals abgefragten Zeitgrenzen, während Grafana die aktuellen Werte liefert.

Der Cache enthält die ursprünglichen Grafana-Antworten, damit dieselbe Verarbeitung für gespeicherte und neu geladene Messwerte gilt. Erfolgreich aktualisierte Panels ersetzen ihren Datenstand einzeln. Eine fehlgeschlagene oder unvollständige Abfrage lässt den zuletzt vollständig geladenen Datenstand sichtbar.
