$ffmpeg = "C:\Users\ScottForward\AppData\Local\Microsoft\WinGet\Packages\Gyan.FFmpeg_Microsoft.Winget.Source_8wekyb3d8bbwe\ffmpeg-8.0.1-full_build\bin\ffmpeg.exe"
$outputFile = "D:\Work Tests\AES67 Tests\audio-input\my-music.wav"

Write-Host "=== Listing available audio devices ===" -ForegroundColor Cyan
$devices = & $ffmpeg -list_devices true -f dshow -i dummy 2>&1
$devices | Where-Object { $_ -match "audio" -or $_ -match "Audio" -or $_ -match "DirectShow" }

Write-Host ""
Write-Host "=== Attempting capture (20 seconds) ===" -ForegroundColor Cyan
Write-Host "Make sure your music is playing!" -ForegroundColor Yellow
Write-Host ""

# Try different device names
$deviceNames = @("Stereo Mix", "CABLE Output", "What U Hear", "Wave Out Mix", "Realtek Stereo Mix")

foreach ($device in $deviceNames) {
    Write-Host "Trying device: $device"
    $result = & $ffmpeg -y -f dshow -i "audio=$device" -t 20 -ar 48000 -ac 2 -c:a pcm_s16le $outputFile 2>&1
    if (Test-Path $outputFile) {
        $size = (Get-Item $outputFile).Length
        if ($size -gt 100000) {
            Write-Host "SUCCESS with device: $device" -ForegroundColor Green
            Write-Host "File size: $([math]::Round($size/1MB, 2)) MB"
            exit 0
        }
    }
}

Write-Host ""
Write-Host "Could not capture audio. Please check:" -ForegroundColor Red
Write-Host "1. Is Stereo Mix enabled and set as default device?"
Write-Host "2. Is any audio playing?"
