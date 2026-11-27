import java.io.FileInputStream
import java.util.Properties

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "ru.jkh.vpn"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "ru.jkh.vpn"
        // Минимальная версия Android 10+.
        minSdk = 29
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keystoreProperties.isNotEmpty()) {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // Подпись релиза читается из android/key.properties (вне git).
            signingConfig = signingConfigs.getByName("release")
        }
    }

    packaging {
        jniLibs {
            // .so остаются несжатыми прямо в APK: при установке Android их не
            // распаковывает в /data/app, а мапит из APK. APK чуть больше,
            // зато занятое место на устройстве — примерно равно размеру APK.
            useLegacyPackaging = false
            // Только arm64-v8a: x86_64/armeabi-v7a нужны лишь эмуляторам и старым
            // устройствам, а заметно увеличивают APK.
            excludes += listOf("lib/armeabi-v7a/**", "lib/x86_64/**")
        }
    }

    sourceSets {
        getByName("main") {
            // geodata для маршрутизации (geoip:/geosite:). При подключении
            // JkhVpnService копирует эти файлы из assets в filesDir.
            assets.srcDir(rootProject.file("../vendor/android/geodata"))
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // Xray-core для Android (libXray). Скачивается скриптом scripts/fetch-core.ps1 android.
    implementation(files(rootProject.file("../vendor/android/libXray.aar")))
}

flutter {
    source = "../.."
}
