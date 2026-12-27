plugins { id("com.android.application") }

android {
    namespace = "website.monoid.example"
    compileSdk = 36
    defaultConfig {
        applicationId = "website.monoid.example"
        minSdk = 23
        targetSdk = 36
        versionCode = 1
        versionName = "1.0.0"
    }
    buildTypes {
        // Signed for testing, so that the shrunk app can be installed and its size measured.
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            signingConfig = signingConfigs["debug"]
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
}

dependencies { implementation(project(":monoid")) }
