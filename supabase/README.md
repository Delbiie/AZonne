# AZonne-Backend

Free-Projekt `pkbpcewevuikdpqfmmob`, Organisation WinstonLLM, Region Frankfurt.
Keine kostenpflichtigen Dienste oder Branches wurden aktiviert.

`migrations/20261102072438_azonne_accounts_and_sync.sql` ist die am 02.11.2026
angewendete Basismigration. Die Datei wurde zunächst mit Supabase CLI
`migration new` erstellt; ihr Zeitstempel wurde anschließend an die vom
Migrationswerkzeug zurückgegebene Serverversion angeglichen.

- `viewer_profiles`: Zuschauerprofile pro Konto.
- `device_sessions`: Anmeldesitzungen, Gerätenamen und Zugriffsentzug.
- `sync_documents`: profilspezifischer Verlauf, Statistiken und Einstellungen.
- `account_documents`: gemeinsame Add-ons, deren Einrichtung und Quellen.
- RLS verlangt Kontoinhaberschaft und eine registrierte, gültige Sitzung.
- Privilegierte Gerätefunktionen liegen im nicht exponierten Schema
  `azonne_private`; öffentliche RPCs laufen mit den Rechten des Aufrufers.
- Schreib-RPCs verwenden Versionsvergleich; Löschmarkierungen bleiben erhalten.

Der Security Advisor lieferte nach Anwendung keine Befunde. Die Rollen und
Ausführungsrechte wurden per Katalogabfrage kontrolliert. Dies ersetzt keine
End-to-End-Prüfung mit zwei Konten, abgelaufenen Tokens und widerrufenen Geräten.
Die Performance-Hinweise auf bislang ungenutzte Indizes sind bei dem noch leeren
Projekt erwartbar; der fehlende Fremdschlüsselindex wurde ergänzt.

SMTP und Google OAuth sind noch nicht eingerichtet. Konkrete Schritte stehen
unter `../../../work/AUTH_SETUP.md`. Geheimnisse gehören in die Serverkonfiguration,
nicht in diese Dateien oder die Windows-Anwendung. Die E-Mail-Vorlagen in
`templates/` sind vorbereitet, aber noch nicht auf dem Server eingestellt.

Die lokale Windows-Rückleitung ist im Dashboard gespeichert: Site URL
`http://127.0.0.1:52439/auth/callback`, erlaubtes Redirect-Muster
`http://127.0.0.1:52439/auth/callback\?state=*`. Das maskierte Fragezeichen
ist ein Literal in der Supabase-Glob-Syntax; der zufällige State ist variabel.
Mindestpasswortlänge 12 und Secure password change sind serverseitig aktiviert.
E-Mail-Bestätigung bleibt erforderlich. Reale Login-Abläufe stehen noch aus.

Referenz: https://supabase.com/docs/guides/observability/advisors
