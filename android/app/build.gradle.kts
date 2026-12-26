import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Der feste App-Schluessel liegt ausserhalb des Projekts und entsteht beim
// ersten Aufruf von neue_version.bat.
val schluesselOrdner = rootProject.file("../../fuchsbau_schluessel")
val schluessel = Properties().apply {
    val datei = File(schluesselOrdner, "key.properties")
    if (datei.exists()) datei.inputStream().use { load(it) }
}

android {
    namespace = "io.github.ezzyoneat.fuchsbau_messenger"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.ezzyoneat.fuchsbau_messenger"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(24, flutter.minSdkVersion)
        // Schritt 1: Ab Zielversion 37 braucht der Zugriff auf Geraete im Heimnetz
        // eine eigene Erlaubnis. Faellt weg, sobald der Server auf dem VPS laeuft.
        targetSdk = minOf(36, flutter.targetSdkVersion)
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Auch die Testversion aus Android Studio benutzt ihn. So kann man zwischen
    // beiden wechseln, ohne das Konto zu verlieren.
    signingConfigs {
        if (!schluessel.isEmpty) {
            create("fuchsbau") {
                storeFile = File(schluesselOrdner, "app.p12")
                storeType = "PKCS12"
                storePassword = schluessel.getProperty("passwort")
                keyAlias = "fuchsbau"
                keyPassword = schluessel.getProperty("passwort")
            }
        }
    }

    buildTypes {
        val fest = signingConfigs.findByName("fuchsbau")
        release { signingConfig = fest }
        debug { if (fest != null) signingConfig = fest }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("com.google.zxing:core:3.5.4") // QR-Codes lesen, ohne Netz
}

flutter {
    source = "../.."
}
