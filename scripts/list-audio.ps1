$ffmpeg = "C:\Users\ScottForward\AppData\Local\Microsoft\WinGet\Packages\Gyan.FFmpeg_Microsoft.Winget.Source_8wekyb3d8bbwe\ffmpeg-8.0.1-full_build\bin\ffmpeg.exe"
Write-Host "Listing audio devices..."
& $ffmpeg -list_devices true -f dshow -i dummy 2>&1
