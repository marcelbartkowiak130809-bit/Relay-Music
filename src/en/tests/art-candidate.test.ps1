# Optional Windows PowerShell test: exact metadata match, approved image URLs,
# no API calls and no changes to the real configuration.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$profileDir=[IO.Path]::GetTempPath()
. (Join-Path $root 'Art-Bridge.ps1')
function Assert-True([bool]$value,[string]$message){if(!$value){throw $message}}
$props=[pscustomobject]@{Title='Example Song';Artist='Example Artist';AlbumTitle='Example Song - Single'}
$row=[pscustomobject]@{wrapperType='track';kind='song';trackName='Example Song';artistName='Example Artist';collectionName='Example Song - Single';artworkUrl100='https://is1-ssl.mzstatic.com/example/100x100bb.jpg';collectionViewUrl='https://music.apple.com/pl/album/example/123';trackViewUrl=''}
$found=Get-AppleArtCandidate @($row) $props
Assert-True ($null -ne $found) 'exact catalog result rejected'
$row.collectionName='Other Release'
Assert-True ($null -eq (Get-AppleArtCandidate @($row) $props)) 'alternate release accepted'
$row.collectionName='Example Song - Single';$row.artworkUrl100='https://example.net/image.jpg'
Assert-True ($null -eq (Get-AppleArtCandidate @($row) $props)) 'unapproved image host accepted'
$row.artworkUrl100='https://is1-ssl.mzstatic.com/example/100x100bb.jpg'
$row.collectionViewUrl='https://evil.example/album/123'
Assert-True ($null -eq (Get-AppleArtCandidate @($row) $props)) 'unapproved release link accepted'
Write-Host 'PASS exact match, release matching, HTTPS image hosts, trusted release links.'
