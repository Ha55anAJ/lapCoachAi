// LapCoach Android — root build. AGP 8.7.x supports compileSdk 35; Kotlin 2.0 bundles the
// Compose compiler via the dedicated plugin.
plugins {
    id("com.android.application") version "8.7.3" apply false
    id("org.jetbrains.kotlin.android") version "2.0.21" apply false
    id("org.jetbrains.kotlin.plugin.compose") version "2.0.21" apply false
}
