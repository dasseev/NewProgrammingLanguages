param(
    [string]$KotlinHome = $env:KOTLIN_HOME,
    [string]$JavaHome = $env:JAVA_HOME,
    [switch]$Test
)

$ErrorActionPreference = 'Stop'
$savedJavaHome = $env:JAVA_HOME

try {
    if ($JavaHome) {
        $javaExecutable = Join-Path $JavaHome 'bin\java.exe'
        if (-not (Test-Path -LiteralPath $javaExecutable -PathType Leaf)) {
            throw "Java not found: $javaExecutable"
        }
        $env:JAVA_HOME = $JavaHome
    } else {
        $javaExecutable = (Get-Command java -ErrorAction Stop).Source
    }

    if ($KotlinHome) {
        $compiler = Join-Path $KotlinHome 'bin\kotlinc.bat'
        if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) {
            throw "Kotlin compiler not found: $compiler"
        }
    } else {
        $compiler = (Get-Command kotlinc -ErrorAction Stop).Source
    }

    $buildDirectory = Join-Path $PSScriptRoot 'build'
    New-Item -ItemType Directory -Force -Path $buildDirectory | Out-Null
    $mainSource = Join-Path $PSScriptRoot 'Main.kt'
    $applicationJar = Join-Path $buildDirectory 'autocorrelation.jar'
    & $compiler $mainSource -include-runtime -jvm-target 1.8 -d $applicationJar
    if ($LASTEXITCODE -ne 0) { throw 'Application compilation failed.' }
    Write-Output "Built: $applicationJar"

    if ($Test) {
        $testSource = Join-Path $PSScriptRoot 'Tests.kt'
        $testJar = Join-Path $buildDirectory 'tests.jar'
        & $compiler $mainSource $testSource -include-runtime -jvm-target 1.8 -d $testJar
        if ($LASTEXITCODE -ne 0) { throw 'Test compilation failed.' }
        & $javaExecutable -cp $testJar TestsKt
        if ($LASTEXITCODE -ne 0) { throw 'Tests failed.' }
    }
} finally {
    $env:JAVA_HOME = $savedJavaHome
}
