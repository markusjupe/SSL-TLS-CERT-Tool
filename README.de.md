# SSL/TLS - CERT-Tool

Ein Windows-GUI-Tool, um einen Certificate Signing Request (CSR) mit Subject Alternative Names (SAN) zu erstellen, das signierte Zertifikat zu installieren und es als PFX-Datei zu exportieren. Das Tool läuft als PowerShell-Skript oder als kompilierte EXE.

Die Oberfläche ist fest auf hell eingestellt, mit blauen Computacenter-Akzenten. Über **About** in der App sehen Sie Version und Autor.

[English version](README.md)

![SSL/TLS - CERT-Tool Hauptfenster](screenshot.png)

## Funktionen

- **Subject:** Common Name, Organisation, Organisationseinheit, Ort, Bundesland, Land und E-Mail. Leere Felder werden nicht in den Subject aufgenommen.
- **Subject Alternative Names:** DNS-Namen sowie IPv4- und IPv6-Adressen. Der Typ wird automatisch erkannt oder kann manuell gesetzt werden. Einträge werden geprüft, und Eingaben mit Komma oder Leerzeichen als Trennzeichen werden akzeptiert.
- **Common Name als SAN:** Der CN wird standardmäßig als SAN hinzugefügt, wie moderne Browser es erwarten.
- **Schlüsseloptionen:** RSA (2048/3072/4096) oder ECC (ECDSA P-256/P-384/P-521), Hash-Algorithmus (SHA-256/384/512), exportierbarer Schlüssel sowie Schlüsselspeicher „Local Computer“ oder „Current User“.
- **EKUs:** Server Authentication und/oder Client Authentication.
- **INF-Vorschau:** Zeigt die `certreq`-Konfiguration, bevor etwas erzeugt wird.
- **CSR erzeugen:** Erstellt das Schlüsselpaar und den CSR mit `certreq.exe`. Der CSR kann in die Zwischenablage kopiert oder als `.req`-Datei gespeichert werden.
- **Signiertes Zertifikat installieren:** Übernimmt die Antwort der CA mit `certreq -accept` und zeigt das installierte Zertifikat an.
- **PFX exportieren:** Exportiert das Zertifikat mit privatem Schlüssel und CA-Kette, geschützt durch ein Passwort.

## Voraussetzungen

- Windows 10 oder 11
- Windows PowerShell 5.1 (nur, wenn Sie das `.ps1`-Skript ausführen)
- Administratorrechte werden für den Schlüsselspeicher **Local Computer** benötigt. Ohne sie bietet das Tool an, neu mit erhöhten Rechten zu starten, oder fortzufahren, wobei der Speicher **Current User** verwendet wird.

## Verwendung

1. Geben Sie das Subject ein und fügen Sie SANs hinzu. Der Common Name ist Pflicht.
2. Wählen Sie die Schlüsseloptionen und klicken Sie auf **Generate CSR**.
3. Kopieren oder speichern Sie den CSR und reichen Sie ihn bei Ihrer CA ein.
4. Sobald die CA das signierte Zertifikat zurücksendet, klicken Sie auf **Install signed cert...** und wählen Sie die Datei aus. Das Zertifikat muss auf demselben Rechner und im selben Speicher installiert werden, in dem der CSR erzeugt wurde.
5. Klicken Sie auf **Export PFX...** und vergeben Sie ein Passwort. Der private Schlüssel muss exportierbar sein (Option **Exportable key**).

## Ausführung

Skript direkt starten:

```powershell
powershell -ExecutionPolicy Bypass -File .\SSL-TLS-CERT-Tool.ps1
```

Für die kompilierte App laden Sie die aktuelle EXE von der Seite [GitHub Releases](https://github.com/markusjupe/SAN-Cert-Tool/releases/latest) herunter.

## EXE erstellen

`Build-Exe.ps1` kompiliert das Skript mit [PS2EXE](https://github.com/MScholtes/PS2EXE). Die Version wird aus `$AppVersion` im Skript gelesen, das Icon stammt aus `logo.ico`.

```powershell
.\Build-Exe.ps1
```

Das Skript installiert das Modul `ps2exe` für den aktuellen Benutzer, falls es fehlt.

## Hinweise

- Doppelte Anführungszeichen sind in Subject-Feldern nicht erlaubt. Andere Sonderzeichen in X.500-Werten werden automatisch in Anführungszeichen gesetzt.
- CSR und privater Schlüssel werden von `certreq.exe` erzeugt. Temporäre Request-Dateien landen in `%TEMP%` und werden danach gelöscht.
- Das Tool sendet keine Daten über das Netzwerk.

## Lizenz

Es ist noch keine Lizenz festgelegt.
