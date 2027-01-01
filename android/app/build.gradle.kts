import java.net.URL

plugins {
    id("com.android.application") version "8.5.2"
    id("org.jetbrains.kotlin.android") version "1.9.24"
}

val sherpaVersion = "2.0.4"
val repoRoot = rootProject.projectDir.parentFile
val generated = layout.buildDirectory.dir("generated")

android {
    namespace = "kz.rlufe.hatshy"
    compileSdk = 34
    defaultConfig {
        applicationId = "kz.rlufe.hatshy"
        minSdk = 26
        targetSdk = 34
        versionCode = 1
        versionName = "0.1"
        // Эмулятор на Windows x86_64, телефоны arm64.
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
    sourceSets["main"].assets.srcDir(generated.map { it.dir("assets") })
    sourceSets["main"].jniLibs.srcDir(generated.map { it.dir("jniLibs") })
    packaging { jniLibs { useLegacyPackaging = true } }
    buildTypes { release { isMinifyEnabled = false } }
}

dependencies { implementation(project(":core")) }

// Общие с iOS файлы берутся из корня репозитория, копий в android/ нет.
val syncAssets by tasks.registering(Copy::class) {
    into(generated.map { it.dir("assets") })
    from(File(repoRoot, "Keyboard/words.bin"))
    from(File(repoRoot, "App/silero_vad.onnx"))
    from(File(repoRoot, "PRIVACY.md"))
    from(File(repoRoot, "App/Licenses")) { into("Licenses") }
}

// Библиотеки sherpa-onnx для Android: скачиваются один раз из релиза и не лежат в репозитории.
val fetchSherpa by tasks.registering {
    val out = generated.map { it.dir("jniLibs") }
    outputs.dir(out)
    doLast {
        val archive = layout.buildDirectory.file("sherpa-onnx-v$sherpaVersion-android.tar.bz2").get().asFile
        if (!archive.exists()) {
            archive.parentFile.mkdirs()
            URL("https://github.com/k2-fsa/sherpa-onnx/releases/download/v$sherpaVersion/sherpa-onnx-v$sherpaVersion-android.tar.bz2")
                .openStream().use { input -> archive.outputStream().use { input.copyTo(it) } }
        }
        copy {
            from(tarTree(resources.bzip2(archive)))
            include("**/arm64-v8a/*.so", "**/x86_64/*.so")
            eachFile { path = path.substringAfter("jniLibs/") }
            includeEmptyDirs = false
            into(out)
        }
    }
}

tasks.named("preBuild") { dependsOn(syncAssets, fetchSherpa) }
