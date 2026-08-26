# Funktionsumfang

## Live-Abfahrten

- VRR EFA RapidJSON mit automatischem Fallback
- Echtzeit- und Soll-Abfahrten
- verspätungsbereinigter Live-Countdown, Frühabfahrten und Ausfälle
- prominente Gleis-/Steiganzeige samt Wechselwarnung in Liste, Widget und Detailansicht
- Betreiber, Verkehrsmitteltyp und Störungsmeldungen
- automatische Aktualisierung von 15 bis 120 Sekunden
- resilienter Parser für RapidJSON und klassische EFA-Felder

## Nähe & Karte

- CoreLocation mit When-in-Use-Berechtigung
- Radius von 250 m bis 3 km
- sortierte Haltestellen inklusive Fußdistanz
- Live-Vorschau der ersten Abfahrten je naher Haltestelle
- MapKit-Karte mit Nutzerposition und Haltestellenmarkern
- automatische Korrektur der EFA-Koordinatenreihenfolge sowie Migration alter Favoriten/Widget-Caches

## Suche & Favoriten

- Haltestellensuche über den EFA StopFinder
- Linien- und Zugsuche über ServingLines
- Linienverlauf über LineStop
- Favoriten, letzte Haltestellen und Widget-Vorschlag
- parallele Live-Aktualisierung aller Favoriten

## Systemintegration

- WidgetKit: klein, mittel, groß und Lock-Screen rechteckig
- App-Intent-Konfiguration direkt in iOS: Haltestellensuche und optionaler Linienfilter je Widget
- ActivityKit: Lock Screen, StandBy und alle Dynamic-Island-Zustände
- AlarmKit: Systemalarm mit Pause, Fortsetzen und Beenden
- lokale zeitkritische Mitteilung als Fallback
- Siri-/Kurzbefehle
- Deep Links `abfahrt://stop/<id>`
- BGAppRefresh für Widget und Live Activity
- ShareLink für einzelne Abfahrten und Diagnose-Log

## Qualität

- iOS 26.1+, SwiftUI und Liquid Glass
- Light/Dark Mode, Dynamic Type und VoiceOver
- Loading-, Offline-, Permission-, Error- und Empty-States
- haptisches Feedback
- atomare Codable-Persistenz in der App Group
- keine Drittanbieter-Abhängigkeiten zur Laufzeit
- keine API-Schlüssel oder Signierdaten im Repository
- Regressionstests für Rahm-Koordinaten, Plattformfelder, Delay-Fallback und Fahrtfolge
