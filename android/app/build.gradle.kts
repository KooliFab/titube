import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

val localProps = Properties().apply {
    val file = rootProject.file("local.properties")
    if (file.isFile) file.inputStream().use { load(it) }
}

val customApplicationId = localProps.getProperty("titube.applicationId")?.trim()?.takeIf { it.isNotEmpty() }
    ?: "org.titube.app"
val googleOAuthClientId = localProps.getProperty("titube.googleOAuthClientId")?.trim().orEmpty()
val oauthRedirectScheme = googleOAuthClientId
    .substringBefore(".apps.googleusercontent.com", "")
    .takeIf { it.isNotEmpty() }
    ?.let { "com.googleusercontent.apps.$it" }
    ?: "org.titube.app.oauth"

val gitShortCommit = providers.exec {
    commandLine("git", "rev-parse", "--short", "HEAD")
    isIgnoreExitValue = true
}.standardOutput.asText.map { it.trim().ifEmpty { "dev" } }.getOrElse("dev")

android {
    namespace = "org.titube.app"
    compileSdk = 36

    defaultConfig {
        applicationId = customApplicationId
        minSdk = 26
        targetSdk = 35
        versionCode = 1
        versionName = "1.0.0"

        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        manifestPlaceholders["appAuthRedirectScheme"] = oauthRedirectScheme

        buildConfigField("String", "GOOGLE_OAUTH_CLIENT_ID", "\"${googleOAuthClientId.replace("\"", "\\\"")}\"")
        buildConfigField("String", "GIT_COMMIT", "\"${gitShortCommit.replace("\"", "\\\"")}\"")
    }

    val storeFilePath = localProps.getProperty("titube.storeFile")?.trim()?.takeIf { it.isNotEmpty() }
    signingConfigs {
        if (storeFilePath != null) {
            create("release") {
                storeFile = file(storeFilePath)
                storePassword = localProps.getProperty("titube.storePassword").orEmpty()
                keyAlias = localProps.getProperty("titube.keyAlias").orEmpty()
                keyPassword = localProps.getProperty("titube.keyPassword").orEmpty()
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            if (storeFilePath != null) {
                signingConfig = signingConfigs.getByName("release")
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    packaging {
        resources {
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
        }
    }
}

dependencies {
    coreLibraryDesugaring(libs.desugar.jdk.libs.nio)

    implementation(project(":core"))
    implementation(project(":designsystem"))
    implementation(project(":ytdata"))
    implementation(project(":storage"))
    implementation(project(":playback"))
    implementation(project(":playerui"))
    implementation(project(":feature"))

    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.navigation.compose)
    implementation(libs.androidx.webkit)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.okhttp)
    implementation(libs.appauth)

    implementation(platform(libs.androidx.compose.bom))
    debugImplementation(libs.androidx.compose.ui.tooling)

    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
}
