plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services") apply false
}

if (file("google-services.json").isFile) {
    apply(plugin = "com.google.gms.google-services")
}

val releaseStore = providers.environmentVariable("JOBFLOW_ANDROID_KEYSTORE").orNull
val productionId = providers.gradleProperty("jobflowApplicationId").orNull

android {
    namespace = "com.example.job_auto_flow"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = productionId ?: "com.example.job_auto_flow"
        minSdk = maxOf(flutter.minSdkVersion, 23)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    if (releaseStore != null) {
        signingConfigs.create("jobflowRelease") {
            storeFile = file(releaseStore)
            storePassword = providers.environmentVariable("JOBFLOW_ANDROID_STORE_PASSWORD").get()
            keyAlias = providers.environmentVariable("JOBFLOW_ANDROID_KEY_ALIAS").get()
            keyPassword = providers.environmentVariable("JOBFLOW_ANDROID_KEY_PASSWORD").get()
        }
        buildTypes.named("release") {
            signingConfig = signingConfigs.getByName("jobflowRelease")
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
