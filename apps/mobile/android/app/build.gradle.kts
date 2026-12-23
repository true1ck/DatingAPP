import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The --dart-define values of this build, so that the native side reads the
// same settings as the Dart side.
val dartDefines: Map<String, String> =
    (findProperty("dart-defines") as String?)
        ?.split(",")
        ?.filter { it.isNotEmpty() }
        ?.associate { encoded ->
            val pair = String(Base64.getDecoder().decode(encoded), Charsets.UTF_8)
            pair.substringBefore("=") to pair.substringAfter("=", "")
        }
        .orEmpty()

fun define(name: String): String = dartDefines[name].orEmpty().trim()

// The host of App Links. `links.invalid` can never be verified, so a build
// without a domain claims no web links.
val linkHost = define("LINK_HOST").ifEmpty { "links.invalid" }
require(Regex("[A-Za-z0-9.-]+").matches(linkHost)) {
    "LINK_HOST must be a bare host name such as app.example.com, not \"$linkHost\"."
}

// Firebase reads these when the process starts, before Dart runs. They stand in
// for google-services.json and must equal what Dart passes to Firebase.
val firebaseResources = mapOf(
    "google_app_id" to define("FIREBASE_ANDROID_APP_ID"),
    "google_api_key" to define("FIREBASE_ANDROID_API_KEY"),
    "gcm_defaultSenderId" to define("FIREBASE_SENDER_ID"),
    "project_id" to define("FIREBASE_PROJECT_ID"),
)
val hasFirebase = firebaseResources.values.all { it.isNotEmpty() }

// The release key comes from the environment, never from the repository.
val keystoreVariables = listOf(
    "MILA_KEYSTORE_PATH",
    "MILA_KEYSTORE_PASSWORD",
    "MILA_KEY_ALIAS",
    "MILA_KEY_PASSWORD",
)
val keystore = keystoreVariables.associateWith { System.getenv(it).orEmpty() }
val hasUploadKey = keystore.values.all { it.isNotEmpty() }
if (!hasUploadKey && keystore.values.any { it.isNotEmpty() }) {
    throw GradleException("Set all of ${keystoreVariables.joinToString()}, or none of them.")
}

android {
    namespace = "app.mila"
    // flutter_local_notifications needs 37 and core library desugaring.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Placeholder until the final app name and domain are chosen.
        applicationId = "app.mila"
        // 24 (Android 7) with this Flutter version.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // From pubspec.yaml, or --build-name and --build-number. With
        // --split-per-abi Flutter adds 1000 * ABI to the code unless the build
        // passes -P force-version-code-ignoring-abi=true.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        manifestPlaceholders["linkHost"] = linkHost
        if (hasFirebase) {
            for ((name, value) in firebaseResources) {
                resValue("string", name, value)
            }
        }
    }

    buildFeatures {
        resValues = true
    }

    signingConfigs {
        if (hasUploadKey) {
            create("upload") {
                val path = file(keystore.getValue("MILA_KEYSTORE_PATH"))
                if (!path.isFile) {
                    throw GradleException("MILA_KEYSTORE_PATH is not a file: $path")
                }
                storeFile = path
                storePassword = keystore.getValue("MILA_KEYSTORE_PASSWORD")
                keyAlias = keystore.getValue("MILA_KEY_ALIAS")
                keyPassword = keystore.getValue("MILA_KEY_PASSWORD")
            }
        }
    }

    // Set per flavor, and not on the release build type, which would override
    // them. Testers can install dev and staging builds signed with the debug
    // key; prod takes the upload key or nothing.
    val uploadKey = signingConfigs.findByName("upload")
    val testKey = uploadKey ?: signingConfigs.getByName("debug")

    flavorDimensions += "env"
    productFlavors {
        create("dev") {
            dimension = "env"
            applicationIdSuffix = ".dev"
            resValue("string", "app_name", "Mila dev")
            signingConfig = testKey
        }
        create("staging") {
            dimension = "env"
            applicationIdSuffix = ".staging"
            resValue("string", "app_name", "Mila staging")
            signingConfig = testKey
        }
        create("prod") {
            dimension = "env"
            resValue("string", "app_name", "Mila")
            signingConfig = uploadKey
        }
    }
}

// Without the upload key a prod release stops here, rather than producing a
// package that is unsigned or signed with a debug key.
if (!hasUploadKey) {
    val requireUploadKey = tasks.register("requireUploadKey") {
        doLast {
            throw GradleException(
                "A prod release needs your own key: set ${keystoreVariables.joinToString()}. " +
                    "tool/make_keystore.sh makes one.",
            )
        }
    }
    tasks.matching { it.name == "preProdReleaseBuild" }.configureEach {
        dependsOn(requireUploadKey)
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
}
