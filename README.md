# SSL/TLS - CERT-Tool

A Windows GUI tool to create a certificate signing request (CSR) with Subject Alternative Names (SAN), install the signed certificate, and export it as a PFX file. It runs as a PowerShell script or as a compiled EXE.

**Post-quantum (PQC) support is included:** the tool can create CSRs with post-quantum keys, alongside RSA and ECC:

- **ML-DSA-44, ML-DSA-65, ML-DSA-87** (FIPS 204) for **signatures only**. The request uses Key Usage *Digital Signature* and never Key Encipherment or Key Agreement. Microsoft AD CS also requires a newly installed CA to issue ML-DSA certificates ([ML-DSA overview](https://learn.microsoft.com/windows-server/identity/ad-cs/ml-dsa-overview), [configure ML-DSA certificate templates](https://learn.microsoft.com/en-us/windows-server/identity/ad-cs/configure-ml-dsa-certificate-templates)).
- **ML-KEM-512, ML-KEM-768, ML-KEM-1024** (FIPS 203) for **key exchange**. The request uses Key Usage *Key Encipherment*. A KEM cannot sign, so the CSR is unsigned, and no public CA or AD CS issues ML-KEM certificates yet. ML-KEM is mainly used in TLS hybrid key exchange, not in certificates.

![SSL/TLS - CERT-Tool with an ML-DSA (PQC) key selected](screenshot.png)

## Features

- **Subject:** Common Name, Organisation, Organisational Unit, Locality, State, Country and E-Mail. Empty fields are left out of the subject.
- **Subject Alternative Names:** DNS names and IPv4/IPv6 addresses. The type is auto-detected or can be set manually. Entries are validated, and comma or space separated input is accepted.
- **Common Name as SAN:** The CN is added as a SAN by default, which modern browsers expect.
- **Key options:** RSA (3072/4096), ECC (ECDSA P-384/P-521), post-quantum ML-DSA (44/65/87, FIPS 204) or ML-KEM (512/768/1024, FIPS 203). The hash algorithm (SHA-256/384/512) applies to RSA and ECC. Also exportable key and Local Computer or Current User key store. RSA 2048 and ECC P-256 are no longer offered.
- **EKUs:** Server Authentication and/or Client Authentication.
- **Preview INF:** Shows the `certreq` configuration before anything is generated.
- **Generate CSR:** Creates the key pair and CSR with `certreq.exe`. Copy it to the clipboard or save it as a `.req` file.
- **Install signed certificate:** Accepts the CA's response with `certreq -accept` and shows the installed certificate.
- **Export PFX:** Exports the certificate with its private key and CA chain, protected by a password.

## Requirements

- Windows 10 or 11. ML-DSA (post-quantum) keys need a Windows build whose Cryptography Next Generation (CNG) library supports ML-DSA. The option fails with a certreq error on older builds.
- Windows PowerShell 5.1 (only if you run the `.ps1` script)
- Administrator rights are needed for the **Local Computer** key store. Without them, the tool offers to restart elevated or continues with the **Current User** store.

## Usage

1. Enter the subject and add SANs. The Common Name is required.
2. Choose the key options and click **Generate CSR**.
3. Copy or save the CSR and submit it to your CA.
4. When the CA returns the signed certificate, click **Install signed cert...** and select the file. The certificate must be installed on the same machine and in the same store where the CSR was generated.
5. Click **Export PFX...** and set a password. The private key must be exportable (the **Exportable key** option).

## Running

Run the script directly:

```powershell
powershell -ExecutionPolicy Bypass -File .\SSL-TLS-CERT-Tool.ps1
```

For the compiled app, download the latest EXE from the [GitHub Releases](https://github.com/markusjupe/SSL-TLS-CERT-Tool/releases/latest) page.

## Building the EXE

`Build-Exe.ps1` compiles the script with [PS2EXE](https://github.com/MScholtes/PS2EXE). The version is read from `$AppVersion` in the script, and the icon comes from `logo.ico`.

```powershell
.\Build-Exe.ps1
```

The script installs the `ps2exe` module for the current user if it is missing.

## Notes

- Double quotes are not allowed in subject fields. Other special characters in X.500 values are quoted automatically.
- The CSR and the private key are created by `certreq.exe`. Temporary request files are written to `%TEMP%` and removed afterwards.
- The tool does not send any data over the network.

## License

Freeware. The tool is free to use. You may share the unmodified software, but not sell it or change it. See [LICENSE](LICENSE) for the full terms. The software is provided without warranty.
