import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseSigning = providers.environmentVariable("ARCHE_SIGNING_PROPERTIES")
    .map { path ->
        val config = rootProject.file(path)
        val properties = Properties().apply { config.inputStream().use { load(it) } }
        config.parentFile to properties
    }.orNull

// Self-update (downloading and installing an APK) belongs to the GitHub build only:
// stores and F-Droid ship their own update mechanism and reject the install permission.
// `flutter build apk --dart-define=ARCHE_SELF_UPDATE=true` switches it on, in Dart and here.
val selfUpdate = (project.findProperty("dart-defines") as String?)
    ?.split(',')
    ?.map { String(Base64.getDecoder().decode(it)) }
    ?.contains("ARCHE_SELF_UPDATE=true") == true

val archeVersion = rootProject.file("../VERSION").readText().trim()
val calendarVersion = Regex("(20[0-9]{2})\\.([1-9]|[1-4][0-9]|5[0-3])\\.([1-9][0-9]{0,3})")
val archeVersionCode = if (archeVersion == "0.1.0") {
    1
} else {
    val (year, week, id) = requireNotNull(calendarVersion.matchEntire(archeVersion)) {
        "VERSION must contain YYYY.W.ID with an ISO week and a weekly release ID."
    }.groupValues.drop(1).map(String::toInt)
    year * 1_000_000 + week * 10_000 + id
}

android {
    namespace = "eu.arche.arche"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "eu.arche.arche"
        manifestPlaceholders["appAuthRedirectScheme"] = "oc"
        minSdk = maxOf(24, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        versionCode = archeVersionCode
        versionName = archeVersion
    }

    if (releaseSigning != null) {
        val (directory, properties) = releaseSigning
        val signing = signingConfigs.create("release") {
            storeFile = directory.resolve(properties.getProperty("storeFile"))
            storePassword = properties.getProperty("storePassword")
            keyAlias = properties.getProperty("keyAlias")
            keyPassword = properties.getProperty("keyPassword")
        }
        buildTypes.getByName("release").signingConfig = signing
    }
}

// The install permission lives in its own manifest, merged into the GitHub build only.
if (selfUpdate) {
    androidComponents.onVariants { variant ->
        variant.sources.manifests?.addStaticManifestFile("src/selfupdate/AndroidManifest.xml")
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
    implementation("androidx.appcompat:appcompat:1.6.1")
    implementation("org.opencv:opencv:4.13.0")
}
