$ErrorActionPreference = 'Stop'
$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$compiler = Join-Path $framework 'csc.exe'
$files = Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'src') -Filter '*.cs' -File
$output = Join-Path $PSScriptRoot 'Nassimdive.exe'
# Windows ships the split WinRT metadata used by OCR.
$metadata = Join-Path $env:WINDIR 'System32\WinMetadata'
$winmd = foreach ($name in 'Foundation','Globalization','Graphics','Media','Storage','System') {
    $path = Join-Path $metadata "Windows.$name.winmd"
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Windows metadata missing: $path. Use 64-bit Windows PowerShell on Windows 10 or 11." }
    "/reference:$path"
}
& $compiler /nologo /codepage:65001 /noconfig /target:winexe /optimize+ /platform:x64 /warnaserror+ "/out:$output" `
    /reference:System.dll,System.Core.dll,System.Drawing.dll,System.Windows.Forms.dll,System.Web.Extensions.dll `
    @winmd /reference:System.Runtime.dll,System.Runtime.WindowsRuntime.dll,System.Runtime.InteropServices.WindowsRuntime.dll,System.Runtime.InteropServices.dll,System.Threading.Tasks.dll,System.Collections.dll `
    "/lib:$framework\WPF" /reference:UIAutomationClient.dll,UIAutomationTypes.dll,WindowsBase.dll $files.FullName
if ($LASTEXITCODE -ne 0) { throw "Nassimdive build failed ($LASTEXITCODE)" }
Write-Output $output
& (Join-Path $PSScriptRoot 'build-vision.ps1')
