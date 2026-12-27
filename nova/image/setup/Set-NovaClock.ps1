# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# If the clock is behind the day this image was built (no battery on the clock
# chip), set it to that day: Windows refuses a driver whose certificate is not
# valid yet.
$file = Join-Path $PSScriptRoot 'BuildTime.txt'
if (Test-Path -LiteralPath $file) {
    $built = [datetime]::Parse((Get-Content -LiteralPath $file -TotalCount 1), [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal)
    if ([datetime]::UtcNow -lt $built) {
        "The clock was $([datetime]::UtcNow.ToString('s')) UTC; set to the build time $($built.ToString('s'))."
        Set-Date -Date $built.ToLocalTime() | Out-Null
    }
}
