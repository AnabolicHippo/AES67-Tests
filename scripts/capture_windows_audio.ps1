# PowerShell script to capture Windows audio and save to shared directory
# Requires FFmpeg to be installed

$ffmpegPath = "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Gyan.FFmpeg_Microsoft.Winget.Source_8wekyb3d8bbwe\ffmpeg-8.0.1-full_build\bin\ffmpeg.exe"
$outputDir = Split-Path -Parent $PSScriptRoot
$outputFile = Join-Path $outputDir "audio-input\windows-audio.wav"

Write-Host "Windows Audio Capture for AES67"
Write-Host "================================"
Write-Host "Output file: $outputFile"
Write-Host ""

# List available audio devices
Write-Host "Checking for audio devices..."
& $ffmpegPath -list_devices true -f dshow -i dummy 2>&1 | Select-String -Pattern "audio"

Write-Host ""
Write-Host "To capture system audio, you need 'Stereo Mix' enabled in Windows Sound settings."
Write-Host "Or install a virtual audio cable like VB-Audio."
Write-Host ""
Write-Host "Starting capture (Ctrl+C to stop)..."
Write-Host ""

# Try to capture using dshow (requires Stereo Mix or virtual cable)
# If this fails, we'll fall back to recording silence with a message
try {
    & $ffmpegPath -y -f dshow -i "audio=Stereo Mix" -ar 48000 -ac 2 -t 30 $outputFile
} catch {
    Write-Host "Could not capture system audio. Creating test tone instead..."
    & $ffmpegPath -y -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=30" -ac 2 $outputFile
}

Write-Host ""
Write-Host "Capture complete: $outputFile"
