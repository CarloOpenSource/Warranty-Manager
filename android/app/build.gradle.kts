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
    namespace = "com.warrantymanager.ch2026"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        // Java auf Version 17 festlegen:
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.warrantymanager.ch2026"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    androidResources {
        // Nur die tatsächlich unterstützten Sprachen in die APK aufnehmen.
        localeFilters += listOf("de", "en", "fr", "es")
    }

    dependenciesInfo {
        // Kein verschlüsselter Google-Dependency-Block in APK/AAB.
        includeInApk = false
        includeInBundle = false
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
            storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
            storePassword = keystoreProperties.getProperty("storePassword")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")

            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

// OCR läuft nur auf arm64-v8a (die native OCR-Bibliothek wird nur für diese
// ABI gebaut). Die Releases werden pro ABI erstellt – für armeabi-v7a/x86
// werden deshalb NUR die OCR-Bibliotheken ausgeschlossen, nicht die
// Flutter-Bibliotheken (libflutter.so/libapp.so), sonst wäre der Build für
// diese ABI nicht lauffähig. Auf anderen ABIs läuft die App ohne OCR.
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.addAll(
            listOf(
                "lib/armeabi-v7a/libNative.so",
                "lib/armeabi-v7a/libonnxruntime.so",
                "lib/armeabi-v7a/libonnxruntime4j_jni.so",
                "lib/x86/libNative.so",
                "lib/x86/libonnxruntime.so",
                "lib/x86/libonnxruntime4j_jni.so",
                "lib/x86_64/libNative.so",
                "lib/x86_64/libonnxruntime.so",
                "lib/x86_64/libonnxruntime4j_jni.so",
            )
        )
    }
}

// Zwingt den Kotlin-Compiler in der App ebenfalls strikt auf JVM 17:
tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
