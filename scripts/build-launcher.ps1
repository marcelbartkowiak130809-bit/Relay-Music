$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if(!(Test-Path -LiteralPath $csc)){ $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
if(!(Test-Path -LiteralPath $csc)){throw 'Windows .NET Framework compiler not found'}
$version=(Get-Content (Join-Path $root 'VERSION') -Raw).Trim()
if($version -notmatch '^\d+\.\d+\.\d+$'){throw 'Invalid version'}
$build=Join-Path $root 'build'
[void](New-Item -ItemType Directory -Force -Path $build)
# Set the assembly version to match each release without altering the source.
$source=Join-Path $build 'Launcher.cs'
$code=[IO.File]::ReadAllText((Join-Path $root 'common\Launcher.cs'))
$code=$code -replace '(Assembly(?:File)?Version\(")\d+\.\d+\.\d+\.\d+("\))',('${1}'+$version+'.0${2}')
[IO.File]::WriteAllText($source,$code,[Text.UTF8Encoding]::new($true))
foreach($language in @('EN','PL')){
    $target=Join-Path $build ("Relay-Music-$language.exe")
    $ico=Join-Path $root "src\$($language.ToLowerInvariant())\Relay.ico"
    & $csc /nologo /target:winexe /platform:anycpu /optimize+ /reference:System.Windows.Forms.dll "/define:$language" "/win32icon:$ico" "/out:$target" $source
    if($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $target)){throw "Launcher build failed: $language"}
}
