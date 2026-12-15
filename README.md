# Abfahrt 3

Native iOS-App für Live-Abfahrten im VRR – komplett neu gestaltet mit Liquid Glass.
**Kein eigener Server:** Das iPhone (und die Widgets) fragen die öffentliche VRR-Schnittstelle direkt ab.

## Was die App kann

- **App öffnen → sofort sehen, was hier fährt.** Standort freigeben, die nächste Haltestelle wird automatisch gewählt, Live-Abfahrten erscheinen direkt.
- **Dein Steig automatisch.** Der VRR liefert für viele Haltestellen die Koordinate jedes Steigs/Gleises. Abfahrt vergleicht sie mit deinem Standort und zeigt „Du stehst an Steig 2“ – die Busse an deinem Steig stehen oben.
- **Steig-Filter** (Alle / Steig 1 / Steig 2 …), Steigwechsel-Warnung, Verspätung, Ausfälle, Störungshinweise.
- **Zum Steig navigieren:** Fußweg-Route auf der Karte, Start in Apple Karten.
- **Linien je Richtung anpinnen:** Eine Linie fährt immer in zwei Richtungen – du pinnst genau eine Richtung an genau einer Haltestelle an. Sie erscheint oben auf der Tafel und im Tab „Meine“.
- **Einchecken:** Fahrt mit allen Halten auf der Karte, geschätzte Fahrzeugposition, nächster Halt, Fortschritt, Ausstiegs-Wecker (AlarmKit), Live-Aktivität auf Sperrbildschirm und Dynamic Island.
- **Karte** mit allen Haltestellen im sichtbaren Bereich, **Suche** mit Verlauf und Vorschlägen.
- **Widgets:** „Abfahrten“ (Haltestelle + optional Linie in einer Richtung) und „Meine Linien“; Home-Bildschirm, Sperrbildschirm, StandBy.
- Wecker vor Abfahrt, Teilen, Siri-Kurzbefehle, Deep Links, Haptik, Dark Mode, Dynamic Type.

Abfahrt 3 übernimmt bewusst **keine Daten** älterer Versionen (keine Migration); alte Einträge werden beim ersten Start entfernt.

## Datenquelle

```text
https://openservice-test.vrr.de/openservice   (VRR OpenService, RapidJSON)
```

Genutzte Requests: `XML_COORD_REQUEST` (Umkreis), `XML_STOPFINDER_REQUEST` (Suche), `XML_DM_REQUEST` (Abfahrten inkl. Steig-Koordinaten), `XML_TRIPSTOPTIMES_REQUEST` (Fahrtverlauf). Keine API-Schlüssel.

## IPA mit GitHub Actions

1. **Actions** → **Build Abfahrt IPA** → **Run workflow** (Branch wählen).
2. Nach dem Build das Artifact **Abfahrt-unsigned-IPA** herunterladen.

Der Workflow erzeugt das Projekt mit XcodeGen, führt die Parser-Tests im Simulator aus und baut eine unsignierte `Abfahrt-unsigned.ipa`. Bei Fehlern wird das Build-Log hochgeladen.

## Signierung

Die IPA ist unsigniert. Beim Signieren auch die Widget-Erweiterung und die App Group berücksichtigen:

```text
App:       eu.rjuhas.abfahrt
Widgets:   eu.rjuhas.abfahrt.widgets
App Group: group.eu.rjuhas.abfahrt
```

## Lokal bauen (macOS)

```bash
brew install xcodegen
xcodegen generate --spec project.yml
xcodebuild -project Abfahrt.xcodeproj -scheme Abfahrt -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

Voraussetzung: Xcode 26.5, iOS 26.1+.

## Grenzen

- Die Fahrzeugposition wird aus Echtzeit-Abfahrtszeiten zwischen zwei Halten geschätzt (der VRR liefert keine GPS-Position).
- Steig-Erkennung braucht ein gutes GPS-Signal; liegen Steige sehr nah beieinander, zeigt die App „Wahrscheinlich Steig X“.
- Ohne Push-Server aktualisiert sich die Live-Aktivität, wenn die App läuft oder iOS eine Hintergrundaktualisierung erlaubt; die Countdowns laufen trotzdem systemseitig weiter.

## Datenschutz

Kein Konto, kein Tracking, keine Analyse. Der Standort wird nur für die Umkreissuche an den VRR gesendet. Favoriten und Einstellungen bleiben auf dem Gerät.

Fahrplan- und Echtzeitdaten: Verkehrsverbund Rhein-Ruhr. Angaben ohne Gewähr. Abfahrt ist keine offizielle VRR-App.
