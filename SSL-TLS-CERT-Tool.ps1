<#
.SYNOPSIS
    GUI tool to create a SAN Certificate Signing Request (CSR) with mixed DNS / IP address
    Subject Alternative Names, install the signed certificate and export it as PFX.

.DESCRIPTION
    - Subject: CN, O, OU, L, S, C, E (empty fields are left out of the subject)
    - SAN list: DNS names and IPv4/IPv6 addresses (auto-detected, validated, comma/space separated input)
    - Key options: RSA 3072/4096, ECC P-384/P-521, hash algorithm, machine or user key store,
      exportable key, EKUs
    - Post-quantum (PQC) support:
      - ML-DSA-44/65/87 (FIPS 204) signing keys, signature-only (Key Usage: Digital Signature)
      - ML-KEM-512/768/1024 (FIPS 203) key-encapsulation keys (Key Usage: Key Encipherment); the
        CSR is unsigned, and no public CA issues ML-KEM certificates yet
      Requires a Windows build whose CNG library supports these algorithms. Most CAs and TLS
      clients do not accept PQC certificates yet.
    - Generates the CSR with certreq.exe, copy to clipboard / save to file
    - Installs the signed certificate (certreq -accept) and exports it as PFX

.NOTES
    Name    : SSL/TLS - CERT-Tool
    Version : 1.2
#>

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$AppName    = 'SSL/TLS - CERT-Tool'
$AppVersion = '1.2'
$AppAuthor  = 'Markus Jupe'
$AppTitle   = $AppName

# Generic logo, drawn at startup (see New-AppLogo)

# Generic logo: a padlock drawn at startup, so the script needs no embedded image
function New-AppLogo {
    $bmp = New-Object System.Drawing.Bitmap 256, 256
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.Clear([System.Drawing.Color]::Transparent)
    $blue  = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(36, 56, 127))
    $white = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
    $pen   = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), 22
    $g.FillRectangle($blue, 0, 0, 256, 256)
    $g.DrawArc($pen, 80, 40, 96, 110, 180, 180)
    $g.FillRectangle($white, 64, 95, 128, 110)
    $g.FillEllipse($blue, 114, 125, 28, 28)
    $g.FillRectangle($blue, 122, 145, 12, 30)
    $g.Dispose()
    return $bmp
}

#################
# Relaunch helpers
#################
# Compiled with PS2EXE the process itself is the program and $PSCommandPath is empty
$ProcessPath = (Get-Process -Id $PID).Path
$IsCompiled  = [System.IO.Path]::GetFileNameWithoutExtension($ProcessPath) -notin 'powershell', 'pwsh', 'powershell_ise'
$ProgramPath = if ($IsCompiled) { $ProcessPath } else { $PSCommandPath }

function Test-IsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Restart-Script([switch]$Elevated) {
    $programPath = $ProgramPath
    # Mapped network drives are not visible to an elevated process. Do not copy the program to a
    # user-writable temp folder and run that copy elevated; ask the user to start a local copy instead.
    if ($Elevated -and ($programPath.StartsWith('\\') -or ([System.IO.DriveInfo]::new([System.IO.Path]::GetPathRoot($programPath))).DriveType -eq 'Network')) {
        [System.Windows.Forms.MessageBox]::Show("Restarting elevated is not possible from a network location.`n`nCopy the program to a local folder and start it from there.", $AppTitle, 'OK', 'Warning') | Out-Null
        return
    }
    $params = if ($IsCompiled) {
        @{ FilePath = $programPath }
    } else {
        @{
            FilePath     = $ProcessPath
            ArgumentList = "-NoProfile -STA -ExecutionPolicy Bypass -File `"$programPath`""
        }
    }
    if ($Elevated) { $params['Verb'] = 'RunAs' }
    try {
        Start-Process @params -ErrorAction Stop
        exit
    } catch {
        [System.Windows.Forms.MessageBox]::Show("Restart failed: $($_.Exception.Message)", $AppTitle, 'OK', 'Error') | Out-Null
    }
}

# WinForms dialogs and the clipboard need a single-threaded apartment
if ($ProgramPath -and [System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    Restart-Script
}

$IsAdmin = Test-IsAdmin
if (-not $IsAdmin -and $ProgramPath) {
    $answer = [System.Windows.Forms.MessageBox]::Show(
        "Creating the key in the Local Computer store requires administrator privileges.`n`n" +
        "Yes = restart elevated`nNo = continue with the Current User store only",
        $AppTitle, 'YesNoCancel', 'Question')
    if ($answer -eq 'Yes') { Restart-Script -Elevated }
    if ($answer -eq 'Cancel') { exit }
}

############
# Validation
############
function Test-IpAddress([string]$Value) {
    $ip = $null
    if (-not [System.Net.IPAddress]::TryParse($Value, [ref]$ip)) { return $false }
    if ($ip.AddressFamily -eq 'InterNetwork') { return $Value -match '^\d{1,3}(\.\d{1,3}){3}$' }
    return $Value -match '^[0-9a-fA-F:.]+$'
}

function Test-DnsName([string]$Name) {
    $label = '[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?'
    return ($Name.Length -le 253) -and ($Name -match "^(\*\.)?($label\.)*$label$")
}

# X.500 values containing special characters must be quoted (quotes are doubled inside the INF)
function Format-RdnValue([string]$Value) {
    if ($Value -match '[,+=;<>#\\]') { return '""' + $Value + '""' }
    return $Value
}

#############
# GUI helpers
#############
function pt($x, $y) { New-Object System.Drawing.Point($x, $y) }
function sz($w, $h) { New-Object System.Drawing.Size($w, $h) }

function New-Control([string]$Type, [hashtable]$Props) {
    $control = New-Object "System.Windows.Forms.$Type"
    foreach ($key in $Props.Keys) { $control.$key = $Props[$key] }
    return $control
}

function Show-Message([string]$Text, [string]$Icon = 'Information', [string]$Buttons = 'OK') {
    [System.Windows.Forms.MessageBox]::Show($form, $Text, $AppTitle, $Buttons, $Icon)
}

function Set-Status([string]$Text) { $statusLabel.Text = $Text }

###############
# Corporate theme
###############
Add-Type -Namespace Win32 -Name Theme -MemberDefinition @'
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
'@

$Theme = @{
    Back           = [System.Drawing.Color]::FromArgb(238, 238, 238)
    Header         = [System.Drawing.Color]::White
    Input          = [System.Drawing.Color]::FromArgb(246, 246, 246)
    Accent         = [System.Drawing.Color]::FromArgb(36, 56, 127)
    Button         = [System.Drawing.Color]::FromArgb(36, 56, 127)
    ButtonHover    = [System.Drawing.Color]::FromArgb(36, 56, 127)
    ButtonDown     = [System.Drawing.Color]::FromArgb(36, 56, 127)
    ButtonDisabled = [System.Drawing.Color]::FromArgb(112, 111, 111)
    ButtonText     = [System.Drawing.Color]::White
    Border         = [System.Drawing.Color]::FromArgb(214, 214, 214)
    Text           = [System.Drawing.Color]::FromArgb(48, 48, 48)
    SubText        = [System.Drawing.Color]::FromArgb(87, 86, 86)
}

function Set-ButtonColor($Button) {
    $Button.BackColor = if ($Button.Enabled) { $Theme.Button } else { $Theme.ButtonDisabled }
}

function Set-Theme($Control) {
    $Control.ForeColor = $Theme.Text
    if ($Control -is [System.Windows.Forms.Form]) {
        $Control.BackColor = $Theme.Back
        # Blue title bar with white caption (Windows 11, ignored on older versions); COLORREF is 0x00BBGGRR
        $Control.Add_HandleCreated({
            $caption = [int]$Theme.Accent.R -bor ([int]$Theme.Accent.G -shl 8) -bor ([int]$Theme.Accent.B -shl 16)
            $white = 0xFFFFFF
            [void][Win32.Theme]::DwmSetWindowAttribute($this.Handle, 35, [ref]$caption, 4)
            [void][Win32.Theme]::DwmSetWindowAttribute($this.Handle, 36, [ref]$white, 4)
        })
    } elseif ($Control -is [System.Windows.Forms.TextBoxBase] -or $Control -is [System.Windows.Forms.ListBox]) {
        $Control.BackColor = $Theme.Input
        $Control.BorderStyle = 'FixedSingle'
    } elseif ($Control -is [System.Windows.Forms.ComboBox]) {
        $Control.BackColor = $Theme.Input
        $Control.FlatStyle = 'Flat'
    } elseif ($Control -is [System.Windows.Forms.Button]) {
        $Control.ForeColor = $Theme.ButtonText
        $Control.FlatStyle = 'Flat'
        $Control.FlatAppearance.BorderSize = 0
        $Control.FlatAppearance.MouseOverBackColor = $Theme.ButtonHover
        $Control.FlatAppearance.MouseDownBackColor = $Theme.ButtonDown
        $Control.Cursor = 'Hand'
        Set-ButtonColor $Control
        $Control.Add_EnabledChanged({ Set-ButtonColor $this })
    } elseif ($Control -is [System.Windows.Forms.GroupBox]) {
        $Control.FlatStyle = 'Flat'
        $Control.ForeColor = $Theme.Accent
    } elseif ($Control -is [System.Windows.Forms.CheckBox]) {
        $Control.FlatStyle = 'Flat'
    } elseif ($Control -is [System.Windows.Forms.StatusStrip]) {
        $Control.BackColor = $Theme.Accent
        $Control.ForeColor = $Theme.ButtonText
        $Control.SizingGrip = $false
    }
    foreach ($child in $Control.Controls) { Set-Theme $child }
}

#########
# Form
#########
$form = New-Control Form @{
    Text          = $AppTitle + $(if ($IsAdmin) { ' (Administrator)' } else { '' })
    ClientSize    = sz 900 736
    MinimumSize   = sz 916 775
    StartPosition = 'CenterScreen'
    Font          = New-Object System.Drawing.Font('Segoe UI', 9)
}
# The compiled EXE carries the app icon
if ($IsCompiled) { $form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon($ProcessPath) }

# Header with title, About button and logo
# Full form width up front, so the right-anchored logo keeps its position once the panel is docked
$pnlHeader = New-Control Panel @{ Size = sz 900 70; Dock = 'Top' }
$lblTitle = New-Control Label @{
    Text = $AppName; Location = pt 14 4; AutoSize = $true
    Font = New-Object System.Drawing.Font('Segoe UI Semibold', 15)
}
# Single info field with short help
$lblSubtitle = New-Control Label @{
    Text     = '1. Enter Subject and SANs   2. Generate CSR and submit it to your CA   3. Install signed cert   4. Export PFX'
    Location = pt 17 34; AutoSize = $true
}
$picLogo = New-Control PictureBox @{
    Image    = New-AppLogo
    SizeMode = 'Zoom'; Location = pt 780 7; Size = sz 110 56; Anchor = 'Top,Right'
}
$btnAbout = New-Control Button @{ Text = 'About'; Location = pt 700 20; Size = sz 65 26; Anchor = 'Top,Right' }
$pnlHeader.Controls.AddRange(@($lblTitle, $lblSubtitle, $btnAbout, $picLogo))
$pnlAccent = New-Control Panel @{ Dock = 'Top'; Height = 3 }

# Subject
$grpSubject = New-Control GroupBox @{ Text = 'Subject'; Location = pt 10 83; Size = sz 420 250 }
$subjectFields = @(
    @{ Key = 'CN'; Label = 'Common Name (CN) *' }
    @{ Key = 'O';  Label = 'Organisation (O)' }
    @{ Key = 'OU'; Label = 'Organisational Unit (OU)' }
    @{ Key = 'L';  Label = 'Locality / City (L)' }
    @{ Key = 'S';  Label = 'State (S)' }
    @{ Key = 'C';  Label = 'Country Code (C)' }
    @{ Key = 'E';  Label = 'E-Mail (E)' }
)
for ($i = 0; $i -lt $subjectFields.Count; $i++) {
    $y = 25 + $i * 31
    $grpSubject.Controls.Add((New-Control Label @{ Text = $subjectFields[$i].Label; Location = pt 10 ($y + 3); Size = sz 140 20 }))
    $subjectFields[$i].Box = New-Control TextBox @{ Location = pt 150 $y; Size = sz 255 23 }
    $grpSubject.Controls.Add($subjectFields[$i].Box)
}
$txtCN = $subjectFields[0].Box
$subjectFields[5].Box.MaxLength = 2
$subjectFields[5].Box.CharacterCasing = 'Upper'

# Subject Alternative Names
$grpSan = New-Control GroupBox @{ Text = 'Subject Alternative Names'; Location = pt 10 338; Size = sz 420 215 }
$cbSanType = New-Control ComboBox @{ Location = pt 10 24; Size = sz 70 23; DropDownStyle = 'DropDownList' }
[void]$cbSanType.Items.AddRange(@('Auto', 'DNS', 'IP'))
$cbSanType.SelectedIndex = 0
$txtSan = New-Control TextBox @{ Location = pt 85 24; Size = sz 235 23 }
$btnSanAdd = New-Control Button @{ Text = 'Add'; Location = pt 325 23; Size = sz 85 25 }
$lstSan = New-Control ListBox @{ Location = pt 10 55; Size = sz 310 125; SelectionMode = 'MultiExtended' }
$btnSanRemove = New-Control Button @{ Text = 'Remove'; Location = pt 325 55; Size = sz 85 25 }
$btnSanClear = New-Control Button @{ Text = 'Clear'; Location = pt 325 86; Size = sz 85 25 }
$chkCnSan = New-Control CheckBox @{ Text = 'Add Common Name as SAN (recommended)'; Location = pt 10 185; Size = sz 400 22; Checked = $true }
$grpSan.Controls.AddRange(@($cbSanType, $txtSan, $btnSanAdd, $lstSan, $btnSanRemove, $btnSanClear, $chkCnSan))

# Key options
$grpKey = New-Control GroupBox @{ Text = 'Key'; Location = pt 10 558; Size = sz 420 148 }
# ECC keys are used for ECDSA certificates (ECDHE_ECDSA cipher suites); RSA certificates work with ECDHE_RSA
# ML-DSA (FIPS 204) is a post-quantum signature algorithm. Weak options (RSA 2048, ECC P-256) are not offered.
$cbAlgorithm = New-Control ComboBox @{ Location = pt 100 22; Size = sz 120 23; DropDownStyle = 'DropDownList' }
[void]$cbAlgorithm.Items.AddRange(@('RSA', 'ECC (ECDSA)', 'ML-DSA (PQC)', 'ML-KEM (PQC)'))
$lblKeyLength = New-Control Label @{ Text = 'Key length'; Location = pt 235 25; Size = sz 70 20 }
$cbKeyLength = New-Control ComboBox @{ Location = pt 305 22; Size = sz 100 23; DropDownStyle = 'DropDownList' }
$cbHash = New-Control ComboBox @{ Location = pt 100 54; Size = sz 120 23; DropDownStyle = 'DropDownList' }
[void]$cbHash.Items.AddRange(@('sha256', 'sha384', 'sha512'))
$cbHash.SelectedIndex = 0
$chkExportable = New-Control CheckBox @{ Text = 'Exportable key'; Location = pt 235 55; Size = sz 170 22; Checked = $true }
$cbStore = New-Control ComboBox @{ Location = pt 100 86; Size = sz 120 23; DropDownStyle = 'DropDownList' }
[void]$cbStore.Items.AddRange(@('Local Computer', 'Current User'))
if ($IsAdmin) { $cbStore.SelectedIndex = 0 } else { $cbStore.SelectedIndex = 1; $cbStore.Enabled = $false }
$chkServerAuth = New-Control CheckBox @{ Text = 'Server Authentication'; Location = pt 10 117; Size = sz 160 22; Checked = $true }
$chkClientAuth = New-Control CheckBox @{ Text = 'Client Authentication'; Location = pt 180 117; Size = sz 160 22 }
$grpKey.Controls.AddRange(@(
    (New-Control Label @{ Text = 'Algorithm'; Location = pt 10 25; Size = sz 85 20 }), $cbAlgorithm,
    $lblKeyLength, $cbKeyLength,
    (New-Control Label @{ Text = 'Hash'; Location = pt 10 57; Size = sz 85 20 }), $cbHash, $chkExportable,
    (New-Control Label @{ Text = 'Key store'; Location = pt 10 89; Size = sz 85 20 }), $cbStore,
    $chkServerAuth, $chkClientAuth
))

function Test-IsEcc { $cbAlgorithm.SelectedIndex -eq 1 }
function Test-IsMlDsa { $cbAlgorithm.SelectedIndex -eq 2 }
function Test-IsMlKem { $cbAlgorithm.SelectedIndex -eq 3 }
# Both post-quantum types: fixed parameter set, no hash algorithm, no KeyLength in the INF
function Test-IsPqc { (Test-IsMlDsa) -or (Test-IsMlKem) }

# RSA: key length in bits, ECC: named curve, ML-DSA / ML-KEM: parameter set
$cbAlgorithm.Add_SelectedIndexChanged({
    $cbKeyLength.Items.Clear()
    if (Test-IsEcc) {
        $lblKeyLength.Text = 'Curve'
        [void]$cbKeyLength.Items.AddRange(@('P-384', 'P-521'))
    } elseif (Test-IsMlDsa) {
        $lblKeyLength.Text = 'Variant'
        [void]$cbKeyLength.Items.AddRange(@('ML-DSA-44', 'ML-DSA-65', 'ML-DSA-87'))
        Set-Status 'ML-DSA is for signatures only (Digital Signature). It cannot encrypt or key-exchange. It needs Windows CNG support and a CA that issues ML-DSA certificates. Most TLS clients do not accept ML-DSA server certificates yet.'
    } elseif (Test-IsMlKem) {
        $lblKeyLength.Text = 'Variant'
        [void]$cbKeyLength.Items.AddRange(@('ML-KEM-512', 'ML-KEM-768', 'ML-KEM-1024'))
        Set-Status 'ML-KEM is for key exchange (Key Encipherment), not signing. The CSR is unsigned because a KEM cannot sign. No public CA or AD CS issues ML-KEM certificates yet, so most CAs will reject this request.'
    } else {
        $lblKeyLength.Text = 'Key length'
        [void]$cbKeyLength.Items.AddRange(@('3072', '4096'))
    }
    $cbKeyLength.SelectedIndex = if (Test-IsPqc) { 1 } else { 0 }
    # Post-quantum types have no separate hash algorithm in the request
    $cbHash.Enabled = -not (Test-IsPqc)
})
# Match the hash strength to the curve (P-384/sha384, P-521/sha512)
$cbKeyLength.Add_SelectedIndexChanged({ if (Test-IsEcc) { $cbHash.SelectedIndex = $cbKeyLength.SelectedIndex + 1 } })
$cbAlgorithm.SelectedIndex = 0

# Actions and output
$pnlButtons = New-Control FlowLayoutPanel @{ Location = pt 445 87; Size = sz 445 70; Anchor = 'Top,Left,Right' }
$btnGenerate = New-Control Button @{ Text = 'Generate CSR'; Size = sz 140 28 }
$btnPreview  = New-Control Button @{ Text = 'Preview INF'; Size = sz 140 28 }
$btnCopy     = New-Control Button @{ Text = 'Copy CSR'; Size = sz 140 28; Enabled = $false }
$btnSave     = New-Control Button @{ Text = 'Save CSR...'; Size = sz 140 28; Enabled = $false }
$btnInstall  = New-Control Button @{ Text = 'Install signed cert...'; Size = sz 140 28 }
$btnExport   = New-Control Button @{ Text = 'Export PFX...'; Size = sz 140 28 }
$pnlButtons.Controls.AddRange(@($btnGenerate, $btnPreview, $btnCopy, $btnSave, $btnInstall, $btnExport))

$lblOutput = New-Control Label @{ Text = 'Output'; Location = pt 445 161; Size = sz 445 20 }
$txtOutput = New-Control TextBox @{
    Location   = pt 445 181
    Size       = sz 445 525
    Multiline  = $true
    ReadOnly   = $true
    ScrollBars = 'Both'
    WordWrap   = $false
    Font       = New-Object System.Drawing.Font('Consolas', 9)
    Anchor     = 'Top,Bottom,Left,Right'
}

$statusStrip = New-Object System.Windows.Forms.StatusStrip
$statusLabel = New-Object System.Windows.Forms.ToolStripStatusLabel
$statusLabel.Text = 'Ready'
[void]$statusStrip.Items.Add($statusLabel)

# Docked panels: the last one added is docked first, so the header ends up above the accent line
$form.Controls.AddRange(@($grpSubject, $grpSan, $grpKey, $pnlButtons, $lblOutput, $txtOutput, $statusStrip, $pnlAccent, $pnlHeader))
Set-Theme $form
$pnlHeader.BackColor = $Theme.Header
$pnlAccent.BackColor = $Theme.Accent
$lblTitle.ForeColor = $Theme.Accent
$lblSubtitle.ForeColor = $Theme.SubText

#########
# State
#########
$script:Csr = $null
$script:LastThumbprint = $null

function Show-About {
    $dlg = New-Control Form @{
        Text = "About $AppName"; ClientSize = sz 360 190; FormBorderStyle = 'FixedDialog'
        StartPosition = 'CenterParent'; MaximizeBox = $false; MinimizeBox = $false; Font = $form.Font
    }
    $title = New-Control Label @{
        Text = $AppName; Location = pt 22 22; AutoSize = $true
        Font = New-Object System.Drawing.Font('Segoe UI Semibold', 14)
    }
    $details = New-Control Label @{
        Text = "Version $AppVersion`r`nAuthor: $AppAuthor`r`nCreate SAN certificate signing requests, install certificates, and export PFX files."
        Location = pt 24 61; Size = sz 315 68
    }
    $close = New-Control Button @{
        Text = 'Close'; Location = pt 260 145; Size = sz 80 28; DialogResult = 'OK'
    }
    $dlg.Controls.AddRange(@($title, $details, $close))
    $dlg.AcceptButton = $close
    $dlg.Icon = $form.Icon
    Set-Theme $dlg
    [void]$dlg.ShowDialog($form)
    $dlg.Dispose()
}

function Get-StoreLocation {
    if ($cbStore.SelectedIndex -eq 0) { 'LocalMachine' } else { 'CurrentUser' }
}

###########
# SAN logic
###########
function Add-SanEntries([string]$Text, [string]$Type) {
    $invalid = @()
    foreach ($value in ($Text -split '[,;\s]+' | Where-Object { $_ })) {
        $t = $Type
        if ($t -eq 'Auto') {
            if (Test-IpAddress $value) { $t = 'IP' } elseif ($value -notmatch '^[\d.]+$') { $t = 'DNS' } else { $t = '' }
        }
        $valid = ($t -eq 'IP' -and (Test-IpAddress $value)) -or ($t -eq 'DNS' -and (Test-DnsName $value))
        if (-not $valid) { $invalid += $value; continue }
        $item = "${t}: $($value.ToLower())"
        if (-not $lstSan.Items.Contains($item)) { [void]$lstSan.Items.Add($item) }
    }
    return $invalid
}

function Invoke-SanAdd {
    $invalid = @(Add-SanEntries $txtSan.Text $cbSanType.SelectedItem)
    if ($invalid.Count) {
        $txtSan.Text = $invalid -join ', '
        Show-Message "Invalid $($cbSanType.SelectedItem) entries:`n$($invalid -join "`n")" 'Warning' | Out-Null
    } else {
        $txtSan.Clear()
    }
    $txtSan.Focus()
}

function Get-SanEntries {
    $entries = New-Object System.Collections.Generic.List[string]
    $cn = $txtCN.Text.Trim().ToLower()
    if ($chkCnSan.Checked -and $cn) {
        if (Test-IpAddress $cn) { $entries.Add("ipaddress=$cn") }
        elseif (Test-DnsName $cn) { $entries.Add("dns=$cn") }
    }
    foreach ($item in $lstSan.Items) {
        $type, $value = $item -split ': ', 2
        $entry = if ($type -eq 'IP') { "ipaddress=$value" } else { "dns=$value" }
        if (-not $entries.Contains($entry)) { $entries.Add($entry) }
    }
    return , $entries
}

###########
# INF / CSR
###########
function New-InfContent {
    $errors = @()
    $subject = @()
    foreach ($field in $subjectFields) {
        $value = $field.Box.Text.Trim()
        if (-not $value) { continue }
        if ($value.Contains('"')) { $errors += "$($field.Label): double quotes are not allowed." }
        # Control characters (e.g. a pasted line break) would break the INF structure
        if ($value -match '[\x00-\x1F\x7F]') { $errors += "$($field.Label): control characters are not allowed." }
        $subject += "$($field.Key)=$(Format-RdnValue $value)"
    }
    if (-not $txtCN.Text.Trim()) { $errors += 'Common Name (CN) is required.' }
    $country = $subjectFields[5].Box.Text.Trim()
    if ($country -and $country -notmatch '^[A-Z]{2}$') { $errors += 'Country Code must be a 2-letter ISO code (e.g. DE).' }
    if ($errors) { return @{ Errors = $errors } }

    $lines = @(
        '[Version]'
        'Signature="$Windows NT$"'
        ''
        '[NewRequest]'
        "Subject = `"$($subject -join ',')`""
    )
    if (Test-IsPqc) {
        # ML-DSA is signature-only: Digital Signature only, never Key Encipherment or Key Agreement
        # (Microsoft AD CS templates reject those for ML-DSA). No KeyLength and no HashAlgorithm:
        # certreq rejects a zero length and ML-DSA has a fixed hash.
        # ML-KEM is key encapsulation: Key Encipherment (0x20), no signature
        $keyUsage = if (Test-IsMlKem) { 'KeyUsage = 0x20 ; Key Encipherment (KEM key)' } else { 'KeyUsage = 0x80 ; Digital Signature (signature-only algorithm)' }
        $lines += @(
            "KeyAlgorithm = $($cbKeyLength.SelectedItem)"
            $keyUsage
            'ProviderName = "Microsoft Software Key Storage Provider"'
        )
    } elseif (Test-IsEcc) {
        $curve = $cbKeyLength.SelectedItem -replace '\D'
        $lines += @(
            "KeyAlgorithm = ECDSA_P$curve"
            "KeyLength = $curve"
            'KeyUsage = 0x80 ; Digital Signature'
            'ProviderName = "Microsoft Software Key Storage Provider"'
        )
    } else {
        $lines += @(
            "KeyLength = $($cbKeyLength.SelectedItem)"
            'KeySpec = 1'
            'KeyUsage = 0xA0 ; Digital Signature, Key Encipherment'
            'ProviderName = "Microsoft RSA SChannel Cryptographic Provider"'
            'ProviderType = 12'
        )
    }
    $lines += @(
        "Exportable = $(if ($chkExportable.Checked) { 'TRUE' } else { 'FALSE' })"
        "MachineKeySet = $(if ((Get-StoreLocation) -eq 'LocalMachine') { 'TRUE' } else { 'FALSE' })"
        'SMIME = FALSE'
        'PrivateKeyArchive = FALSE'
        'UserProtected = FALSE'
        'UseExistingKeySet = FALSE'
        'RequestType = PKCS10'
    )
    if (-not (Test-IsPqc)) { $lines += "HashAlgorithm = $($cbHash.SelectedItem)" }

    if ($chkServerAuth.Checked -or $chkClientAuth.Checked) {
        $lines += '', '[EnhancedKeyUsageExtension]'
        if ($chkServerAuth.Checked) { $lines += 'OID=1.3.6.1.5.5.7.3.1 ; Server Authentication' }
        if ($chkClientAuth.Checked) { $lines += 'OID=1.3.6.1.5.5.7.3.2 ; Client Authentication' }
    }

    $sans = Get-SanEntries
    if ($sans.Count) {
        $lines += '', '[Extensions]', '2.5.29.17 = "{text}"'
        foreach ($san in $sans) { $lines += "_continue_ = `"$san&`"" }
    }

    return @{ Errors = @(); Inf = ($lines -join "`r`n"); SanCount = $sans.Count }
}

function Invoke-GenerateCsr {
    $result = New-InfContent
    if ($result.Errors) { Show-Message ($result.Errors -join "`n") 'Warning' | Out-Null; return }
    if ($result.SanCount -eq 0 -and (Show-Message "No Subject Alternative Names defined. Modern browsers reject certificates without SAN.`n`nContinue anyway?" 'Warning' 'YesNo') -ne 'Yes') { return }

    $basePath = Join-Path $env:TEMP "$([guid]::NewGuid())-settings"
    $infPath = "$basePath.inf"
    $reqPath = "$basePath.req"
    $form.Cursor = 'WaitCursor'
    Set-Status 'Generating key pair and CSR...'
    try {
        # Unicode keeps non-ASCII characters (e.g. umlauts) intact for certreq
        Set-Content -Path $infPath -Value $result.Inf -Encoding Unicode
        $output = & certreq.exe -new -q $infPath $reqPath 2>&1
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $reqPath)) {
            Set-Status 'CSR generation failed'
            Show-Message "certreq failed (exit code $LASTEXITCODE):`n`n$($output -join "`n")" 'Error' | Out-Null
            return
        }
        $script:Csr = (Get-Content $reqPath -Raw).Trim()
        $txtOutput.Text = $script:Csr
        $lblOutput.Text = "Output - CSR for $($txtCN.Text.Trim())"
        $btnCopy.Enabled = $true
        $btnSave.Enabled = $true
        Set-Status "CSR generated ($($result.SanCount) SAN). Private key is pending in the $(Get-StoreLocation) store until the signed certificate is installed."
    } finally {
        Remove-Item $infPath, $reqPath -ErrorAction SilentlyContinue
        $form.Cursor = 'Default'
    }
}

######################
# Install / Export PFX
######################
function Read-PfxPassword {
    $dlg = New-Control Form @{
        Text = 'PFX password'; ClientSize = sz 300 135; FormBorderStyle = 'FixedDialog'
        StartPosition = 'CenterParent'; MaximizeBox = $false; MinimizeBox = $false; Font = $form.Font
    }
    $pw1 = New-Control TextBox @{ Location = pt 120 15; Size = sz 165 23; UseSystemPasswordChar = $true }
    $pw2 = New-Control TextBox @{ Location = pt 120 47; Size = sz 165 23; UseSystemPasswordChar = $true }
    $ok = New-Control Button @{ Text = 'OK'; Location = pt 120 90; Size = sz 80 28 }
    $cancel = New-Control Button @{ Text = 'Cancel'; Location = pt 205 90; Size = sz 80 28; DialogResult = 'Cancel' }
    $ok.Add_Click({
        if (-not $pw1.Text) { [System.Windows.Forms.MessageBox]::Show($dlg, 'Password must not be empty.', $AppTitle) | Out-Null }
        elseif ($pw1.Text -cne $pw2.Text) { [System.Windows.Forms.MessageBox]::Show($dlg, 'Passwords do not match.', $AppTitle) | Out-Null }
        else { $dlg.DialogResult = 'OK' }
    })
    $dlg.Controls.AddRange(@(
        (New-Control Label @{ Text = 'Password'; Location = pt 12 18; Size = sz 100 20 }), $pw1,
        (New-Control Label @{ Text = 'Confirm'; Location = pt 12 50; Size = sz 100 20 }), $pw2,
        $ok, $cancel
    ))
    $dlg.AcceptButton = $ok
    $dlg.CancelButton = $cancel
    $dlg.Icon = $form.Icon
    Set-Theme $dlg
    $password = $null
    if ($dlg.ShowDialog($form) -eq 'OK') {
        $password = New-Object System.Security.SecureString
        foreach ($char in $pw1.Text.ToCharArray()) { $password.AppendChar($char) }
        $password.MakeReadOnly()
    }
    # Do not leave the password in the text boxes
    $pw1.Text = ''
    $pw2.Text = ''
    $dlg.Dispose()
    return $password
}

function Invoke-InstallCertificate {
    $ofd = New-Control OpenFileDialog @{
        Title  = 'Select the signed certificate from your CA'
        Filter = 'Certificate files (*.cer;*.crt;*.pem;*.p7b)|*.cer;*.crt;*.pem;*.p7b|All files (*.*)|*.*'
    }
    if ($ofd.ShowDialog($form) -ne 'OK') { return }

    $location = Get-StoreLocation
    $storeArg = if ($location -eq 'LocalMachine') { '-machine' } else { '-user' }
    $form.Cursor = 'WaitCursor'
    try {
        $output = & certreq.exe -accept $storeArg -q $ofd.FileName 2>&1
        if ($LASTEXITCODE -ne 0) {
            Show-Message "certreq -accept failed (exit code $LASTEXITCODE):`n`n$($output -join "`n")`n`nThe certificate must be installed on the same machine and store where the CSR was generated." 'Error' | Out-Null
            return
        }

        # Find the installed certificate that is now paired with the private key
        $collection = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2Collection
        $importError = $null
        try { $collection.Import($ofd.FileName) } catch { $importError = $_.Exception.Message }
        $installed = $collection |
            ForEach-Object { Get-Item "Cert:\$location\My\$($_.Thumbprint)" -ErrorAction SilentlyContinue } |
            Where-Object HasPrivateKey | Select-Object -First 1

        if ($installed) {
            $script:LastThumbprint = $installed.Thumbprint
            $txtOutput.Text = ($installed | Format-List Subject, @{ n = 'SAN'; e = { ($_.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.17' }).Format($false) } }, Issuer, Thumbprint, NotBefore, NotAfter, HasPrivateKey | Out-String).Trim()
            $lblOutput.Text = 'Output - installed certificate'
            Set-Status "Certificate installed in Cert:\$location\My ($($installed.Thumbprint))"
        } else {
            $txtOutput.Text = ($output -join "`r`n")
            $status = 'Certificate accepted'
            if ($importError) { $status += " (file could not be read for display: $importError)" }
            Set-Status $status
        }
    } finally {
        $form.Cursor = 'Default'
    }
}

function Invoke-ExportPfx {
    $location = Get-StoreLocation
    $cert = $null
    if ($script:LastThumbprint) { $cert = Get-Item "Cert:\$location\My\$($script:LastThumbprint)" -ErrorAction SilentlyContinue }
    if (-not $cert) {
        $cn = $txtCN.Text.Trim()
        if (-not $cn) { Show-Message 'Enter the Common Name of the certificate to export, or install a signed certificate first.' 'Warning' | Out-Null; return }
        $cert = Get-ChildItem "Cert:\$location\My" |
            Where-Object { $_.HasPrivateKey -and $_.Subject -match "(^|, )CN=$([regex]::Escape($cn))(,|$)" } |
            Sort-Object NotBefore -Descending | Select-Object -First 1
        if (-not $cert) { Show-Message "No certificate with a private key and CN=$cn found in Cert:\$location\My." 'Warning' | Out-Null; return }
        $confirm = Show-Message "Export this certificate?`n`nSubject: $($cert.Subject)`nThumbprint: $($cert.Thumbprint)`nValid until: $($cert.NotAfter)" 'Question' 'YesNo'
        if ($confirm -ne 'Yes') { return }
    }

    $password = Read-PfxPassword
    if (-not $password) { return }

    $sfd = New-Control SaveFileDialog @{
        Title    = 'Save PFX'
        Filter   = 'PFX file (*.pfx)|*.pfx'
        FileName = (($cert.GetNameInfo('SimpleName', $false)) -replace '[\\/:*?"<>|]', '_') + '.pfx'
    }
    if ($sfd.ShowDialog($form) -ne 'OK') { return }

    try {
        # Includes the issuing CA chain when available
        Export-PfxCertificate -Cert $cert -FilePath $sfd.FileName -Password $password -ChainOption BuildChain -ErrorAction Stop | Out-Null
        Set-Status "PFX exported to $($sfd.FileName)"
        Show-Message "PFX exported to:`n$($sfd.FileName)" | Out-Null
    } catch {
        Show-Message "Export failed: $($_.Exception.Message)`n`nIs the private key exportable?" 'Error' | Out-Null
    }
}

########
# Events
########
$btnSanAdd.Add_Click({ Invoke-SanAdd })
$txtSan.Add_KeyDown({ if ($_.KeyCode -eq 'Enter') { $_.SuppressKeyPress = $true; Invoke-SanAdd } })
$btnSanRemove.Add_Click({ @($lstSan.SelectedItems) | ForEach-Object { $lstSan.Items.Remove($_) } })
$lstSan.Add_KeyDown({ if ($_.KeyCode -eq 'Delete') { @($lstSan.SelectedItems) | ForEach-Object { $lstSan.Items.Remove($_) } } })
$btnSanClear.Add_Click({ $lstSan.Items.Clear() })

$btnGenerate.Add_Click({ Invoke-GenerateCsr })
$btnAbout.Add_Click({ Show-About })
$btnPreview.Add_Click({
    $result = New-InfContent
    if ($result.Errors) { Show-Message ($result.Errors -join "`n") 'Warning' | Out-Null; return }
    $txtOutput.Text = $result.Inf
    $lblOutput.Text = 'Output - certreq INF (preview)'
})
$btnCopy.Add_Click({
    [System.Windows.Forms.Clipboard]::SetText($script:Csr)
    Set-Status 'CSR copied to clipboard'
})
$btnSave.Add_Click({
    $sfd = New-Control SaveFileDialog @{
        Title    = 'Save CSR'
        Filter   = 'Certificate request (*.req;*.csr)|*.req;*.csr|All files (*.*)|*.*'
        FileName = ($txtCN.Text.Trim() -replace '[\\/:*?"<>|]', '_') + '.req'
    }
    if ($sfd.ShowDialog($form) -eq 'OK') {
        Set-Content -Path $sfd.FileName -Value $script:Csr -Encoding Ascii
        Set-Status "CSR saved to $($sfd.FileName)"
    }
})
$btnInstall.Add_Click({ Invoke-InstallCertificate })
$btnExport.Add_Click({ Invoke-ExportPfx })

$form.Add_Shown({ $txtCN.Focus() })
[void]$form.ShowDialog()
$form.Dispose()
