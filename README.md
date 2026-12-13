# Cockpit (Repo „einkauf“)

Der iPhone-Begleiter „Cockpit“. Unten eine Tab-Leiste: **Heute** (Datum, Termine von heute aus den gewählten Kalendern – Auswahl über das Zahnrad –, Einkauf-Kachel), **Projekte** (noch Platzhalter), **Dateien** (grau, noch nicht da), **Einkauf**. Herunterziehen auf „Heute“ lädt neu.

Der Code ist geteilt: `Einkauf/` ist der Einkauf allein und kennt das Cockpit nicht, damit daraus später eine eigene Einkauf-App werden kann. `Cockpit/` enthält Tab-Leiste, Heute und Projekte. Die App-Kennung bleibt `de.einkaufsliste.einkauf`.

Der Bereich Einkauf ist eine eigene Ansicht für die Laden-Listen in Erinnerungen: **Globus, Rewe, Dienst, Drogerie** (eine Liste je Laden):

- **Hinzufügen:** Plus-Knopf unten, Artikel plus optionale Menge (nur Zahl). In Erinnerungen steht dann „10 × Erbsen“. Mehrere auf einmal mit Komma: „Brot, 10 Erbsen“.
- **Am Laden:** Mitteilung, wenn auf der Liste etwas offen ist (Globus sofort, Rewe/Rossmann nach 3 Minuten; Mo–Sa 6–22 Uhr). Ein Tipp startet den Einkauf. Beim Wegfahren endet die Live-Aktivität von selbst. Filialen in `App/StoreLocations.swift`.
- **Laden-Wahl:** oben zwischen den Listen umschalten. Während ein Einkauf läuft, bleibt der Laden fest.

- **Einkaufsmodus:** große Zeilen zum Abhaken, nach Bereichen im Laden sortiert, Bildschirm bleibt an.
- **Live-Aktivität:** Sperrbildschirm und Dynamic Island zeigen die nächsten Artikel; ein Tipp hakt sie direkt ab.
- Alles wird in Erinnerungen gespeichert. Claude trägt weiter dort ein, die App zeigt es nur an.

Die App braucht iOS 17 oder neuer.

## 1. Code zu GitHub

1. Bei github.com ein neues Repository anlegen, z. B. `einkauf`. **Öffentlich** ist am einfachsten, weil du die App dann ohne Anmeldung aufs iPhone laden kannst. Im Code steht nichts Persönliches.
2. Den Inhalt dieses Ordners hochladen. Wichtig ist auch der versteckte Ordner `.github`, denn darin liegt die Bauanleitung.
3. Unter **Actions** startet der Build automatisch und dauert etwa 5–10 Minuten.
4. Ist er grün, liegt unter **Releases** die Datei `Einkauf.ipa`.

Ist der Build rot, schick Claude die Fehlermeldung oder die Datei `build-log` aus dem Lauf.

## 2. SideStore einrichten (einmalig)

1. Für das Signieren eine **zweite Apple-ID** anlegen, nicht deine Haupt-ID.
2. SideStore nach der offiziellen Anleitung auf sidestore.io installieren. Das geht von Windows aus, einmal mit Kabel.
3. Auf dem iPhone unter **Einstellungen → Datenschutz & Sicherheit** den **Entwicklermodus** einschalten.

## 3. App installieren

1. Auf dem iPhone in Safari `https://github.com/<DEIN-NAME>/einkauf/releases/latest/download/Cockpit.ipa` öffnen und in **Dateien** speichern.
2. SideStore öffnen, unter **Meine Apps** auf **+** tippen und die IPA wählen.
3. „Einkauf“ öffnen und den **Vollzugriff auf Erinnerungen** erlauben.
4. Falls nötig: **Einstellungen → Einkauf → Live-Aktivitäten** einschalten.

SideStore frischt die Signatur selbst auf. Öffne SideStore trotzdem ab und zu, damit die 7 Tage nicht ablaufen.

## Updates

Neuer Code auf GitHub → neuer Build → neue IPA. In SideStore die IPA wie oben erneut installieren. Deine Daten bleiben erhalten, weil sie in Erinnerungen liegen.

## Gut zu wissen

- Die App sucht die Listen über ihren Namen. Neue oder umbenannte Läden in `shopNames` in `App/ReminderStore.swift` eintragen.
- Farben stehen in `Shared/Theme.swift`.
- Die Sortierung nach Bereichen läuft über Stichwörter in `App/Category.swift`. Landet etwas falsch, dort ein Stichwort ergänzen.
- Fügt jemand während des Einkaufs etwas zur Liste hinzu, erscheint es in der Live-Aktivität erst, wenn du einen Artikel abhakst oder die App öffnest.
- Live-Aktivitäten laufen laut iOS höchstens etwa 8 Stunden, das reicht für einen Einkauf.
