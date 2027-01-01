# Собирает libhatshylight.so (JNI над tinyasr, Rust) для arm64-v8a и x86_64 с выравниванием 16 КБ.
# Нужны: rustup target add aarch64-linux-android x86_64-linux-android, NDK 27, исходники tinyasr (commit в SherpaOnnx/tinyasr-build.json).
param([string]$Ndk = "$env:ANDROID_HOME\ndk\27.2.12479018", [string]$Tinyasr = "E:\AI\claude\tinyasr-w\repo")
$bin = "$Ndk\toolchains\llvm\prebuilt\windows-x86_64\bin"
$here = Split-Path $PSScriptRoot -Parent
$targets = @(@{abi='arm64-v8a'; triple='aarch64-linux-android'}, @{abi='x86_64'; triple='x86_64-linux-android'})
foreach ($t in $targets) {
    $env:Path = "$bin;$env:Path"
    $env:CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER = "$bin\aarch64-linux-android26-clang.cmd"
    $env:CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER = "$bin\x86_64-linux-android26-clang.cmd"
    Push-Location $Tinyasr
    cargo rustc --release --features c-api --crate-type staticlib --target $t.triple
    Pop-Location
    $out = "$here\app\src\main\jniLibs\$($t.abi)"
    New-Item -ItemType Directory -Force $out | Out-Null
    & "$bin\$($t.triple)26-clang.cmd" -shared -O2 -fPIC -I"$Tinyasr\include" "$here\app\src\main\cpp\light.c" `
        "$Tinyasr\target\$($t.triple)\release\libtinyasr.a" -o "$out\libhatshylight.so" `
        "-Wl,-z,max-page-size=16384" "-Wl,--gc-sections" "-Wl,--strip-all" -llog -lm -ldl
}

