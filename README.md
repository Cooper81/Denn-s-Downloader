<div align="center">

<img src="docs/logo.png" alt="Logo von Denn's Downloader" width="220">

# Denn's Downloader

**Filme und Serien speichern, wo du willst.**

Zugangsdaten deines Anbieters eingeben, Titel aussuchen, laden: auf den PC, aufs Handy oder direkt aufs NAS.
Kein TV, kein Player, nur Downloads.

`FILME` · `SERIEN` · `NAS`

[![Neueste Version](https://img.shields.io/github/v/release/Cooper81/Denn-s-Downloader?style=flat-square&label=Version&color=818CF8)](https://github.com/Cooper81/Denn-s-Downloader/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/Cooper81/Denn-s-Downloader/total?style=flat-square&label=Downloads&color=5EEAD4)](https://github.com/Cooper81/Denn-s-Downloader/releases)

**[<img src="docs/icons/ueberall.png" width="18" height="18" align="top" alt=""> Zur Homepage](https://cooper81.github.io/Denn-s-Downloader/)** · [<img src="docs/icons/download.png" width="18" height="18" align="top" alt=""> Download](https://github.com/Cooper81/Denn-s-Downloader/releases/latest) · [<img src="docs/icons/neu.png" width="18" height="18" align="top" alt=""> Was ist neu?](CHANGELOG.md) · [<img src="docs/icons/fehler.png" width="18" height="18" align="top" alt=""> Fehler melden](https://github.com/Cooper81/Denn-s-Downloader/issues)

</div>

## <img src="docs/icons/bilder.png" width="28" height="28" align="top" alt=""> So sieht es aus

Bilder mit erfundenen Beispieldaten, aufgenommen am Computer.

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/pc-filme.png" alt="Filme"><br><sub>Filme</sub></td>
    <td width="50%"><img src="docs/screenshots/pc-serie.png" alt="Serie mit Staffeln und Größen"><br><sub>Serie mit Staffeln, Folgen und Größen</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/pc-laufend.png" alt="Laufende Downloads"><br><sub>Laufende Downloads</sub></td>
    <td width="50%"><img src="docs/screenshots/pc-fertig.png" alt="Fertige Downloads"><br><sub>Fertige Downloads</sub></td>
  </tr>
</table>

## <img src="docs/icons/funktionen.png" width="28" height="28" align="top" alt=""> Funktionen

| | |
| --- | --- |
| <img src="docs/icons/filme.png" width="22" height="22" align="top" alt=""> **Filme und Serien** | Kategorien und Suche wie gewohnt. Einzelne Folgen, ganze Staffeln oder die komplette Serie laden. |
| <img src="docs/icons/downloads.png" width="22" height="22" align="top" alt=""> **Downloads** | Nacheinander, damit eine Verbindung reicht. Setzt nach Abbruch und Neustart an der Stelle fort. |
| <img src="docs/icons/leicht.png" width="22" height="22" align="top" alt=""> **Größe vorab** | Die Größe steht am Film und an jeder Folge, bei Staffeln als Schätzung. |
| <img src="docs/icons/videos.png" width="22" height="22" align="top" alt=""> **Cover und Ordner** | Cover und Serienbilder kommen zuerst. Fertiges erscheint als Cover, Serien als Ordner mit Staffeln. |
| <img src="docs/icons/nas.png" width="22" height="22" align="top" alt=""> **NAS** | Direkt aufs NAS speichern (SMB). Die App zeigt auch, was deine anderen Geräte dort abgelegt haben. |
| <img src="docs/icons/profile.png" width="22" height="22" align="top" alt=""> **Mehrere Profile** | Beliebig viele Zugänge. Passwörter liegen verschlüsselt auf dem Gerät. |
| <img src="docs/icons/neu.png" width="22" height="22" align="top" alt=""> **Updates** | Die App meldet neue Versionen und installiert sie selbst. |
| <img src="docs/icons/ueberall.png" width="22" height="22" align="top" alt=""> **Windows und Android** | Am PC und am Handy, hochkant wie quer. |

## <img src="docs/icons/download.png" width="28" height="28" align="top" alt=""> Download

Die aktuelle Version findest du unter [Releases](https://github.com/Cooper81/Denn-s-Downloader/releases/latest).

| Gerät | Datei im Release |
| --- | --- |
| <img src="docs/icons/handy.png" width="22" height="22" align="top" alt=""> Aktuelle Android-Handys und Tablets | `…-android-arm64-v8a.apk` |
| <img src="docs/icons/handy.png" width="22" height="22" align="top" alt=""> Fire TV, Android TV und ältere Android-Geräte | `…-android-armeabi-v7a.apk` |
| <img src="docs/icons/windows.png" width="22" height="22" align="top" alt=""> Windows | `…-windows-x64-setup.exe` (mit Auto-Update) oder `…-windows-x64.zip` |

Prüfsummen stehen in `SHA256SUMS.txt` im Release.

## <img src="docs/icons/handy.png" width="28" height="28" align="top" alt=""> Auf Android installieren

1. Die 64-Bit-APK am Handy herunterladen.
2. Antippen und die Installation aus dieser Quelle erlauben.
3. Öffnen, Zugangsdaten deines Anbieters eingeben. Fertig.

## <img src="docs/icons/hinweis.png" width="28" height="28" align="top" alt=""> Gut zu wissen

Denn's Downloader enthält keine Filme, Serien oder Zugänge. Du brauchst einen eigenen Xtream-Codes-Zugang eines
Anbieters, zu dessen Nutzung du berechtigt bist, und speicherst nur, was du speichern darfst.
Es gibt weder Werbung noch Tracking: Die App spricht nur mit deinem Anbieter und deinem NAS und fragt bei GitHub nach
neuen Versionen.

- Ist das NAS nicht erreichbar, landet ein neuer Download auf dem Gerät: im selbst gewählten Ordner, sonst im Standardordner.
- Standardordner: unter Windows `Downloads\Denns Downloader`, unter Android `Download/Denns Downloader`.
- Unter Android wählst du Ordner auf dem Handy oder der SD-Karte in der Ordnerauswahl des Geräts; die App darf dann
  nur in diesen Ordner schreiben.
- Fire TV und Android TV: mit der Fernbedienung bedienbar; die 32-Bit-APK nehmen.
- Unter Android läuft das Laden bei ausgeschaltetem Bildschirm weiter; wischst du die App weg, setzt es beim nächsten Start fort.

## <img src="docs/icons/entwickler.png" width="28" height="28" align="top" alt=""> Für Entwickler

<details>
<summary>Build, Signaturschlüssel und Release</summary>

Benötigt wird Flutter 3.50.3 (stable).

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

### Signaturschlüssel

Android installiert ein Update nur, wenn es mit demselben Schlüssel signiert ist wie die vorhandene App.
Der Schlüssel wird einmalig erzeugt und als GitHub-Secret hinterlegt:

```powershell
powershell -ExecutionPolicy Bypass -File tool\create_keystore.ps1 -UploadSecrets
```

`android/denns-downloader.p12` und `android/key.properties` danach sicher außerhalb des Projekts aufbewahren.
Beide gehören nie ins Repository.

### Release veröffentlichen

```sh
git tag v1.7.0
git push origin v1.7.0
```

GitHub Actions testet, baut alle Dateien und veröffentlicht das Release samt Prüfsummen.

### Copyright

Copyright (c) 2026 Cooper81.

</details>
