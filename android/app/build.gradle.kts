plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
}

val biliVersion: String = (project.findProperty("BILI_VERSION") as String?) ?: "1.1.2"
val biliAutomation: Boolean = ((project.findProperty("BILI_AUTOMATION") as String?) ?: "1") == "1"
val biliAbis: List<String> = ((project.findProperty("BILI_ABIS") as String?) ?: "arm64-v8a,armeabi-v7a")
    .split(',')
    .map { it.trim() }
    .filter { it.isNotEmpty() }

android {
    namespace = "com.dsh.bilinative"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.dsh.bilinative"
        minSdk = 26
        targetSdk = 35
        versionCode = 4
        versionName = biliVersion
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    splits {
        abi {
            isEnable = true
            reset()
            include(*biliAbis.toTypedArray())
            isUniversalApk = (project.findProperty("BILI_UNIVERSAL") as String?) != "0"
        }
    }

    val releaseKeystorePath = System.getenv("BILI_KEYSTORE_PATH")
    signingConfigs {
        if (!releaseKeystorePath.isNullOrBlank()) {
            create("release") {
                storeFile = file(releaseKeystorePath)
                storePassword = System.getenv("BILI_KEYSTORE_PASSWORD") ?: ""
                keyAlias = System.getenv("BILI_KEY_ALIAS") ?: ""
                keyPassword = System.getenv("BILI_KEY_PASSWORD") ?: ""
            }
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
            buildConfigField("boolean", "BILI_AUTOMATION", "true")
            buildConfigField("String", "BILI_GITHUB_REPO", "\"mobula6/BiliView\"")
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            signingConfig = if (!releaseKeystorePath.isNullOrBlank()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            buildConfigField("boolean", "BILI_AUTOMATION", biliAutomation.toString())
            buildConfigField("String", "BILI_GITHUB_REPO", "\"mobula6/BiliView\"")
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = false
        }
        resources {
            excludes += setOf(
                "META-INF/*.kotlin_module",
                "META-INF/LICENSE*",
                "META-INF/NOTICE*",
                "DebugProbesKt.bin"
            )
        }
    }

    lint {
        abortOnError = false
        checkReleaseBuilds = false
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.recyclerview)
    implementation(libs.androidx.swiperefreshlayout)

    implementation(libs.androidx.media3.exoplayer)
    implementation(libs.androidx.media3.datasource.okhttp)

    implementation(libs.okhttp)
    implementation(libs.kotlinx.coroutines.android)

    testImplementation(libs.junit)
    testImplementation("org.json:json:20240303")
}
