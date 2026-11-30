# LightCraft Pic Watcher

Eine kleine macOS-App für die Menüleiste. Sie beobachtet den Download-Ordner (oder einen anderen Ordner deiner Wahl) samt Unterordnern, kopiert jedes neue Bild in einen Ordner deiner Wahl und übergibt es an die Mediathek von [LightCraft](https://github.com/storytold/lightcraft). Dort entscheidest du, ob du das Bild behältst und in welches Album oder welchen Ordner es kommt.

**Stand: Version 0.2, früher Stand.** Version 0.1 lief im ersten Test mit dem echten Download-Ordner. Neu in 0.2: frei wählbarer überwachter Ordner, Unterordner und automatische Updates. Mit Testordnern geprüft sind Kopie, Prüfsumme, Duplikate, Filter, Unterordner, Symbol-Animation, Menü, Einstellungen und Ersteinrichtung; der Update-Weg mit einer lokalen Testversion (Update gefunden, geprüft und installiert; ein Update mit falscher Signatur abgelehnt). Das [klickbare Mockup](2026-11-24_LightCraft-Pic-Watcher_App-Mockup.html) zeigt das ursprüngliche Konzept mit Beispieldaten.

## Download

Fertige Versionen liegen unter [Releases](https://github.com/KSKHugo/lightcraft-pic-watcher/releases) als Disk-Image. Die App ist mit einer Developer ID signiert und von Apple notarisiert. Sie läuft ab macOS 14 auf Apple Silicon und Intel. Zum Installieren die App aus dem Image in den Ordner „Programme“ ziehen und einmal öffnen; danach sitzt sie in der Menüleiste. Für „Beim Anmelden starten“ und für Updates sollte sie in „Programme“ liegen.

Ab Version 0.2 aktualisiert sich die App selbst (siehe [Updates](#updates)). Version 0.1 kennt das noch nicht; von dort einmal von Hand auf 0.2 wechseln.

## Ablauf

1. Ein Bild landet im überwachten Ordner, Standard ist „Downloads“. Auch Unterordner zählen, etwa ein entpacktes Archiv; das lässt sich abschalten.
2. Der Pic Watcher wartet, bis der Download fertig ist, und prüft am Inhalt, ob es wirklich ein Bild ist.
3. Er kopiert es in den Zielordner (Standard: `~/Pictures/Aus Downloads`) und vergleicht die Kopie per SHA-256 mit dem Original. Während er kopiert, drehen sich zwei Pfeile am Symbol in der Menüleiste, danach erscheint kurz ein Haken.
4. LightCraft übernimmt das Bild über seinen eigenen automatischen Import, auf Wunsch gleich in ein Album wie „Aus Downloads“.
5. In LightCraft markierst du es als behalten (`P`) oder abgelehnt (`X`) und fügst es einem Album oder Ordner hinzu.

## Wie das Bild in LightCraft kommt

LightCraft hat einen eingebauten automatischen Import (Einstellungen → Import → Automatischer Import). Er überwacht einen Ordner, nimmt neue Fotos auf, sobald sie vollständig sind, und kann sie direkt einem Album zuordnen. Der Pic Watcher nutzt genau diesen Weg: Sein Zielordner ist der überwachte Ordner von LightCraft.

Die App liest dafür die Einstellungen von LightCraft (`~/Library/Application Support/LightCraft/ui.json` und `prefs.json` der Bibliothek) und zeigt an, ob der automatische Import auf den Zielordner zeigt. Sie schreibt dort nichts.

- In LightCraft „In die Bibliothek kopieren“ ausschalten, sonst liegt jedes Bild zweimal auf der Platte. Die App weist darauf hin.
- LightCraft übernimmt nur, solange es geöffnet ist. Was vorher ankommt, nimmt es beim nächsten Start.
- LightCraft kennt nur einen überwachten Ordner. Wer ihn schon für Tethering oder einen Scanner nutzt, muss sich entscheiden.
- LightCraft liest beim automatischen Import nur die oberste Ebene des Ordners. Deshalb kopiert der Pic Watcher ohne Unterordner. Die im ersten Mockup vorgesehenen Monatsordner gibt es aus diesem Grund nicht.
- Den Steuerkanal von LightCraft (`--control`) nutzt die App nicht: Er ist ohne Anmeldung erreichbar und deshalb standardmäßig aus.

Warum nicht gleich den Download-Ordner in LightCraft überwachen? Dann würde LightCraft beim Einschalten alle Bilder übernehmen, die dort schon liegen, auch Logos und Symbole. Der Pic Watcher nimmt nur neue Downloads, filtert nach Typ, Größe und Herkunft, erkennt Duplikate und zeigt den Fortschritt in der Menüleiste.

## Grundsätze

- **Nur eine Verbindung ins Internet: die Suche nach Updates.** Sonst sendet die App nichts, auch keine Statistik. Die Update-Suche lässt sich abschalten.
- **Überwachten Ordner nur lesen.** Das Original bleibt liegen. Auf Wunsch kommt es nach geprüfter Kopie in den Papierkorb, nie endgültig gelöscht.
- **Nichts überschreiben.** Gibt es den Namen im Zielordner schon, bekommt die Kopie „-1“, „-2“ usw. Die Kopie entsteht unter einem versteckten Namen und wird erst nach der Prüfung umbenannt, LightCraft sieht also nie eine halbe Datei.
- **Heruntergeladene Dateien gelten als nicht vertrauenswürdig.** Die App prüft den Dateityp an den ersten Bytes, folgt keinen symbolischen Links und behält die macOS-Download-Kennzeichnung (Quarantäne) an der Kopie. Vorschaubilder erzeugt Quick Look in einem eigenen, abgeschotteten Prozess.
- **Falsche Endungen werden korrigiert.** Eine WebP-Datei, die eine Website als `.jpg` ausliefert, wird als `.webp` kopiert. Eine umbenannte Nicht-Bild-Datei wird gar nicht kopiert.
- **Unfertige Downloads abwarten.** Dateien mit `.download`, `.crdownload` oder `.part` und Dateien, die noch wachsen, bleiben liegen, bis sie 2 Sekunden unverändert sind.
- **Überwachter Ordner und Zielordner bleiben getrennt.** Der eine darf nicht im anderen liegen, sonst würde die App ihre eigenen Kopien wieder finden.
- **Nachholen.** Bilder, die ankommen, während die App nicht läuft, holt sie beim nächsten Start nach, bis zu 7 Tage zurück.

## Aufbau

- `Sources/WatcherCore`: alles ohne Oberfläche. Erkennung am Inhalt, Filter, geprüfte Kopie, Duplikate, Beobachtung des Ordners mit FSEvents (nur geänderte Ordner werden neu gelesen), Lesen der LightCraft-Einstellungen.
- `Sources/LightCraftPicWatcher`: die App. Symbol in der Menüleiste (AppKit), Menü, Einstellungen und Ersteinrichtung (SwiftUI), Updates mit [Sparkle](https://sparkle-project.org). Kein Dock-Symbol.
- `Tests/WatcherCoreTests`: Tests für den Kern, auch mit echten Dateien in einem Temp-Ordner.

## Bauen

Voraussetzung sind macOS 14 oder neuer und Xcode.

```bash
swift test
```

```bash
Scripts/build_app.sh
```

Die fertige App liegt danach in `dist/`. Sie ist nur ad hoc signiert und für den eigenen Mac gedacht. Beim ersten Start fragt macOS, ob die App auf den Download-Ordner zugreifen darf. Ohne Developer ID fehlt der lokalen App die gehärtete Laufzeit, weil macOS sonst das ad hoc signierte Sparkle-Framework nicht lädt; Updates gibt es nur in den Versionen von GitHub.

Das Disk-Image zum Download baut `Scripts/build_release.sh`: Universal-App, Developer-ID-Signatur (von innen nach außen, `Scripts/sign_app.sh`), Notarisierung und Stapling, wie beim LightCraft Cloud Importer. Danach signiert es das Image für Sparkle und trägt es in `appcast.xml` ein. Das Icon zeichnet `Scripts/make_icon.swift`.

Für einen Testlauf lassen sich die Einstellungen beim Start überschreiben, ohne die eigenen anzufassen, am besten mit einer Kopie der App unter anderer Bundle-ID:

```bash
open -n "dist/LightCraft Pic Watcher.app" --args -watchFolder /tmp/In -targetFolder /tmp/Out -onboardingDone YES -notify NO
```

## Updates

Die App sucht einmal am Tag mit [Sparkle](https://sparkle-project.org) nach einer neuen Version: Sie liest [`appcast.xml`](appcast.xml) aus diesem Repository und lädt das Disk-Image von der Release-Seite auf GitHub. Installiert wird ein Update nur, wenn

- seine EdDSA-Signatur zum öffentlichen Schlüssel in der App passt (`SUPublicEDKey` in `AppPackaging/Info.plist`) und
- die App darin mit derselben Developer ID signiert ist.

Es werden keine Daten über den Mac gesendet (`SUEnableSystemProfiling` ist aus). Unter Einstellungen → Updates lässt sich die Suche abschalten oder einstellen, dass Updates ohne Nachfrage geladen und beim Beenden installiert werden. Findet die tägliche Suche ein Update, zeigt das Menü es an, statt ein Fenster über andere Apps zu legen.

Der private Signaturschlüssel liegt nur im Schlüsselbund des Mac, auf dem die Releases entstehen (Konto `lightcraft-pic-watcher`, angelegt mit Sparkles `generate_keys`). Ohne ihn lassen sich keine Updates mehr ausliefern; eine Sicherung macht `generate_keys --account lightcraft-pic-watcher -x <Datei>`, die Datei gehört an einen sicheren Ort und nie in dieses Repository.

Eine neue Version veröffentlichen:

1. In `AppPackaging/Info.plist` `CFBundleShortVersionString` und `CFBundleVersion` erhöhen, `ReleaseNotes/<Version>.md` schreiben.
2. `Scripts/build_release.sh` baut, notarisiert, signiert für Sparkle und ergänzt `appcast.xml`.
3. Erst das GitHub-Release `v<Version>` mit dem Disk-Image anlegen, dann `appcast.xml` committen und pushen. Umgekehrt fänden Apps ein Update, dessen Download es noch nicht gibt.

## Offene Fragen

- Was macht LightCraft mit der Datei im Zielordner, wenn ein abgelehntes Bild in LightCraft gelöscht wird?

## Sicherheit

Vor jedem Push und auf GitHub laufen `gitleaks`, `osv-scanner` und `semgrep`, wie in den anderen Projekten. Der Pre-Push-Hook führt vorher auch `swift test` aus.

```bash
brew install gitleaks osv-scanner semgrep
```

```bash
Scripts/install_hooks.sh
```

Von Hand: `Scripts/security_check.sh`. GitHub Actions führt denselben Check bei jedem Push, jedem Pull Request und wöchentlich aus. Dependabot hält die Actions und Sparkle aktuell.

## Lizenz

Copyright (c) 2026 Pascal Hugo

Dieses Projekt steht wahlweise unter einer der beiden folgenden Lizenzen (`MIT OR Apache-2.0`):

- [MIT-Lizenz](LICENSE-MIT)
- [Apache-Lizenz 2.0](LICENSE-APACHE)

Das ist dieselbe Lizenz wie bei LightCraft selbst und beim LightCraft Cloud Importer. Code lässt sich so zwischen den Projekten austauschen. Die Apache-Lizenz enthält zusätzlich eine ausdrückliche Patentlizenz.

Sofern du nichts anderes angibst, wird jeder Beitrag, den du zur Aufnahme in dieses Projekt einreichst, ebenfalls unter diesen beiden Lizenzen veröffentlicht, ohne zusätzliche Bedingungen.

## Hinweis zu Marken

Der LightCraft Pic Watcher ist ein unabhängiges Projekt und kein offizielles LightCraft-Produkt. Er steht in keiner Verbindung zum LightCraft-Projekt.
