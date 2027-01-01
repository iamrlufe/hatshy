plugins { id("org.jetbrains.kotlin.jvm") version "1.9.24" }
java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}
tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach { kotlinOptions.jvmTarget = "17" }
dependencies { testImplementation(kotlin("test")) }
tasks.test { useJUnitPlatform() }
