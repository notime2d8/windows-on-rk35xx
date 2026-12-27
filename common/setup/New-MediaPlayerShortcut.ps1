# A desktop shortcut to Windows' Media Player, an app from the Store: it has no program file to point at, so the
# shortcut opens it by its name in shell:AppsFolder. The icon is a copy made here of the app's own: anything that
# points into the app's folder (a shortcut Windows makes of the app does) goes blank at the app's first update, which
# puts it in a folder with a new name. The app must be registered for the user who runs this (not before the first
# sign-in).
param([int]$WaitSeconds = 0)      # for the app to be registered, right after the first sign-in
$ErrorActionPreference = 'Stop'
$until = (Get-Date).AddSeconds($WaitSeconds)
while (-not ($app = Get-AppxPackage -Name Microsoft.ZuneMusic | Select-Object -First 1)) {
    if ((Get-Date) -ge $until) { throw 'Media Player is not installed for this user' }
    Start-Sleep -Seconds 3
}
$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Media Player.lnk'))
$link.TargetPath = Join-Path $env:windir 'explorer.exe'
$link.Arguments = 'shell:AppsFolder\Microsoft.ZuneMusic_8wekyb3d8bbwe!Microsoft.ZuneMusic'
$link.Description = 'Music and video'

# The app's pictures as one .ico, which may hold PNG files as they are.
$pictures = @(foreach ($size in 16, 24, 32, 48, 64, 96, 256) {
    Get-ChildItem -LiteralPath (Join-Path $app.InstallLocation 'Assets') -Filter "MediaPlayerAppList.targetsize-$size*.png" |
        Where-Object Name -NotMatch 'contrast|lightunplated' | Sort-Object { $_.Name -notmatch 'altform-unplated' } |
        Select-Object -First 1 | ForEach-Object { [pscustomobject]@{ Size = $size; Bytes = [IO.File]::ReadAllBytes($_.FullName) } }
})
if ($pictures.Count) {
    $icon = Join-Path $env:ProgramData 'MediaPlayerShortcut\MediaPlayer.ico'
    [void](New-Item -ItemType Directory -Force -Path (Split-Path $icon))
    $file = New-Object IO.MemoryStream
    $w = New-Object IO.BinaryWriter $file
    $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$pictures.Count)
    $at = 6 + 16 * $pictures.Count
    foreach ($p in $pictures) {
        $w.Write([byte]($p.Size % 256)); $w.Write([byte]($p.Size % 256)); $w.Write([uint16]0)
        $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$p.Bytes.Length); $w.Write([uint32]$at)
        $at += $p.Bytes.Length
    }
    foreach ($p in $pictures) { $w.Write([byte[]]$p.Bytes) }
    [IO.File]::WriteAllBytes($icon, $file.ToArray())
    $link.IconLocation = "$icon,0"
}
$link.Save()
"Media Player shortcut: $(Test-Path -LiteralPath $link.FullName), icon sizes: $($pictures.Size -join ' ')"
