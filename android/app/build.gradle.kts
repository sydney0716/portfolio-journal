import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseKeysFile = rootProject.file("key.properties")
val releaseKeys = Properties().apply {
    if (releaseKeysFile.exists()) releaseKeysFile.inputStream().use { load(it) }
}
val envKeystore = System.getenv("PORTFOLIO_JOURNAL_ANDROID_KEYSTORE")
val envKeyPassword = System.getenv("PORTFOLIO_JOURNAL_ANDROID_KEY_PASSWORD")

android {
    namespace = "com.portfoliojournal.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.portfoliojournal.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseKeysFile.exists()) {
            create("release") {
                keyAlias = releaseKeys.getProperty("keyAlias")
                keyPassword = releaseKeys.getProperty("keyPassword")
                storeFile = file(requireNotNull(releaseKeys.getProperty("storeFile")))
                storePassword = releaseKeys.getProperty("storePassword")
            }
        } else if (envKeystore != null && envKeyPassword != null) {
            // Set by tool/build_android_release.sh; keeps secrets out of the repo.
            create("release") {
                keyAlias = "portfolio-journal"
                keyPassword = envKeyPassword
                storeFile = file(envKeystore)
                storePassword = envKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // An unconfigured release stays unsigned; never ship a debug key.
            signingConfig = signingConfigs.findByName("release")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
