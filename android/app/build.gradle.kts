plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.shawon.echoglass"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.shawon.echoglass"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            // Permanent release key, supplied via environment (GitHub Actions
            // secrets). When the env vars are absent (local dev), the release
            // build type falls back to debug signing below — but never in
            // CI, and never with a half-supplied key: a missing/renamed
            // secret used to produce a silently debug-signed "release"
            // that would not install over the permanent-key build.
            val keystorePath = System.getenv("KEYSTORE_PATH")
            val signingEnv = listOf(
                "KEYSTORE_PATH", "KEYSTORE_PASSWORD", "KEY_ALIAS", "KEY_PASSWORD"
            )
            val supplied = signingEnv.count {
                !System.getenv(it).isNullOrBlank()
            }
            if (supplied in 1 until signingEnv.size) {
                throw org.gradle.api.GradleException(
                    "Release signing env is incomplete: set all of " +
                        signingEnv.joinToString(", ") + " or none."
                )
            }
            if (supplied == 0 && System.getenv("CI") == "true") {
                throw org.gradle.api.GradleException(
                    "CI release build without signing env would fall " +
                        "back to debug signing; refusing."
                )
            }
            if (!keystorePath.isNullOrBlank()) {
                if (!file(keystorePath).isFile) {
                    throw org.gradle.api.GradleException(
                        "KEYSTORE_PATH does not point at a file."
                    )
                }
                storeFile = file(keystorePath)
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                keyAlias = System.getenv("KEY_ALIAS")
                keyPassword = System.getenv("KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            // R8/minify stays OFF deliberately: the widget addresses
            // audio_service's MediaButtonReceiver by class-name string
            // and Flutter plugins register reflectively, so shrinking
            // needs keep rules + on-device proof before it ships.
            // APK is ~18.7 MB arm64 without it.
            isMinifyEnabled = false
            isShrinkResources = false
            signingConfig = if (!System.getenv("KEYSTORE_PATH").isNullOrBlank()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // Release APKs ship arm64-v8a only (no 32-bit ARM, no x86_64),
            // keeping the download slim. Debug builds are unaffected, so
            // x86_64 emulators still work for development.
            ndk {
                abiFilters += listOf("arm64-v8a")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // MainActivity uses AndroidX Core directly (ActivityCompat /
    // ContextCompat); declare it instead of relying on plugins'
    // transitive copy. Same version audio_service/audio_session
    // already resolve, so this changes no resolved version.
    implementation("androidx.core:core:1.13.1")
}

flutter {
    source = "../.."
}
