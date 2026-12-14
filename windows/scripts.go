//go:build windows

package main

// Reads the current state. Runs as the normal user (no elevation).
// Every value is defensive: a failing cmdlet leaves a neutral default.
const statusScript = `
$ErrorActionPreference = 'SilentlyContinue'
$r = [ordered]@{}

$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$r.edition = [string]$cv.EditionID
$r.product = [string]$cv.ProductName
$r.build = [int]$cv.CurrentBuild
$r.displayVersion = [string]$cv.DisplayVersion
if ($r.build -ge 22000) { $r.product = $r.product -replace 'Windows 10', 'Windows 11' }
$r.homeEdition = @('Core','CoreN','CoreSingleLanguage','CoreCountrySpecific') -contains $r.edition

$tsKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
$ts = Get-ItemProperty $tsKey
$r.rdpEnabled = ($ts.fDenyTSConnections -eq 0)
$rt = Get-ItemProperty "$tsKey\WinStations\RDP-Tcp"
$r.port = 3389
if ($rt.PortNumber) { $r.port = [int]$rt.PortNumber }
$r.nla = ($rt.UserAuthentication -eq 1)

$pol = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
$r.policyDeny = -1
$r.policyNla = -1
if ($pol) {
  $names = $pol.PSObject.Properties.Name
  if ($names -contains 'fDenyTSConnections') { $r.policyDeny = [int]$pol.fDenyTSConnections }
  if ($names -contains 'UserAuthentication') { $r.policyNla = [int]$pol.UserAuthentication }
}

$svc = Get-Service -Name TermService
$r.service = ''
if ($svc) { $r.service = [string]$svc.Status }
$r.listening = @(Get-NetTCPConnection -State Listen -LocalPort $r.port).Count -gt 0

$def = Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object RouteMetric | Select-Object -First 1
$r.fwOn = @(Get-NetFirewallProfile | Where-Object { [string]$_.Enabled -eq 'True' }).Count -gt 0
$fw = @(Get-NetFirewallRule -Group '@FirewallAPI.dll,-28752' | Where-Object { [string]$_.Direction -eq 'Inbound' })
$r.fwKnown = $fw.Count -gt 0
$p = $r.port
$on = @($fw | Where-Object { [string]$_.Enabled -eq 'True' })
if ($p -ne 3389) { $on = @(Get-NetFirewallRule -Group 'MacRDP Host' | Where-Object { [string]$_.Enabled -eq 'True' -and $_.DisplayName -like "* $p" }) }
$r.fwAllowed = @($on | Where-Object { [string]$_.Profile -match 'Any|Private|Domain' }).Count -gt 0
$r.fwPublic = @($on | Where-Object { [string]$_.Profile -match 'Any|Public' }).Count -gt 0

$r.user = [string]$env:USERNAME
$r.domain = [string]$env:USERDOMAIN
$r.computer = [string]$env:COMPUTERNAME
$g = (whoami /groups /fo csv) -join "` + "`" + `n"
$r.isAdmin = [bool]($g -match 'S-1-5-32-544')
$r.inRdpGroup = [bool]($g -match 'S-1-5-32-555')
if (-not $r.inRdpGroup) {
  $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  $r.inRdpGroup = @(Get-LocalGroupMember -SID 'S-1-5-32-555' | Where-Object { $_.SID.Value -eq $me }).Count -gt 0
}
$lu = Get-LocalUser -Name $env:USERNAME
$r.msAccount = [bool]($lu -and ([string]$lu.PrincipalSource -eq 'MicrosoftAccount'))
$r.azureAD = ($r.domain -eq 'AzureAD')
$r.msEmail = ''
if ($r.msAccount) {
  $k = Get-ChildItem 'HKCU:\Software\Microsoft\IdentityCRL\UserExtendedProperties' | Select-Object -First 1
  if ($k) { $r.msEmail = [string]$k.PSChildName }
}
$pl = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\PasswordLess\Device'
$r.passwordless = ($pl.DevicePasswordLessBuildVersion -eq 2)

$r.sleepAC = -1
$q = (powercfg /query SCHEME_CURRENT SUB_SLEEP STANDBYIDLE) -join "` + "`" + `n"
$hx = [regex]::Matches($q, '0x[0-9a-fA-F]{8}')
if ($hx.Count -ge 2) { $r.sleepAC = [Convert]::ToInt64($hx[$hx.Count - 2].Value.Substring(2), 16) }
$r.hasBattery = @(Get-CimInstance -ClassName Win32_Battery).Count -gt 0

$r.ips = @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | ForEach-Object {
  [ordered]@{ ip = [string]$_.IPAddress; iface = [string]$_.InterfaceAlias; primary = [bool]($def -and $_.InterfaceIndex -eq $def.InterfaceIndex) }
})
$r.networks = @(Get-NetConnectionProfile | ForEach-Object {
  [ordered]@{ name = [string]$_.Name; iface = [string]$_.InterfaceAlias; category = [string]$_.NetworkCategory }
})

$r.primaryNet = $null
if ($def) {
  $pn = Get-NetConnectionProfile -InterfaceIndex $def.InterfaceIndex | Select-Object -First 1
  if ($pn) { $r.primaryNet = [ordered]@{ name = [string]$pn.Name; iface = [string]$pn.InterfaceAlias; category = [string]$pn.NetworkCategory } }
}

$cf = Get-Service -Name cloudflared
$r.cloudflared = ''
if ($cf) { $r.cloudflared = [string]$cf.Status }

Save-Result $r
`

// Changes settings. Runs elevated (UAC). $Do = comma separated steps,
// $Port = new port for the "port" step, $TU = DOMAIN\user who started the app.
const actionScript = `
$ErrorActionPreference = 'Stop'
$steps = New-Object System.Collections.ArrayList
function Step([string]$name, [scriptblock]$body) {
  try { & $body | Out-Null; [void]$steps.Add([ordered]@{ step = $name; ok = $true }) }
  catch { [void]$steps.Add([ordered]@{ step = $name; ok = $false; error = [string]$_.Exception.Message }) }
}
function Set-Dword($path, $name, $value) {
  if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
  New-ItemProperty -Path $path -Name $name -Value $value -PropertyType DWord -Force | Out-Null
}
$tsKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
$rdpKey = "$tsKey\WinStations\RDP-Tcp"
$rdpGroup = '@FirewallAPI.dll,-28752'
$list = $Do -split ','

function Get-RdpPort {
  $v = (Get-ItemProperty $rdpKey).PortNumber
  if ($v) { [int]$v } else { 3389 }
}
function Remove-OwnRules {
  Get-NetFirewallRule -Group 'MacRDP Host' -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
}
function Set-RdpFirewall {
  $p = Get-RdpPort
  Remove-OwnRules
  # Private and domain networks only, never public ones.
  if ($p -eq 3389) {
    Get-NetFirewallRule -Group $rdpGroup | Where-Object { [string]$_.Direction -eq 'Inbound' } | Set-NetFirewallRule -Profile Domain,Private -Enabled True
  } else {
    Disable-NetFirewallRule -Group $rdpGroup -ErrorAction SilentlyContinue
    New-NetFirewallRule -DisplayName "MacRDP Host - RDP TCP $p" -Group 'MacRDP Host' -Direction Inbound -Protocol TCP -LocalPort $p -Action Allow -Profile Domain,Private | Out-Null
    New-NetFirewallRule -DisplayName "MacRDP Host - RDP UDP $p" -Group 'MacRDP Host' -Direction Inbound -Protocol UDP -LocalPort $p -Action Allow -Profile Domain,Private | Out-Null
  }
}

if ($list -contains 'rdp') {
  Step 'rdp' {
    $done = $false
    try {
      $ts = Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName Win32_TerminalServiceSetting
      $res = Invoke-CimMethod -InputObject $ts -MethodName SetAllowTSConnections -Arguments @{ AllowTSConnections = [uint32]1; ModifyFirewallException = [uint32]0 }
      if ($res.ReturnValue -eq 0) { $done = $true }
    } catch { }
    Set-Dword $tsKey 'fDenyTSConnections' 0
  }
}
if ($list -contains 'nla') { Step 'nla' { Set-Dword $rdpKey 'UserAuthentication' 1 } }
if ($list -contains 'fw') { Step 'fw' { Set-RdpFirewall } }
if ($list -contains 'svc') {
  Step 'svc' {
    $s = Get-Service -Name TermService
    if ([string]$s.StartType -eq 'Disabled') { Set-Service -Name TermService -StartupType Manual }
    if ([string]$s.Status -ne 'Running') { Start-Service -Name TermService }
  }
}
if ($list -contains 'sleep') {
  Step 'sleep' {
    powercfg /change standby-timeout-ac 0
    if ($LASTEXITCODE -ne 0) { throw "powercfg standby $LASTEXITCODE" }
    powercfg /change hibernate-timeout-ac 0
    if ($LASTEXITCODE -ne 0) { throw "powercfg hibernate $LASTEXITCODE" }
  }
}
if ($list -contains 'passwordless') {
  Step 'passwordless' { Set-Dword 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\PasswordLess\Device' 'DevicePasswordLessBuildVersion' 0 }
}
if ($list -contains 'adduser') {
  Step 'adduser' {
    try { Add-LocalGroupMember -SID 'S-1-5-32-555' -Member $TU }
    catch { if ([string]$_.FullyQualifiedErrorId -notlike '*MemberExists*') { throw } }
  }
}
if ($list -contains 'private') {
  Step 'private' {
    $def = Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object RouteMetric | Select-Object -First 1
    if (-not $def) { throw 'no network' }
    Set-NetConnectionProfile -InterfaceIndex $def.InterfaceIndex -NetworkCategory Private
  }
}
if ($list -contains 'port') {
  Step 'port' {
    Set-Dword $rdpKey 'PortNumber' ([int]$Port)
    Set-RdpFirewall
    Restart-Service -Name TermService -Force
  }
}
if ($list -contains 'off') {
  Step 'off' {
    Set-Dword $tsKey 'fDenyTSConnections' 1
    Disable-NetFirewallRule -Group $rdpGroup -ErrorAction SilentlyContinue
    Remove-OwnRules
  }
}

Save-Result ([ordered]@{ steps = @($steps) })
`
