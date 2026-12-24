# Start the console-subsystem PowerShell process without allocating a console or
# asking Windows Terminal to host it. Do not rely on -WindowStyle Hidden.
function New-RelayHiddenStartInfo([string]$exe,[string]$arguments,[string]$directory){
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=$exe
    $info.Arguments=$arguments
    $info.WorkingDirectory=$directory
    $info.UseShellExecute=$false
    $info.CreateNoWindow=$true
    $info.WindowStyle=[Diagnostics.ProcessWindowStyle]::Hidden
    return $info
}
function Start-RelayHiddenProcess([string]$exe,[string]$arguments,[string]$directory){
    return [Diagnostics.Process]::Start((New-RelayHiddenStartInfo $exe $arguments $directory))
}
