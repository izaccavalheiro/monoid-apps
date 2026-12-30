plugins {
    // Brings its own Kotlin support.
    id("com.android.library")
}

android {
    namespace = "website.monoid"
    compileSdk = 36
    // Reports need Android 10 (API 29), the first with TLS 1.3. Lower here, so that an app for older phones can add it.
    defaultConfig { minSdk = 23 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
}

kotlin {
    explicitApi()
    compilerOptions {
        // Null checks on every parameter: a fifth of the library, and in Java code they would throw in the app.
        freeCompilerArgs.addAll("-Xno-param-assertions", "-Xno-call-assertions", "-Xno-receiver-assertions")
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    // Android's own classes are empty in local tests.
    testImplementation("org.json:json:20250517")
}

tasks.withType<Test>().configureEach {
    systemProperty("monoid.root", rootDir.parentFile.path)
    inputs.dir(rootDir.parentFile.resolve("spec"))
}
