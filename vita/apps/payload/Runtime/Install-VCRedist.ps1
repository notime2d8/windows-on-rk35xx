# Installs, silently, what many games expect and Windows lacks: Microsoft's Visual C++ 2010 to 2022 runtimes
# (x86 and x64, 2015-2022 for ARM64 too) and the DirectX files of June 2010 (d3dx9_*, xinput1_3, XAudio2_7).
# Each installer must carry a valid Microsoft signature or it is not run. One that fails does not stop the others.
param([string]$Dir = $PSScriptRoot)
$ErrorActionPreference = 'Stop'
$failed = @()
function Test-Microsoft([string]$Path) {
  $sig = Get-AuthenticodeSignature -LiteralPath $Path
  if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') { throw "not run, signature $($sig.Status) $($sig.SignerCertificate.Subject)" }
}
function Start-Setup([string]$Path, [string[]]$Arguments, [int]$Minutes) {
  Test-Microsoft $Path
  $p = Start-Process $Path -ArgumentList $Arguments -PassThru
  $null = $p.Handle   # keeps the exit code readable
  if (-not $p.WaitForExit($Minutes * 60000)) { Stop-Process -Id $p.Id -Force; throw "not finished after $Minutes minutes" }
  if ($p.ExitCode -notin 0, 3010, 1638, 5100) { throw "exit $($p.ExitCode)" }   # 3010 restart wanted, 1638 and 5100 newer already installed
  "exit $($p.ExitCode)"
}
$new = '/install', '/quiet', '/norestart'; $old = '/q', '/norestart'
foreach ($one in @('vc_redist.arm64.exe', $new), @('vc_redist.x64.exe', $new), @('vc_redist.x86.exe', $new),
                 @('vcredist_x64_2013.exe', $new), @('vcredist_x86_2013.exe', $new), @('vcredist_x64_2012.exe', $new),
                 @('vcredist_x86_2012.exe', $new), @('vcredist_x64_2010.exe', $old), @('vcredist_x86_2010.exe', $old)) {
  $f = Join-Path $Dir $one[0]
  try { "$($one[0]): version $((Get-Item -LiteralPath $f).VersionInfo.FileVersion), $(Start-Setup $f $one[1] 10)" }
  catch { "$($one[0]): $($_.Exception.Message)"; $failed += $one[0] }
}
$dx = Join-Path $env:SystemRoot "Temp\dx-$PID"
try {
  "DirectX June 2010: unpack $(Start-Setup (Join-Path $Dir 'directx_Jun2010_redist.exe') @('/Q', '/C', "/T:$dx") 10), install $(Start-Setup (Join-Path $dx 'DXSETUP.exe') @('/silent') 20)"
} catch { "DirectX June 2010: $($_.Exception.Message)"; $failed += 'DirectX June 2010' }
finally { Remove-Item -LiteralPath $dx -Recurse -Force -ErrorAction SilentlyContinue }
if ($failed) { throw "not installed: $($failed -join ', ')" }
