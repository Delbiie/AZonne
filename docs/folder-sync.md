# Ordner-Synchronisation (ohne Konto)

AZonne 5.1 kann Add-ons, Merkliste, Verlauf, Sehstatistik und persönliche
Einstellungen zwischen Geräten abgleichen, ohne einen AZonne-Server und ohne
Anmeldung. Der Abgleich läuft über einen Ordner, den ein Cloud-Client
(Google Drive, OneDrive, Nextcloud, Dropbox, …) ohnehin synchronisiert.

## Einrichten

1. In der Cloud einen Ordner anlegen, z. B. `AZonne` (Google Drive legt dafür
   lokal einen Spiegelordner an, der automatisch hochgeladen wird).
2. In AZonne: **Mein AZonne → Ohne Konto: Cloud-Ordner nutzen → Ordner wählen**.
3. Denselben Ordner auf dem zweiten Gerät wählen.

Beim ersten Einrichten werden die bereits auf dem Gerät vorhandenen Gastdaten
(Verlauf, Merkliste, Add-ons, Einstellungen) in das gemeinsame Profil kopiert;
die Originale bleiben erhalten.

## Dateien im Ordner

```
AZonne-Sync/account.json            Konto-ID, Zuschauerprofile, Geräteliste
AZonne-Sync/devices/<gerät>.json    Dokumente, die dieses Gerät kennt
```

Jedes Gerät schreibt ausschließlich seine eigene Snapshot-Datei. Gelesen werden
alle Snapshots und zeilenweise zusammengeführt: pro Dokument gewinnt der
jüngste `updatedAt`-Zeitstempel; Löschungen werden als Tombstones mit demselben
Zeitstempel mitgeführt. Dadurch entstehen keine halb geschriebenen Dateien und
keine Konflikte mit dem Cloud-Client.

## Grenzen

- Zwei Geräte, die im selben Moment dasselbe Dokument ändern, lösen einen
  erneuten Abgleich aus (Version 40001 → Wiederholung mit frisch gelesenem
  Stand). Es geht kein Dokument verloren, die letzte Änderung gewinnt.
- Der Ordner muss beschreibbar und dauerhaft erreichbar sein. Fehlt er beim
  Start, arbeitet AZonne lokal weiter und meldet es in „Mein AZonne“.
- Der Modus ersetzt den früheren Server-Abgleich. Die alte AZonne-Cloud
  (`pkbpcewevuikdpqfmmob.supabase.co`) existiert nicht mehr; E-Mail- und
  Google-Anmeldung laufen deshalb ins Leere und melden das jetzt klar.
