param([string]$GamePath,[switch]$Silent,[string]$StatusPath,[string]$PackagePath)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$script:Stage = 'inicio'
$script:LogPath = if ($StatusPath) { Join-Path (Split-Path -Parent $StatusPath) 'install-debug.log' } else { Join-Path $env:TEMP 'KAPIBARA-telemetry-install.log' }
function Write-Log([string]$Message) { try { Add-Content -LiteralPath $script:LogPath -Value ("[{0}] [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$script:Stage,$Message) -Encoding UTF8 } catch {} }
function Write-InstallStatus([bool]$Ok,[string]$Message,[string]$DllPath='',[string]$Details='') {
  if ([string]::IsNullOrWhiteSpace($StatusPath)) { return }
  try { $folder=Split-Path -Parent $StatusPath; if($folder){New-Item -ItemType Directory -Force -Path $folder|Out-Null}; @{ok=$Ok;pending=$false;message=$Message;details=$Details;stage=$script:Stage;logPath=$script:LogPath;dllPath=$DllPath;completedAt=(Get-Date).ToString('o')}|ConvertTo-Json -Compress|Set-Content -LiteralPath $StatusPath -Encoding UTF8 } catch { Write-Log $_.Exception.Message }
}
try {
  $script:Stage='validando ETS2'; Write-Log 'Comienza instalación del motor ETS2LA.'
  if([string]::IsNullOrWhiteSpace($GamePath)){throw 'No se recibió la carpeta de ETS2.'}
  $GamePath=$GamePath.Trim().Trim([char]34)
  if(-not(Test-Path -LiteralPath (Join-Path $GamePath 'bin\win_x64\eurotrucks2.exe'))){throw "No encuentro ETS2 en $GamePath"}
  # Descargar y validar el paquete ANTES de solicitar elevación. El proceso elevado
  # recibe el ZIP local y no vuelve a conectarse a GitHub.
  $url='https://github.com/transportekapibara-lab/Version-Kap-APP-final/releases/download/kapibara-ets2la-engine-v1.1.2/kapibara-ets2la-engine.zip'
  if([string]::IsNullOrWhiteSpace($PackagePath)){
    $script:Stage='descargando motor ETS2LA'
    $temp=Join-Path $env:TEMP ('KAPIBARA-ETS2LA-'+[guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force $temp|Out-Null
    $zip=Join-Path $temp 'engine.zip'
    Write-Log "Descargando motor antes de solicitar permisos. URL: $url"
    $downloaded=$false
    $curl=Get-Command 'curl.exe' -ErrorAction SilentlyContinue
    if($curl){
      & $curl.Source --fail --location --retry 3 --retry-delay 2 --connect-timeout 30 --user-agent 'KAPIBARA-Ceibo-Live' --output $zip $url
      $curlCode=$LASTEXITCODE
      if($curlCode -eq 0 -and (Test-Path -LiteralPath $zip)){$downloaded=$true}
      else { Write-Log "curl.exe no pudo descargar el motor. Código: $curlCode"; Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue }
    }
    if(-not $downloaded){
      try {
        Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing -Headers @{ 'User-Agent'='KAPIBARA-Ceibo-Live' }
        $downloaded=Test-Path -LiteralPath $zip
      } catch {
        $httpStatus='sin código HTTP'
        if($_.Exception.Response -and $_.Exception.Response.StatusCode){$httpStatus=[string][int]$_.Exception.Response.StatusCode}
        throw "No se pudo descargar el motor desde GitHub ($httpStatus). URL: $url. Detalle: $($_.Exception.Message)"
      }
    }
    if(-not $downloaded -or -not(Test-Path -LiteralPath $zip)){throw "GitHub no entregó el archivo del motor. URL: $url"}
  } else {
    $zip=[System.IO.Path]::GetFullPath($PackagePath)
    if(-not(Test-Path -LiteralPath $zip -PathType Leaf)){throw "No se encontró el paquete descargado antes de elevar permisos: $zip"}
    $temp=Split-Path -Parent $zip
    Write-Log "Usando paquete local descargado antes de elevar permisos: $zip"
  }

  $downloadSize=(Get-Item -LiteralPath $zip).Length
  Write-Log "Paquete recibido. Tamaño: $downloadSize bytes"
  if($downloadSize -lt 1000000){throw "El motor descargado está incompleto ($downloadSize bytes)."}
  try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive=[System.IO.Compression.ZipFile]::OpenRead($zip)
    try {
      $entries=@($archive.Entries | ForEach-Object {$_.FullName})
      $hasDll=@($entries | Where-Object {$_ -match '(^|/)ets2la_telemetry\.dll$'}).Count -gt 0
      $hasPython=@($entries | Where-Object {$_ -match '(^|/)python\.exe$'}).Count -gt 0
      if(-not $hasDll -or -not $hasPython){throw 'El ZIP descargado no contiene ets2la_telemetry.dll y python.exe.'}
    } finally { $archive.Dispose() }
  } catch { throw "El paquete ETS2LA no es un ZIP válido o está incompleto: $($_.Exception.Message)" }
  Write-Log 'ZIP validado: contiene ets2la_telemetry.dll y python.exe.'

  $principal=New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
  if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
    $script:Stage='solicitando permisos de administrador'
    $qScript='"'+$PSCommandPath.Replace('"','\"')+'"'
    $qGame='"'+$GamePath.Replace('"','\"')+'"'
    $qStatus='"'+$StatusPath.Replace('"','\"')+'"'
    $qPackage='"'+$zip.Replace('"','\"')+'"'
    $argsLine='-NoLogo -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File '+$qScript+' -GamePath '+$qGame+' -Silent -StatusPath '+$qStatus+' -PackagePath '+$qPackage
    Write-Log 'Paquete listo. Solicitando permisos; el proceso elevado no realizará descargas.'
    $p=Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList $argsLine -Wait -PassThru
    # El estado escrito por el proceso elevado es la fuente de verdad. En algunos
    # Windows el proceso PowerShell puede devolver un código distinto aunque el
    # script haya completado y confirmado la instalación.
    $elevatedStatus=$null
    if(-not [string]::IsNullOrWhiteSpace($StatusPath)){
      try { $elevatedStatus=Get-Content -LiteralPath $StatusPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
    }
    Write-Log "Proceso elevado finalizado. ExitCode=$($p.ExitCode); StatusOK=$($elevatedStatus.ok)"
    if($elevatedStatus -and $elevatedStatus.ok -eq $true){
      Write-Log 'El proceso elevado confirmó la instalación correctamente.'
      Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
      exit 0
    }
    if($p.ExitCode -ne 0){
      $extra=''
      if($elevatedStatus){$extra=" Estado: $($elevatedStatus.message) $($elevatedStatus.details)"}
      throw "El instalador elevado terminó con código $($p.ExitCode).$extra Revisá $script:LogPath"
    }
    throw 'El proceso elevado terminó sin confirmar la instalación. Revisá install-status.json e install-debug.log.'
  }

  $script:Stage='instalando motor ETS2LA'
  $extract=Join-Path $temp 'extract'; Expand-Archive -LiteralPath $zip -DestinationPath $extract -Force
  $dll=Get-ChildItem $extract -Recurse -Filter ets2la_telemetry.dll|Select-Object -First 1
  $python=Get-ChildItem $extract -Recurse -Filter python.exe|Select-Object -First 1
  if(-not $dll -or -not $python){throw 'El paquete no contiene el plugin y el runtime Python esperados.'}
  $pluginDir=Join-Path $GamePath 'bin\win_x64\plugins'; New-Item -ItemType Directory -Force $pluginDir|Out-Null
  $dest=Join-Path $pluginDir 'ets2la_telemetry.dll'
  if(Test-Path $dest){Copy-Item $dest "$dest.backup-$(Get-Date -Format yyyyMMdd-HHmmss)" -Force}
  Copy-Item $dll.FullName $dest -Force
  $runtimeRoot=Split-Path -Parent $PSScriptRoot
  $runtimeDest=Join-Path $runtimeRoot 'telemetry-runtime'
  if(Test-Path $runtimeDest){Remove-Item $runtimeDest -Recurse -Force}
  New-Item -ItemType Directory -Force $runtimeDest|Out-Null
  $pythonRoot=Split-Path -Parent $python.FullName
  Copy-Item (Join-Path $pythonRoot '*') $runtimeDest -Recurse -Force
  if(-not(Test-Path (Join-Path $runtimeDest 'python.exe')) -or -not(Test-Path $dest)){throw 'No se pudo verificar la instalación del motor.'}
  $hash=(Get-FileHash $dest -Algorithm SHA256).Hash
  Write-Log "Plugin ETS2LA instalado. SHA256=$hash"
  Write-InstallStatus $true 'Motor ETS2LA instalado y verificado. Cerrá y volvé a abrir ETS2 para cargarlo.' $dest "Runtime Python: $runtimeDest"
  Write-Log "Instalación finalizada correctamente. DLL=$dest; Python=$runtimeDest\python.exe"
  Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
  exit 0
} catch {
  $msg=$_.Exception.Message; $details="Etapa: $script:Stage. Línea: $($_.InvocationInfo.ScriptLineNumber)."
  Write-Log "ERROR: $msg $details"; Write-InstallStatus $false $msg '' $details; exit 1
}
