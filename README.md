# AZonne für Windows

AZonne ist eine Windows-x64-Anwendung zum Entdecken und Abspielen von Filmen,
Serien, Add-on-Streams, Downloads und lokalen Videos. Die Oberfläche bietet
eine kompakte PC-Ansicht und eine auf Controller ausgelegte TV-Ansicht.

## Architektur

Dieses Projekt baut auf der vorhandenen Windows-Codebasis auf. Die Oberfläche
verwendet Flutter 3.35.7 und Dart. `windows/runner` enthält den C++-Host und die
Windows-Integration. Der Desktop-Player nutzt media_kit/libmpv. Torrent-Engine
und Raw-HID-Anbindung werden aus Go/CGo als Windows-DLL gebaut.

Das Ergebnis ist `AZonne.exe`, keine Android-APK. Eine vollständige Neuschreibung
der Oberfläche in C++ ist nicht Bestandteil dieser Arbeitskopie. Einige gemeinsam
genutzte Oberflächen liegen aus historischen Gründen unter `lib/mobile`; Windows
verwendet dort eigene Layout- und Bedienpfade. Die alten Android-Builddateien sind
nicht das Ziel dieser Überarbeitung.

## PC und TV

- PC: kompakte Raster, Mausaktionen, Tastaturbedienung und Fensterbetrieb.
- TV: Vollbild, größere Bedienelemente, horizontale Reihen und eine ausklappende
  Iconleiste. Die erstmalige Modusauswahl ist ebenfalls mit Controller bedienbar.
- Der Schalter befindet sich auf der Startseite vor Download und Suche.
- Modus und Design bleiben lokal auf dem jeweiligen Gerät gespeichert.
- Controller, die erst nach dem Start verbunden werden, können den TV-Modus
  aktivieren. Bereits beim Start verbundene Controller ändern den gespeicherten
  Modus nicht.

Eine TV-Fernbedienung funktioniert nur, wenn Windows ihre Eingaben tatsächlich
empfängt, etwa über HID oder einen passenden Empfänger. DualSense-Bluetooth und
weitere echte Geräte müssen noch in der Hardware-Abnahme geprüft werden.

## Konto und Daten

AZonne besitzt einen eigenen Anmeldedialog und ein unabhängiges Supabase-Backend.
Die intern verbliebenen FlutterFire-Schnittstellen sind auf Windows eine
Kompatibilitätsschicht für den AZonne-Transport. Die ursprünglichen Firebase-
Anmeldungen werden nicht weiterverwendet.

Zuschauerprofile halten Verlauf, Statistiken, Listen und persönliche Einstellungen
getrennt. Add-ons einschließlich ihrer Einrichtung sowie benutzerdefinierte
Quellen werden auf Kontoebene abgeglichen. Fenster, Themes, PC-/TV-Modus,
Dateipfade und Videodateien bleiben lokal. Gastnutzung bleibt ohne Konto möglich.
Die Kennzeichnung als Kinderprofil ist derzeit eine Profilkennzeichnung, keine
abgenommene PIN- oder Altersfreigabensperre.

Windows schützt die gespeicherte Anmeldung mit DPAPI. Die Datenbank prüft sowohl
Kontoinhaberschaft als auch die gültige, nicht widerrufene Gerätesitzung. Änderungen
und Löschungen werden für Offline-Abgleich vorgemerkt; Netzwerkfehler löschen
keine lokalen Nutzerdaten.

E-Mail-Versand und Google OAuth benötigen noch die externe Einrichtung. Siehe
[`AUTH_SETUP.md`](../../work/AUTH_SETUP.md). Diese Dokumentation ist kein Nachweis
eines erfolgreichen echten Logins oder Mehrgeräte-Abgleichs.

## Windows bauen

Alle Schreibvorgänge dieses Arbeitsstands erfolgen unter `D:\FlixQuest_ChatGPT`.
Die ursprüngliche Installation unter `C:\fqbuild` bleibt schreibgeschützt im
Sinne des Arbeitsauftrags. Die Buildskripte installieren nichts und starten die
Anwendung nicht automatisch.

```powershell
Set-Location D:\FlixQuest_ChatGPT\src\azonne
.\windows\build-script\build-native.ps1
.\windows\build-script\build.ps1
```

Vorausgesetzt werden die bereits lokal vorhandenen Flutter-, Go- und MinGW-
Werkzeuge im Arbeitsordner sowie Visual Studio 2022 C++ Build Tools. Abhängigkeiten
bleiben durch die vorhandenen Lockdateien festgelegt.

Die Ausgabe liegt unter `D:\FlixQuest_ChatGPT\outputs\AZonne-candidate`.
`D:\FlixQuest_ChatGPT\Start-AZonne.cmd` verwendet einen separaten privaten
Datenordner. Ein erfolgreicher Build ersetzt keine Funktions- oder Hardwaretests.

## Bisherige Daten übernehmen

Nach dem Schließen beider Anwendungen kann
`D:\FlixQuest_ChatGPT\work\import_previous_data.py` die bisherigen Daten einmalig
kopieren. Es legt eine unveränderte Sicherung an, öffnet SQLite ausschließlich
in der Kopie und überschreibt keine vorhandenen AZonne-Daten. Die alten
Anmeldetokens werden nicht mitgenommen. Danach lassen sich die lokalen Gastdaten
in „Mein AZonne“ in ein Zuschauerprofil übernehmen; die Gastoriginale bleiben
erhalten. Private Datenordner dürfen nicht Teil einer veröffentlichten App sein.

## Arbeitsstand und Lizenz

Der aktuelle Implementierungs- und Prüfstand steht in
[`CURRENT_WORK.md`](../../work/CURRENT_WORK.md), der verbindliche Umfang in
[`requirements.md`](../../work/requirements.md). Die ausführliche Bugprüfung folgt
erst nach Abschluss der Integration.

Die übernommenen GPL-3.0-Lizenz- und Urheberhinweise gelten weiter; siehe `LICENSE`
und die enthaltenen Third-Party-Lizenzen. Historische Paket- und Protokollkennungen
bleiben dort erhalten, wo sie für Kompatibilität oder rechtliche Zuordnung nötig
sind. Sie stellen nicht den Produktnamen der Windows-Anwendung dar.
