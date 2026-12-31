# Über TestFlight auf das iPhone

Der Workflow **TestFlight** archiviert die App auf einem Mac von GitHub, signiert sie über Deinen Entwickler-Account und lädt sie zu TestFlight hoch. Ein eigener Mac ist dafür nicht nötig.

Stand: Der Workflow ist geschrieben, aber noch nie gelaufen.

## Einmalig einrichten

### 1. App in App Store Connect anlegen

1. [developer.apple.com/account](https://developer.apple.com/account) → *Certificates, Identifiers & Profiles* → *Identifiers* → neue **App ID** mit einer eigenen Bundle-ID, zum Beispiel `de.deinname.lichtwerk`.
2. [appstoreconnect.apple.com](https://appstoreconnect.apple.com) → *Apps* → **Neue App**, Plattform iOS, diese Bundle-ID wählen.

### 2. API-Schlüssel erzeugen

App Store Connect → *Benutzer und Zugriff* → *Integrationen* → *App Store Connect API* → **Team-Schlüssel erzeugen**, Rolle **Admin** (nötig, damit Xcode Zertifikate und Profile selbst verwalten darf).

Du bekommst:
- die **Issuer ID** (steht über der Liste),
- die **Key ID** (steht in der Zeile des Schlüssels),
- die Datei **AuthKey_XXXX.p8** (lässt sich nur einmal laden).

### 3. Im Repo hinterlegen

GitHub → Repo → *Settings* → *Secrets and variables* → *Actions*.

Unter **Secrets**:

| Name | Inhalt |
|---|---|
| `ASC_KEY_ID` | Key ID |
| `ASC_ISSUER_ID` | Issuer ID |
| `ASC_KEY_P8` | gesamter Inhalt der `.p8`-Datei, mit den Zeilen `-----BEGIN PRIVATE KEY-----` und `-----END PRIVATE KEY-----` |
| `APPLE_TEAM_ID` | Team-ID, zehn Zeichen, unter developer.apple.com → *Membership* |

Unter **Variables**:

| Name | Inhalt |
|---|---|
| `BUNDLE_ID` | die Bundle-ID aus Schritt 1 |

Die Schlüssel gehören nur in diese Secrets. Nicht in den Chat, nicht in Dateien im Repo.

## Build auslösen

GitHub → *Actions* → **TestFlight** → *Run workflow*.

Nach dem Lauf verarbeitet Apple den Build, das dauert meist einige Minuten. Danach in App Store Connect unter *TestFlight* Dich selbst als internen Tester eintragen und die App auf dem iPhone über die TestFlight-App installieren.

Die Build-Nummer ist die laufende Nummer des Workflows, die Version steht im Projekt (`MARKETING_VERSION`).
