# Abfahrt

Eine vollständige native iOS-App für hochwertige Live-Abfahrten im VRR-Gebiet. Abfahrt kombiniert die kostenlose VRR-OpenService-Schnittstelle mit SwiftUI, MapKit, CoreLocation, WidgetKit, ActivityKit und AlarmKit.

## Highlights

- Haltestellen in der Nähe mit frei wählbarem Radius
- Karten- und Listenansicht
- Live-Abfahrtsmonitor mit Soll-/Ist-Zeit, Verspätung, Ausfall und Gleis/Steig
- Haltestellen- und Liniensuche
- Fahrtverlauf mit Haltestellenfolge und Karte, sofern der VRR ihn liefert
- Favoriten und eine angeheftete Widget-Haltestelle
- Home-Screen-, Lock-Screen- und StandBy-Widgets
- Live Activity und Dynamic Island für eine begleitete Abfahrt
- AlarmKit-Systemalarm plus lokale Mitteilung als Fallback
- Siri-/Kurzbefehle, Deep Links und Hintergrundaktualisierung
- Liquid Glass, Dark Mode, Dynamic Type, VoiceOver und Haptics
- Diagnoseprotokoll ohne Tokens oder private Schlüssel

## Datenquelle

Standardmäßig verwendet die App den offiziellen, kostenlosen VRR-Testzugang:

```text
https://openservice-test.vrr.de/openservice
```

Der VRR beschreibt diesen Zugang als Entwicklungs-, Forschungs- und Hobbyzugang mit Echtzeitdaten. Er kann zeitweise auch interne Testdaten enthalten. Für eine öffentlich veröffentlichte beziehungsweise produktiv betriebene App sollte beim VRR ein Produktivzugang angefragt und die URL anschließend in **Mehr › Datenquelle** eingetragen werden.

Es sind keine geheimen API-Keys im Projekt enthalten.

## Unsigned IPA mit GitHub Actions

1. Repository in GitHub öffnen.
2. **Actions** auswählen.
3. Workflow **Build Abfahrt IPA** öffnen.
4. **Run workflow** starten.
5. Nach erfolgreichem Build das Artifact **Abfahrt-unsigned-IPA** herunterladen.

Der Workflow erstellt mit XcodeGen ein Xcode-Projekt, baut für ein generisches iOS-Gerät ohne Code Signing und verpackt `Payload/Abfahrt.app` als `Abfahrt-unsigned.ipa`. Bei einem Fehler wird `Abfahrt-build-log` hochgeladen. Zusätzlich wird immer das vollständige Projekt als `Abfahrt-Source-Code` bereitgestellt.

## Signierung

Die IPA ist absichtlich unsigniert. Beim späteren Signieren müssen auch die Widget-Erweiterung und die App-Group-Entitlements berücksichtigt werden. Verwendete Bundle-IDs:

```text
App:       eu.rjuhas.abfahrt
Widgets:   eu.rjuhas.abfahrt.widgets
App Group: group.eu.rjuhas.abfahrt
```

Wenn ein externer Signierdienst keine App Groups unterstützt, kann die App selbst weiterhin funktionieren; das Widget kann dann jedoch keine Favoriten mit der App teilen.

## Lokaler Build auf macOS

Voraussetzungen: Xcode 26.5 und XcodeGen.

```bash
brew install xcodegen
xcodegen generate --spec project.yml
xcodebuild -project Abfahrt.xcodeproj -scheme Abfahrt -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## Technische Grenzen

- Widgets werden von iOS nach eigenem Zeitplan aktualisiert; die App kann kein sekündliches Widget-Refresh erzwingen.
- Ohne eigenen Push-Server aktualisiert sich eine Live Activity bei App-Laufzeit und Background-Refresh. Ihr Countdown läuft trotzdem systemseitig weiter.
- AlarmKit ist für die zuverlässige prominente Erinnerung vorgesehen. Lokale Mitteilungen dienen zusätzlich als Fallback.
- Der VRR entscheidet, ob für eine einzelne Abfahrt die komplette Haltestellenfolge verfügbar ist.

## Datenschutz

Kein Konto, keine Werbung, keine Analyse-SDKs und kein Tracking. Favoriten, Einstellungen und Erinnerungen werden lokal beziehungsweise in der App Group gespeichert. Standortdaten werden nur für die direkte VRR-Umkreissuche verwendet.

Fahrplan- und Echtzeitdaten: Verkehrsverbund Rhein-Ruhr. Angaben ohne Gewähr. Abfahrt ist keine offizielle VRR-App.

