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
        // Set Java to version 17:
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
        // Only include the languages that are actually supported in the APK.
        localeFilters += listOf("de", "en", "fr", "es")
    }

    dependenciesInfo {
        // No encrypted Google dependency block in APK/AAB.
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

// OCR only runs on arm64-v8a (the native OCR library is only built for this
// ABI). Releases are built per ABI – for armeabi-v7a/x86 only the OCR
// libraries are excluded, not the Flutter libraries
// (libflutter.so/libapp.so), otherwise the build for these ABIs would not be
// runnable. On other ABIs the app runs without OCR.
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

// Also forces the Kotlin compiler in the app to strictly target JVM 17:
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
