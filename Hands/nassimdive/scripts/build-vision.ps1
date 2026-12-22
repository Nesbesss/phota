$ErrorActionPreference = 'Stop'
$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
# Windows ships the split WinRT metadata used by OCR.
$metadata = Join-Path $env:WINDIR 'System32\WinMetadata'
$winmd = foreach ($name in 'Foundation','Globalization','Graphics','Media','Storage','System') {
    $path = Join-Path $metadata "Windows.$name.winmd"
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Windows metadata missing: $path. Use 64-bit Windows PowerShell on Windows 10 or 11." }
    "/reference:$path"
}
$output = Join-Path $PSScriptRoot 'NassimdiveVision.exe'
& "$framework\csc.exe" /nologo /codepage:65001 /noconfig /target:exe /optimize+ /platform:x64 /warnaserror+ /define:NASSIMDIVE_VISION "/out:$output" `
    /reference:System.dll,System.Core.dll,System.Web.Extensions.dll `
    @winmd /reference:System.Runtime.dll,System.Runtime.WindowsRuntime.dll,System.Runtime.InteropServices.WindowsRuntime.dll,System.Runtime.InteropServices.dll,System.Threading.Tasks.dll,System.Collections.dll `
    (Join-Path $PSScriptRoot 'src\Vision.cs') (Join-Path $PSScriptRoot 'src\WinRt.cs')
if ($LASTEXITCODE -ne 0) { throw "NassimdiveVision build failed ($LASTEXITCODE)" }
Write-Output $output
