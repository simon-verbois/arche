import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseSigning = providers.environmentVariable("FOLIRA_SIGNING_PROPERTIES")
    .map { path ->
        val config = rootProject.file(path)
        val properties = Properties().apply { config.inputStream().use { load(it) } }
        config.parentFile to properties
    }.orNull

val foliraVersion = rootProject.file("../VERSION").readText().trim()
val calendarVersion = Regex("(20[0-9]{2})\\.([1-9]|[1-4][0-9]|5[0-3])\\.([1-9][0-9]{0,3})")
val foliraVersionCode = if (foliraVersion == "0.1.0") {
    1
} else {
    val (year, week, id) = requireNotNull(calendarVersion.matchEntire(foliraVersion)) {
        "VERSION must contain YYYY.W.ID with an ISO week and a weekly release ID."
    }.groupValues.drop(1).map(String::toInt)
    year * 1_000_000 + week * 10_000 + id
}

android {
    namespace = "eu.folira.folira"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "eu.folira.folira"
        manifestPlaceholders["appAuthRedirectScheme"] = "oc"
        minSdk = maxOf(24, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        versionCode = foliraVersionCode
        versionName = foliraVersion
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

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
