plugins {
    // Brings its own Kotlin support.
    id("com.android.library")
    `maven-publish`
    signing
}

// One version, the one the library reports. See docs/releasing.md.
group = "website.monoid"
version = Regex("\"(.+)\"").find(file("src/main/kotlin/website/monoid/Version.kt").readText())!!.groupValues[1]

android {
    namespace = "website.monoid"
    compileSdk = 36
    // Reports need Android 10 (API 29), the first with TLS 1.3. Lower here, so that an app for older phones can add it.
    defaultConfig { minSdk = 23 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    publishing { singleVariant("release") { withSourcesJar() } }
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

// Maven Central wants a javadoc file and accepts one that only points to the documentation.
val javadocJar = tasks.register<Jar>("javadocJar") {
    archiveClassifier = "javadoc"
    from(rootDir.parentFile.resolve("README.md"))
}

val bundleRepository = layout.buildDirectory.dir("central")

publishing {
    publications.register<MavenPublication>("release") {
        artifactId = "monoid"
        artifact(javadocJar)
        afterEvaluate { from(components["release"]) }
        pom {
            name = "Monoid"
            description = "Privacy-first analytics for Android apps, by Monoid"
            url = "https://github.com/izaccavalheiro/monoid-apps"
            licenses {
                license {
                    name = "MIT License"
                    url = "https://github.com/izaccavalheiro/monoid-apps/blob/main/LICENSE"
                }
            }
            developers {
                developer {
                    name = "Monoid"
                    email = "monoid@monoid.website"
                    organization = "IC Design Tecnologia LTDA"
                    organizationUrl = "https://monoid.website"
                }
            }
            scm {
                url = "https://github.com/izaccavalheiro/monoid-apps"
                connection = "scm:git:https://github.com/izaccavalheiro/monoid-apps.git"
                developerConnection = "scm:git:ssh://git@github.com/izaccavalheiro/monoid-apps.git"
            }
        }
    }
    repositories {
        maven {
            name = "central"
            url = uri(bundleRepository)
        }
    }
}

// The key stays in the gpg of the person who releases.
signing {
    useGpgCmd()
    sign(publishing.publications)
}

val cleanBundle = tasks.register<Delete>("cleanBundle") { delete(bundleRepository) }
tasks.withType<PublishToMavenRepository>().configureEach { dependsOn(cleanBundle) }

// The signed file to upload at central.sonatype.com. Building it publishes nothing.
tasks.register<Zip>("centralBundle") {
    dependsOn("publishReleasePublicationToCentralRepository")
    from(bundleRepository) { exclude("**/maven-metadata.xml*") }
    archiveFileName = "monoid-$version-central.zip"
    destinationDirectory = layout.buildDirectory
}
