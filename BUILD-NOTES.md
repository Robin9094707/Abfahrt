# Build Notes

## Ziel

```text
GitHub Actions macos-26
→ Xcode 26.5
→ XcodeGen
→ Release / iphoneos / generic iOS device
→ CODE_SIGNING_ALLOWED=NO
→ Payload/Abfahrt.app
→ Abfahrt-unsigned.ipa
```

## Deployment Target

Das Projekt setzt iOS 26.1 voraus. Dadurch können AlarmKit und Liquid Glass ohne funktionsarme Ersatzoberfläche verwendet werden. Die Referenzgeräte des Projekts laufen auf iOS 26/27.

## Targets

- `Abfahrt` – Haupt-App, Bundle-ID `eu.rjuhas.abfahrt`
- `AbfahrtWidgets` – Widget- und Live-Activity-Erweiterung, Bundle-ID `eu.rjuhas.abfahrt.widgets`
- `AbfahrtTests` – Parser-Regressionstests für Simulator-Builds

Die Extension wird durch XcodeGen als eingebettete, nicht signierte Dependency der Haupt-App gebaut. Beim späteren Signieren muss die `.appex` mit signiert werden.

## App Group

`group.eu.rjuhas.abfahrt` teilt angepinnte Linien, Favoriten, die aktuelle Fahrt, Widget-Snapshots und Einstellungen (Schlüssel `v3.*`, keine Migration älterer Daten). Jedes App-Intent-Widget enthält zusätzlich seine eigene Haltestellen- und Linienauswahl. Der spätere Signierer muss für Favoriten-/Cache-Sharing eine passende App-Group-Berechtigung bereitstellen.

## Tests

Der Workflow startet einen verfügbaren iPhone-Simulator und führt `AbfahrtTests` aus, bevor der Release-Gerätebuild beginnt. Abgesichert sind Umkreis- und Suchergebnisse, Steig-Koordinaten, Fahrtrichtung (H/R) aus der Linien-ID, Verspätung, Ausfall, Gleiswechsel, Verkehrsmittel-Erkennung, TripStopTimes-Haltefolgen, Richtungs-Favoriten und die Fahrzeugpositions-Schätzung.

## Build-Fehler

Der Workflow lädt bei jedem fehlgeschlagenen Build `Abfahrt-build-log` hoch. Dieses Artifact enthält die vollständige `xcodebuild`-Ausgabe und sollte für einen gezielten Fix unverändert bereitgestellt werden.

## Kein Push-Backend

Das Projekt benötigt keinen eigenen Server. Deshalb gibt es keine APNs-Remote-Updates für Live Activities. Alle Netzabfragen erfolgen direkt vom Gerät beziehungsweise Widget an den eingestellten VRR-/EFA-Server.
