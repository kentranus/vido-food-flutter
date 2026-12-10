import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    // Firebase (reads google-services.json → FCM config for com.vido.food).
    id("com.google.gms.google-services")
}

android {
    namespace = "com.vido.food"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications 18.x needs core-library desugaring.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Matches google-services.json (reuses the existing Firebase Android app).
        applicationId = "com.vido.food"
        // firebase_messaging / firebase_core require Android API 23+.
        minSdk = maxOf(flutter.minSdkVersion, 23)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
    }

    // Release signing: android/key.properties (gitignored; CI writes it from secrets).
    // Missing file → fall back to debug signing so local `flutter run --release` still works.
    val keyProps = Properties()
    val keyPropsFile = rootProject.file("key.properties")
    if (keyPropsFile.exists()) keyPropsFile.inputStream().use { stream -> keyProps.load(stream) }
    val hasUploadKey = keyProps.getProperty("storeFile") != null

    signingConfigs {
        if (hasUploadKey) {
            create("upload") {
                storeFile = rootProject.file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
                storeType = keyProps.getProperty("storeType", "PKCS12")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasUploadKey) signingConfigs.getByName("upload")
                            else signingConfigs.getByName("debug")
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // PAX PosLink Android SDK (real card terminal). Its runtime deps come from
    // Maven (NOT bundled jars) so Gradle dedups versions — bundling them caused
    // duplicate-class errors vs gson/okhttp already on the classpath.
    implementation(files("libs/PAX_POSLinkAndroid_20260202.aar"))
    implementation("com.google.code.gson:gson:2.8.9")
    implementation("com.squareup.okhttp3:okhttp:4.9.0")
    implementation("com.google.zxing:core:3.3.3")
    implementation("com.jcraft:jsch:0.1.55")
}
