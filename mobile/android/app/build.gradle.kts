plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.fliq.fliq_mobile"
    // Some plugins (flutter_secure_storage, permission_handler) need SDK 37.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // The Play Store id; it can never change once the app is published
        // (Firebase is registered with it too).
        applicationId = "com.fliq.fliq_mobile"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Google Play builds are signed with the upload key, given to the build
    // as environment variables (GitHub secrets). Without them, release builds
    // use the test key below: fine for test installs, not for Google Play.
    val uploadKeystore = System.getenv("FLIQ_UPLOAD_KEYSTORE")
    signingConfigs {
        // A fixed test key kept in the repo, so each new test build installs
        // over the last one. It is not secret and is never used for the stores.
        create("test") {
            storeFile = rootProject.file("fliq-test.keystore")
            storePassword = "fliqtest"
            keyAlias = "fliq-test"
            keyPassword = "fliqtest"
        }
        if (!uploadKeystore.isNullOrBlank()) {
            create("upload") {
                storeFile = file(uploadKeystore)
                storePassword = System.getenv("FLIQ_UPLOAD_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("FLIQ_UPLOAD_KEY_ALIAS")
                keyPassword = System.getenv("FLIQ_UPLOAD_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (uploadKeystore.isNullOrBlank()) {
                signingConfigs.getByName("test")
            } else {
                signingConfigs.getByName("upload")
            }
            // FFmpeg (video editor) calls back into its Java classes from
            // native code, so the shrinker must keep them.
            proguardFiles("proguard-rules.pro")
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
