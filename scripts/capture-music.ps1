# Capture Windows Audio for AES67 Streaming
# ============================================
#
# OPTION 1: If you have Stereo Mix enabled:
#   1. Right-click speaker icon in system tray → Sounds
#   2. Go to "Recording" tab
#   3. Right-click empty area → "Show Disabled Devices"
#   4. Right-click "Stereo Mix" → Enable
#   5. Run this script
#
# OPTION 2: Use a music file directly:
#   Copy your music.wav file to: D:\Work Tests\AES67 Tests\audio-input\
#
# OPTION 3: Use VB-Audio Virtual Cable (free download)
#   https://vb-audio.com/Cable/

$ffmpeg = "C:\Users\ScottForward\AppData\Local\Microsoft\WinGet\Packages\Gyan.FFmpeg_Microsoft.Winget.Source_8wekyb3d8bbwe\ffmpeg-8.0.1-full_build\bin\ffmpeg.exe"
$outputFile = "D:\Work Tests\AES67 Tests\audio-input\my-music.wav"
$duration = 30

Write-Host "Windows Audio Capture for AES67"
Write-Host "================================"
Write-Host ""

# Try to find Stereo Mix
Write-Host "Attempting to capture with Stereo Mix (15 seconds)..."
Write-Host "Make sure your music is playing!"
Write-Host ""

try {
    & $ffmpeg -y -f dshow -i "audio=Stereo Mix" -t $duration -ar 48000 -ac 2 -c:a pcm_s16le $outputFile 2>&1
    if (Test-Path $outputFile) {
        Write-Host ""
        Write-Host "SUCCESS! Captured to: $outputFile"
        Write-Host "File size: $((Get-Item $outputFile).Length / 1MB) MB"
    }
} catch {
    Write-Host "Stereo Mix not available."
    Write-Host ""
    Write-Host "ALTERNATIVES:"
    Write-Host "1. Enable Stereo Mix in Windows Sound settings (Recording tab)"
    Write-Host "2. Copy a .wav file directly to: D:\Work Tests\AES67 Tests\audio-input\"
    Write-Host "3. Install VB-Audio Virtual Cable from https://vb-audio.com/Cable/"
}
