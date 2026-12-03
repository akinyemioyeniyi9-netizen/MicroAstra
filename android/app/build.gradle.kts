plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "com.microastra.foundation"
    compileSdk = 35
    defaultConfig {
        applicationId = "com.microastra.foundation"
        minSdk = 26
        targetSdk = 35
        versionCode = 1
        versionName = "0.2.0"
        externalNativeBuild { cmake { arguments += "-DBUILD_TESTING=OFF" } }
    }
    // Camera switch, set per build type. Release must stay false until the B15 ledger
    // authorises a production release. Debug is on because the ledger records the Sponsor's
    // camera activation for development builds (B19, 3 Dec 2026). Enforced by
    // validation/b15/check_restricted_readiness.py.
    buildTypes {
        getByName("debug") { buildConfigField("boolean", "CAPTURE_VALIDATION_ENABLED", "true") }
        getByName("release") { buildConfigField("boolean", "CAPTURE_VALIDATION_ENABLED", "false") }
    }
    lint {
        abortOnError = true
        checkReleaseBuilds = false
        warningsAsErrors = false
    }
    ndkVersion = "27.0.12077973"
    externalNativeBuild { cmake { path = file("src/main/cpp/CMakeLists.txt"); version = "3.22.1" } }
    buildFeatures { compose = true; buildConfig = true }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
}
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }
// Host JVM tests: shared cross-platform fixtures and an optional desktop JNI build of the engine.
tasks.withType<Test>().configureEach {
    systemProperty("microastra.conformance.dir", rootProject.projectDir.resolve("../shared/conformance").canonicalPath)
    systemProperty("microastra.jni.path", System.getenv("MICROASTRA_HOST_JNI") ?: "")
    systemProperty("microastra.require.jni", System.getenv("CI") ?: "")
}
dependencies {
    testImplementation("junit:junit:4.13.2")
    // Test-only JSON reader for shared fixtures (android.jar's org.json is a stub on the JVM).
    testImplementation("org.json:json:20240303")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.compose.material3:material3:1.3.1")
}
