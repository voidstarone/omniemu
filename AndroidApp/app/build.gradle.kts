plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.compose.compiler)
}

android {
    namespace = "com.omniemu.android"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.omniemu.android"
        minSdk = 28
        targetSdk = 36
        versionCode = 2
        versionName = "0.2.0"
        // An emulator hears no calls to everyone on the network, so it is told where the Mac is:
        // ./gradlew installDebug -PmacHost=10.0.2.2
        buildConfigField("String", "MAC_HOST", "\"${providers.gradleProperty("macHost").getOrElse("")}\"")
        // For a stand-in beside a real OmniEmu on the same Mac.
        buildConfigField("int", "MAC_PORT_OFFSET", providers.gradleProperty("macPortOffset").getOrElse("0"))
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
    implementation(libs.core.ktx)
    implementation(libs.activity.compose)
    implementation(libs.lifecycle.viewmodel.compose)
    implementation(libs.lifecycle.runtime.compose)
    implementation(libs.coroutines.android)
    testImplementation(libs.junit)
    testImplementation(libs.coroutines.test)
}
