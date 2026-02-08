$ffmpeg = "C:\Users\ScottForward\AppData\Local\Microsoft\WinGet\Packages\Gyan.FFmpeg_Microsoft.Winget.Source_8wekyb3d8bbwe\ffmpeg-8.0.1-full_build\bin\ffmpeg.exe"
$outputFile = "D:\Work Tests\AES67 Tests\audio-input\my-music.wav"

Write-Host "=== Capturing 20 seconds from Stereo Mix (Realtek) ===" -ForegroundColor Cyan
Write-Host "Make sure your music is playing!" -ForegroundColor Yellow
Write-Host ""

& $ffmpeg -y -f dshow -i "audio=Stereo Mix (Realtek(R) Audio)" -t 20 -ar 48000 -ac 2 -c:a pcm_s16le $outputFile

if (Test-Path $outputFile) {
    $size = (Get-Item $outputFile).Length
    Write-Host ""
    Write-Host "SUCCESS!" -ForegroundColor Green
    Write-Host "File: $outputFile"
    Write-Host "Size: $([math]::Round($size/1MB, 2)) MB"
} else {
    Write-Host "Capture failed" -ForegroundColor Red
}
