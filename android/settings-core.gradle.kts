pluginManagement { repositories { gradlePluginPortal(); mavenCentral() } }
// Только чистая логика без Android: gradle -c settings-core.gradle.kts :core:test (работает без Android SDK)
rootProject.name = "HatshyCore"
include(":core")
dependencyResolutionManagement { repositories { mavenCentral() } }
