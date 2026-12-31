# UX-Abnahme: Erster Start und Backup

Für einen isolierten Testaccount und synthetische Finder-Backups. Keine produktive Anrufliste zurücksetzen.

- Erster Start ohne Backup: verständliche Finder-Schritte, Finder öffnen, erneute Suche und Auswahl eines Ordners möglich. Die App erstellt selbst kein Backup. Ohne Import zur Anrufliste wechseln.
- Erster Start mit einem vorhandenen Backup: Gerät, iOS, Verschlüsselung und Ordnerstand sichtbar. Mehrere Backups auswählbar. Nach erneuter Suche aktuelle Metadaten der Auswahl anzeigen.
- Unverschlüsselt: kein Passwortfeld und Import ohne Kennwort. Verschlüsselt oder unbekannt: Kennwort des Backups erläutert und Import erst mit Eingabe verfügbar. Beim Wechsel des Backup-Ordners kein altes Kennwort übernehmen.
- Falsches Kennwort: Fehlermeldung, Importprotokoll und erneute Eingabe; keine Erfolgsmeldung.
- Laufender Import: Fortschritt sichtbar, Auswahl und Schließen deaktiviert; keine zweite Importinstanz.
- Erfolg: Anzahl neu hinzugefügter Telefonate und Gesamtbestand sichtbar. Wiederholungsimport mit null neuen Anrufen ist ein Erfolg, kein Fehler.
- Anderes Gerät: vorhandene Bestätigung; mit Abbrechen bleibt alles unverändert.
- Anleitung und Backup-Dialog später aus der Hauptansicht öffnen und schließen; Filter, Auswahl und bisherige Zuordnungen bleiben erhalten.
- Lizenzdialog der Testversion: „Abbrechen“ bzw. Escape führt zurück. Lizenzregeln, Exportlimit und bestehende Exportformate bleiben unverändert.

Der GitHub-Workflow kompiliert und linkt dieselben generierten Swift-Quellen wie der Installer für macOS 13+. Die obigen UI-Schritte erfordern zusätzlich einen laufenden Mac.
