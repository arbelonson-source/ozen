import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    alias(libs.plugins.kotlin.jvm)
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

sourceSets {
    main {
        resources.srcDir("../../Sources/OzenKit/Resources")
    }
}

dependencies {
    implementation(libs.kotlinx.coroutines.core)
    implementation(libs.kotlinx.serialization.json)
    testImplementation(kotlin("test"))
    testImplementation(libs.kotlinx.coroutines.test)
}

tasks.test {
    useJUnitPlatform { excludeTags("home-server-kill") }
    systemProperty("ozen.fixtures", rootProject.file("../Tests/Fixtures").absolutePath)
    inputs.dir("../../Tests/Fixtures")
    inputs.files(
        "../../README.md",
        fileTree("../../docs") { include("*.md") },
        fileTree("../../server") { include("README.md", "*.py", "*.ps1", "*.cmd") },
    )
}

tasks.register<Test>("homeServerKillTest") {
    testClassesDirs = sourceSets.test.get().output.classesDirs
    classpath = sourceSets.test.get().runtimeClasspath
    useJUnitPlatform { includeTags("home-server-kill") }
    systemProperty("ozen.repo", rootProject.file("..").absolutePath)
    listOf("lineGap", "failure", "recheck").forEach { name ->
        providers.gradleProperty("ozen.kill.$name").orNull?.let { systemProperty("ozen.kill.$name", it) }
    }
    testLogging.showStandardStreams = true
    outputs.upToDateWhen { false }
}
