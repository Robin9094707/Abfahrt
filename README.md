# Abfahrt 3.5.0

Native iOS-App für Live-Abfahrten im VRR – tiefschwarzes, ruhiges Design mit Liquid Glass nur dort, wo es hingehört (Tab-Leiste, schwebende Bedienelemente).
**Kein eigener Server:** Das iPhone (und die Widgets) fragen die öffentliche VRR-Schnittstelle direkt ab.

## Neu in 3.5.0 (Build 9)

- Auf der Abfahrtstafel unter „Standort benennen“ eigene Gleise und Steige hinterlegen. In unmittelbarer Nähe haben eindeutige eigene Punkte dieser Station Vorrang. Ein Wisch löscht sie. Der Standort wird nur beim bewussten Speichern als Markierung dauerhaft abgelegt.
- „Filter“ steuert unter „Nur hier“ die geöffnete Tafel, unter „Dauerhaft“ den Standard aller Tafeln. ICE und IC sind getrennt. Auch die Check-in-Vorschläge berücksichtigen den Filter. Explizite Liniensuche, Widgets, laufende Fahrten, Fahrtscan und Routenplanung bleiben unabhängig.
- „Hier“ → „Meine Fahrt erkennen“ → „Fahrt erkennen“. Bis zu 60 Sekunden im Vordergrund. Die App vergleicht GPS-Bewegung, Fahrtrichtung, Fahrplandaten und VRR-Linienverläufe. Bei Stillstand, schlechtem Empfang oder fehlenden Kandidaten ist keine Erkennung möglich. Die Ergebnisse sind Vorschläge. Aus den Suchergebnissen lassen sich Details öffnen und Fahrten übernehmen.
- Auto-Check-in ist standardmäßig aus. Nur während eines bewusst gestarteten Scans mit aktivierter GPS-Verfolgung, stabiler Bewegung und klar führendem Treffer mit Echtzeitdaten und Liniengeometrie. Der Scan vergleicht eine begrenzte Vorauswahl. Ein parallel fahrendes Fahrzeug kann ähnlich aussehen. Es wird kein Ticket gekauft.
- Der lokale Streckenindex enthält 36.411 gerichtete Verbindungen zwischen Halten. Er dient zur Vorauswahl der VRR-Anfragen, auch zwischen Stationen. Die Abdeckung orientiert sich am Verbundfahrplan. Fernverkehr und Umleitungen können fehlen. Datenquelle wie beim Linienverzeichnis, Verkehrsverbund Rhein-Ruhr AöR, CC BY. Erzeugung mit `python3 Tools/build_corridors.py google_transit.zip`.

## Neu in 3.4.0 (Build 8)

- Die Tafel vergleicht bis zu sechs frische Standortmessungen mit VRR-Haltepunkten und kartierten Bahnsteigkanten. Bei Mehrdeutigkeit werden zwei mögliche Gleise angezeigt oder die Zuordnung entfällt. GPS erkennt keine Bahnhofsebene zuverlässig.
- „Gleisabschnitte und eigene Schilder“ zeigt die lokale Abdeckung. Direkt am Schild kann man einen eigenen Punkt speichern oder per Wischgeste löschen. Die App speichert diese Punkte lokal und löscht sie beim Zurücksetzen. Die Angabe „Nahe Abschnitt“ gilt nur in der Nähe eines passenden Schilds. Abschnittsgrenzen und die Halteposition einzelner Wagen sind nicht bekannt.
- Nach dem Einchecken sucht „Fahrzeugnamen suchen“ auf Wunsch 20 Sekunden im Vordergrund. Der experimentelle Filter akzeptiert nur wiederholt gut empfangene BLE-Namen nach dem Muster Betreiber, Fahrzeugtyp und Nummer. Diese Heuristik ist kein bestätigtes VRR-Funkformat. Kein Zugriff auf eezy, keine Verbindung, keine dauerhafte Speicherung und keine automatische Änderung der Fahrt.

### Daten der Bahnsteige

[© OpenStreetMap-Mitwirkende](https://www.openstreetmap.org/copyright), [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/), [NRW-Auszug von Geofabrik](https://download.geofabrik.de/europe/germany/nordrhein-westfalen.html), abgerufen am 19.12.2026. Zuordnung zum VRR-Halteverzeichnis anhand der GTFS-Daten der Verkehrsverbund Rhein-Ruhr AöR (CC BY, Quelle unten). Die abgeleitete Datenbank [Platforms.json](App/Resources/Platforms.json) steht unter ODbL 1.0. Erzeugung mit Python, osmium und `python3 Tools/build_platforms.py nrw.osm.pbf google_transit.zip`. Die räumliche Zuordnung ist eine Näherung. Im aktuellen Auszug liegen für 85 Halte insgesamt 293 Kanten und 145 Schilder vor, davon in Duisburg Hbf zwölf Kanten und zwei Schilder.

## Neu in 3.3.0 (Build 7)

- In der Suche zwischen „In der Nähe“ und „Ganzer VRR“ wechseln. Linie oder Zugnummer eingeben, Halt auswählen und bei Bedarf „Später abfahren“ aktivieren. Die App lädt die Abfahrtstafel für diesen Halt und aktualisiert die aktuelle Ansicht frühestens nach 30 Sekunden. Fernzüge werden an ausgewählten Bahnhöfen gesucht. Eine leere Tafel bedeutet keinen Ausfall.
- Das Fragezeichen in der Suche und die Einstellungen öffnen die Symbollegende. In den Fahrtdetails erscheinen Zugnummer und Betriebshinweise, sofern übermittelt.
- „Fahrt folgen“ bewegt die Karte mit der geschätzten Position. Die Beschriftung unterscheidet VRR-Prognosen und Fahrplan. Beim Check-in stammt GPS vom eigenen iPhone. Es ist kein Fahrzeug-GPS-Feed angebunden.
- Die Empfehlung berücksichtigt das Routenziel, Ausfälle, Umstiege und Fußwege. Bei einem Umstieg mit weniger als zwei Minuten Reserve erhält die Verbindung vier Minuten Aufschlag für die Bewertung. Alle angezeigten Uhrzeiten bleiben unverändert.
- Bei Ausfall oder Anschlussverlust während der Fahrt vergleicht Abfahrt den vorgesehenen Ausstieg mit bis zu drei kommenden Halten. Die Suche plant zwei Minuten zum Wechseln ein. Ausstieg, Weiterfahrt und Ankunft erscheinen als Vorschlag. Erst ein Antippen ändert die Route.
- Feste Breiten für beide Seiten der kompakten Dynamic Island bei Check-in, Navigation und Wecker. Die Kennungen der App und die Speicherorte bleiben unverändert. Neue Felder in gespeicherten Abfahrten sind optional.

### Linienverzeichnis aktualisieren

Quelle ist der [GTFS-Datensatz der Verkehrsverbund Rhein-Ruhr AöR](https://www.opendata-oepnv.de/dataset/496eea5d-d6ef-4dc2-aeb0-d15c4fbf3178/resource/313f89c6-31aa-4cd1-a79a-2f76da151b83/download/google_transit.zip), Soll-Fahrplandaten NRW vom 03.12.2026, Creative Commons Attribution. Der abgeleitete Index enthält Linien, Zugnummern und Halte in NRW aus dem Verbundfeed. Varianten und grenzüberschreitende Linien können zusätzliche Halte enthalten. Er enthält keine aktuellen Betriebszeiten. Nach einem Fahrplanwechsel mit dem neuen Feed `python3 Tools/build_index.py google_transit.zip` ausführen und den Quellenstand aktualisieren.

## Neu in 3.2.1: Navigation überarbeitet

- **Kein falsches „Eingestiegen“ mehr:** Mit Standort wird ein Einstieg nur erkannt, wenn GPS die Fahrt auf der Strecke zeigt. Nach der Abfahrt ohne erkannte Fahrt: „Abfahrt vorbei – eingestiegen?“ mit *Eingestiegen* / *Alternativen*. Liegt man im Fahrzeug deutlich neben der Strecke, fragt die App nach („Nicht drin“).
- **GPS auch im Stillstand:** Während der Navigation kommt jede Sekunde ein Standort; stehst du still, gilt der letzte Punkt weiter.
- **Fußwege über Apple Karten:** genaue Straßennamen und Abbiegehinweise, neue Route bei Abweichung; der VRR-Weg ist nur Rückfall (ohne Pseudo-Einträge wie „Einstieg Bus …“).
- **„Losgehen in 4 Min“**, solange noch Zeit ist, dann Anweisungen mit „Dann: …“-Vorschau.
- **Neue Bedienung:** Übersicht/Folgen und Ansagen als Knöpfe rechts, Minimieren/Alternativen/Ende unten; Kompass unter der Statusleiste entfernt. Im Fahrzeug „Noch 3 Halte“, „Nächster Halt“, „Jetzt aussteigen“ mit Ausstieg „in 4 Min“.
- Wecker bei Störungen nur für Ausfälle und geplatzte Anschlüsse.

## Neu in 3.2: Navigation für Bus, Bahn, Zug und zu Fuß

- **Route-Tab:** Adresse, Haltestelle oder Ort (Apple Karten + VRR) als Ziel, Start „Mein Standort“, Abfahrt/Ankunft zu einer Wunschzeit, frühere/spätere Verbindungen.
- **Favoriten-Orte** (Zuhause, Arbeit …) mit Symbol – antippen plant, lange drücken → *Direkt navigieren*.
- **Verkehrsmittel an/aus:** ICE und IC/EC getrennt, RE/RB, S-Bahn, U-Bahn/Stadtbahn, Straßenbahn, Bus, Schnellbus, On-Demand, Fähre. Dazu schnellste / wenig Umstiege / wenig Fußweg, max. Umstiege, Gehtempo, max. Fußweg.
- **Verbindungskarten** mit proportionaler Abschnitts-Leiste, Echtzeit, Gleis/Steig, Gleiswechsel, knappen oder geplatzten Umstiegen.
- **Zeitstrahl** mit allen Halten, Umstiegszeiten, Fußweg-Anweisungen und Meldungen.
- **Live-Navigation (Vollbild):** große Anweisung oben wie in Apple Karten („In 80 m links abbiegen auf …“), Karte folgt dir mit Blickrichtung, im Fahrzeug „Aussteigen: X – noch 3 Halte“, nächster Halt, Restdistanz, GPS-Abweichung zum Fahrplan, Ankunftszeit unten mit Fortschritt.
- **Fußweg neu berechnet**, wenn du vom Weg abkommst (Apple Karten).
- **Alles live, auch unterwegs:** Alle ~45 s werden Abfahrt, Gleis, Ausfall und Ankunft der kommenden Abschnitte neu geholt. Ohne Echtzeit gilt der Fahrplan; ferne Abschnitte langer Reisen werden geprüft, sobald sie näher rücken. Ändert sich die Ankunft um ≥ 5 Min, gibt es eine Korrektur.
- **Ausfall oder Anschluss weg → AlarmKit-Wecker** + Mitteilung + Ansage, und die schnellsten Alternativen (Bus, Bahn, Zug, Fußweg) ab deinem Standort bzw. ab dem nächsten Ausstieg werden sofort gesucht. Eine Alternative antippen übernimmt sie.
- **Ausstiegs-Hinweis** (optional als AlarmKit-Wecker), auch nach GPS nachgeführt.
- **Sprachansagen:** Fußweg-Anweisungen optional; mit AirPods/Kopfhörern werden Ausstieg, Umstieg und Störungen angesagt (Musik wird kurz leiser).
- **Live-Aktivität & Dynamic Island** für die Navigation: nächste Anweisung mit Entfernung, Countdown zur Abfahrt/zum Ausstieg, Ankunftszeit, Störungen.
- **Steig-Erkennung strenger:** Ein Steig wird nur angezeigt, wenn du wirklich daran stehst (≤ 35 m, gutes GPS); „wahrscheinlich“ nur sehr nah dran – sonst gar nichts.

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
| `XML_TRIP_REQUEST2` | Verbindungen A → B mit Echtzeit, Fußwegen und Verkehrsmittel-Filter |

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
