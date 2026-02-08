# =============================================================================
# Real-Time Windows Audio Streaming to AES67 Sender
# Captures system audio (Stereo Mix) and streams raw PCM over UDP
# =============================================================================
#
# Prerequisites:
#   - FFmpeg installed (via winget: winget install Gyan.FFmpeg)
#   - "Stereo Mix (Realtek(R) Audio)" enabled in Windows Sound settings
#     (Right-click speaker icon → Sounds → Recording → Enable Stereo Mix)
#   - Docker containers running with AUDIO_SOURCE=external
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File ".\scripts\stream_windows_audio.ps1"
#

param(
    [string]$AudioDevice = "Stereo Mix (Realtek(R) Audio)",
    [int]$SampleRate = 48000,
    [int]$Channels = 2,
    [string]$TargetHost = "127.0.0.1",
    [int]$TargetPort = 15004
)

# Locate FFmpeg
$ffmpegPath = "ffmpeg"
$localPath = "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Gyan.FFmpeg_Microsoft.Winget.Source_8wekyb3d8bbwe\ffmpeg-8.0.1-full_build\bin\ffmpeg.exe"
if (Test-Path $localPath) {
    $ffmpegPath = $localPath
} else {
    # Check if ffmpeg is on PATH
    try {
        Get-Command ffmpeg -ErrorAction Stop | Out-Null
    } catch {
        Write-Host "ERROR: FFmpeg not found." -ForegroundColor Red
        Write-Host "Install with: winget install Gyan.FFmpeg" -ForegroundColor Yellow
        exit 1
    }
}

Write-Host ""
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "  AES67 Real-Time Audio Streamer" -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "  Audio device:  $AudioDevice"
Write-Host "  Format:        S16LE / ${SampleRate}Hz / ${Channels}ch"
Write-Host "  Target:        udp://${TargetHost}:${TargetPort}"
Write-Host ""

# List available audio devices for reference
Write-Host "Available audio devices:" -ForegroundColor Yellow
& $ffmpegPath -list_devices true -f dshow -i dummy 2>&1 | Select-String -Pattern "audio" | ForEach-Object {
    Write-Host "  $_" -ForegroundColor Gray
}
Write-Host ""

Write-Host "Starting real-time audio stream (Ctrl+C to stop)..." -ForegroundColor Green
Write-Host ""

# Stream system audio as raw S16LE PCM over UDP
# No -t flag: runs indefinitely until Ctrl+C
& $ffmpegPath `
    -f dshow `
    -i "audio=$AudioDevice" `
    -ar $SampleRate `
    -ac $Channels `
    -f s16le `
    -acodec pcm_s16le `
    "udp://${TargetHost}:${TargetPort}"

Write-Host ""
Write-Host "Audio stream stopped." -ForegroundColor Yellow
