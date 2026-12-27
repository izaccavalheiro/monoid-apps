plugins {
    // Brings its own Kotlin support.
    id("com.android.library") version "9.3.1"
}

android {
    namespace = "website.monoid"
    compileSdk = 36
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
