import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
    id("com.google.firebase.crashlytics")
}

// Optional release signing. When android/key.properties exists (provided locally
// or written by CI from GitHub Secrets), the release build is signed with the
// real upload/release key. When it is absent, we fall back to the debug key so
// `flutter run --release` and CI artifact builds still work without a keystore.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseSigning = keystorePropertiesFile.exists()
if (hasReleaseSigning) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.flowgroove.app"
    // compileSdk 36: required by androidx deps (browser/activity/core) pulled by plugins.
    // targetSdk stays 35 (Play's minimum) — compileSdk and targetSdk are independent.
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }


    defaultConfig {
        applicationId = "com.flowgroove.app"
        // minSdk deliberately inherits from the pinned Flutter SDK (#44: targetSdk is the
        // Play-determinism knob and is pinned below; minSdk follows the toolchain).
        minSdk = flutter.minSdkVersion
        targetSdk = 35
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = (keystoreProperties["storeFile"] as String?)?.let { file(it) }
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    // Test builds shared by hand must stay under 30 MB: FG_COMPRESS_NATIVE_LIBS=1 stores
    // the .so files compressed (smaller APK, slightly larger install). Store builds leave it off.
    packaging {
        jniLibs {
            useLegacyPackaging = System.getenv("FG_COMPRESS_NATIVE_LIBS") == "1"
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                // Falls back to debug keys so unsigned-release builds still work.
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20231013")
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}
