import java.net.URI
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.HexFormat

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "com.arbelonson.ozen"
    compileSdk {
        version = release(37) {
            minorApiLevel = 2
        }
    }

    defaultConfig {
        applicationId = "com.arbelonson.ozen"
        minSdk = 26
        targetSdk = 36
        // A release takes the build number of the iPhone build it ships
        // beside (release.yml), so one number names both.
        versionCode = providers.gradleProperty("ozenVersionCode").orNull?.toInt() ?: 1
        versionName = providers.gradleProperty("ozenVersionName").orNull ?: "0.1.0"
        testInstrumentationRunner = "com.arbelonson.ozen.OzenTestRunner"

        ndk {
            abiFilters += listOf("arm64-v8a", "x86_64")
        }
        externalNativeBuild {
            cmake {
                arguments += listOf("-DCMAKE_BUILD_TYPE=Release", "-DANDROID_STL=c++_shared")
                if (providers.gradleProperty("ozenCcache").isPresent) {
                    arguments += listOf("-DCMAKE_C_COMPILER_LAUNCHER=ccache", "-DCMAKE_CXX_COMPILER_LAUNCHER=ccache")
                }
            }
        }
    }

    ndkVersion = "30.0.16248370"

    // The release key lives outside the repository (CI reads it from its
    // secrets). Every update has to be signed with the same key or Android
    // refuses to install it over the app, so without it a release build
    // comes out unsigned rather than signed with some other key.
    val keystore = providers.environmentVariable("OZEN_KEYSTORE").orNull
    signingConfigs {
        if (keystore != null) {
            create("release") {
                storeFile = file(keystore)
                storePassword = providers.environmentVariable("OZEN_KEYSTORE_PASSWORD").get()
                keyAlias = "ozen"
                keyPassword = providers.environmentVariable("OZEN_KEYSTORE_PASSWORD").get()
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("release")
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "4.1.2"
        }
    }

    androidResources {
        noCompress += "bin"
    }

    sourceSets {
        getByName("test") {
            kotlin.srcDir("../core/src/testSupport/kotlin")
            kotlin.srcDir("../core/src/testSupportJvm/kotlin")
        }
        getByName("androidTest") {
            kotlin.srcDir("../core/src/testSupport/kotlin")
            assets.srcDir("../../Tests/Fixtures")
            assets.srcDir("../../Tests/OzenPlatformTests/Fixtures")
            assets.srcDir("../../scripts/model-release/clips")
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
            excludes += "**/libparakeet.so"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
    }
}

abstract class SherpaArchive : DefaultTask() {
    @get:OutputFile
    abstract val archive: RegularFileProperty

    @TaskAction
    fun download() {
        val name = archive.get().asFile
        val url = URI("https://github.com/k2-fsa/sherpa-onnx/releases/download/v2.0.4/${name.name}")
        val digest = MessageDigest.getInstance("SHA-256")
        val temporary = temporaryDir.resolve(name.name)
        DigestInputStream(url.toURL().openStream(), digest).use { input ->
            temporary.outputStream().use { input.copyTo(it) }
        }
        check(HexFormat.of().formatHex(digest.digest()) == "0a8a733aeec4da28f0a22375606ee1c7d8b9c7125babd707a9a0d4e3a3975087")
        temporary.copyTo(name, overwrite = true)
    }
}

val sherpaArchive = tasks.register<SherpaArchive>("sherpaArchive") {
    archive.set(layout.buildDirectory.file("sherpa/sherpa-onnx-static-link-onnxruntime-2.0.4.aar"))
}

dependencies {
    implementation(files(sherpaArchive))
    implementation(project(":core"))
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material.icons.extended)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.zxing.core)
    implementation(libs.androidx.window)
    implementation(libs.litert)
    constraints {
        implementation(libs.androidx.fragment) {
            because("LiteRT 2 reaches fragment 1.1.0 through Play services, and lint refuses activity results below 1.3.0")
        }
    }
    testImplementation(kotlin("test-junit5"))
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.kotlinx.serialization.json)
    androidTestImplementation(libs.kotlinx.serialization.json)
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.ext.junit)
    androidTestImplementation(libs.androidx.window.testing)
    androidTestImplementation(platform(libs.androidx.compose.bom))
    androidTestImplementation(libs.androidx.compose.ui.test.junit4)
    androidTestImplementation(libs.androidx.compose.ui.test.junit4.accessibility)
}

tasks.withType<Test> {
    useJUnitPlatform()
    systemProperty("ozen.fixtures", rootProject.file("../Tests/Fixtures").absolutePath)
    inputs.file(rootProject.file("../Tests/Fixtures/logic/alert-channels.json"))
    inputs.file(rootProject.file("../Tests/Fixtures/logic/long-lecture.json"))
    inputs.file(rootProject.file("../Tests/Fixtures/logic/first-appearance-start.json"))
}
