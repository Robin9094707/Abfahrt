# Abfahrt 3.1

Native iOS-App für Live-Abfahrten im VRR – tiefschwarzes, ruhiges Design mit Liquid Glass nur dort, wo es hingehört (Tab-Leiste, schwebende Bedienelemente).
**Kein eigener Server:** Das iPhone (und die Widgets) fragen die öffentliche VRR-Schnittstelle direkt ab.

## Was die App kann

- **App öffnen → sofort sehen, was hier fährt.** Standort freigeben, die nächste Haltestelle wird automatisch gewählt, Live-Abfahrten erscheinen direkt.
- **Dein Steig automatisch.** Der VRR liefert für viele Haltestellen die Koordinate jedes Steigs/Gleises. Abfahrt vergleicht sie mit deinem Standort und zeigt „Du stehst an Steig 2“ – die Busse an deinem Steig stehen oben.
- **Steig-Filter** (Alle / Steig 1 / Steig 2 …), Steigwechsel-Warnung, Verspätung, Ausfälle, Störungshinweise.
- **Zum Steig navigieren:** Fußweg-Route auf der Karte, Start in Apple Karten.
- **Linien je Richtung anpinnen:** Eine Linie fährt immer in zwei Richtungen – du pinnst genau eine Richtung an genau einer Haltestelle an. Sie erscheint oben auf der Tafel und im Tab „Meine“.
- **Einchecken mit Bus-Auswahl:** „Welchen Bus nimmst du?“ direkt auf dem Startbildschirm – mit Live-Status, ob der Bus wirklich kommt (Echtzeit, Verspätung, Ausfall).
- **Fahrt per GPS:** Abfahrt erkennt, wann du eingestiegen bist, welcher Halt als Nächstes kommt und ob der Bus schneller oder langsamer als geplant fährt. Verpasst? Die App schlägt den nächsten Bus derselben Linie vor.
- **Ausstiegs-Wecker (AlarmKit), nachgeführt per GPS:** klingelt rechtzeitig vor deinem Halt – auch wenn der Bus früher oder später dran ist.
- **Echte Straßenverläufe:** Linien werden entlang der Straßen gezeichnet (VRR-Liniengeometrie), nicht als Luftlinie zwischen Halten.
- **Intelligente Wecker:**
  - *Vor Abfahrt* – X Min vor einem bestimmten Bus, Verspätungen/Verfrühungen werden laufend übernommen.
  - *Losgehen* – Fußweg zum Steig (Apple Karten) + Puffer (Standard 5 Min) + Vorwarnung (Standard 15 Min). Wird neu berechnet, wenn du dich bewegst oder der Bus sich verspätet.
  - *Haltestelle* – klingelt, sobald du einer Haltestelle näher als z. B. 600 m kommst.
  - *Bus planen* – „Ich will um 14 Uhr diesen Bus nehmen“: Haltestelle und Zeit wählen, Bus antippen, Abfahrt sagt dir, wann du losgehen musst.
- **Suche nach Linien** („923“, „U79“, „SB30“): jede Richtung an der nächsten Haltestelle mit den nächsten Abfahrten; dazu Ziele in der Nähe („Hauptbahnhof“) und Haltestellen mit Entfernung.
- **Meldungen:** Störungen, Baustellen, Aufzugsausfälle und Umleitungen aus der VRR-Verkehrsinfo – passend zur Haltestelle, zur Fahrt und zu deinen Linien.
- **„Meine“:** Fahrt, Wecker, angepinnte Linien, Haltestellen und Meldungen an einem Ort – alles bearbeitbar (sortieren, löschen).
- **Karte** zoomt beim Öffnen auf deinen Standort und zeigt alle Haltestellen im Ausschnitt.
- **Widgets:** „Abfahrten“ (Haltestelle + optional Linie in einer Richtung) und „Meine Linien“; Home-Bildschirm, Sperrbildschirm, StandBy. Live-Aktivität auf Sperrbildschirm und Dynamic Island.
- Teilen, Siri-Kurzbefehle, Deep Links, Haptik, Dynamic Type.

Abfahrt 3 übernimmt bewusst **keine Daten** älterer Versionen (keine Migration); alte Einträge werden beim ersten Start entfernt.

## Datenquelle

```text
https://openservice-test.vrr.de/openservice   (VRR OpenService, RapidJSON)
```

Genutzte Requests – keine API-Schlüssel:

| Request | Wofür |
|---|---|
| `XML_COORD_REQUEST` | Haltestellen im Umkreis |
| `XML_STOPFINDER_REQUEST` | Haltestellensuche |
| `XML_DM_REQUEST` | Abfahrten inkl. Steig-Koordinaten, auch zu einer Wunschzeit |
| `XML_TRIPSTOPTIMES_REQUEST` | Fahrtverlauf mit allen Halten |
| `XML_GEOOBJECT_REQUEST` | Straßenverlauf einer Linie |
| `XML_ADDINFO_REQUEST` | Verkehrsinfo: Störungen, Baustellen, Hinweise |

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

- Der VRR liefert keine Fahrzeug-GPS-Position. Vor dem Einsteigen wird die Position aus Echtzeit-Zeiten geschätzt; nach dem Einchecken nutzt Abfahrt dein eigenes GPS.
- Für S-Bahn und Regionalzüge liefert der VRR keine Liniengeometrie – dort werden die Halte direkt verbunden.
- Standort-Wecker (Haltestelle, Losgehen) und die Fahrt-Verfolgung nutzen den Standort im Hintergrund (blauer Hinweis in der Statusleiste). Für maximale Zuverlässigkeit „Immer“ erlauben.
- Steig-Erkennung braucht ein gutes GPS-Signal; liegen Steige sehr nah beieinander, zeigt die App „Wahrscheinlich Steig X“.
- Ohne Push-Server aktualisiert sich die Live-Aktivität, wenn die App läuft oder iOS eine Hintergrundaktualisierung erlaubt; die Countdowns laufen trotzdem systemseitig weiter.

## Datenschutz

Kein Konto, kein Tracking, keine Analyse. Der Standort wird nur für die Umkreissuche an den VRR und für Fußwege an Apple Karten gesendet; die GPS-Verfolgung einer Fahrt passiert ausschließlich auf dem iPhone. Favoriten und Einstellungen bleiben auf dem Gerät.

Fahrplan- und Echtzeitdaten: Verkehrsverbund Rhein-Ruhr. Angaben ohne Gewähr. Abfahrt ist keine offizielle VRR-App.
